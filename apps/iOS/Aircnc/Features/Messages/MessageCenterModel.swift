import Foundation
import Combine
import UIKit
import AudioToolbox

struct GlobalMessageRoute: Equatable, Identifiable {
    let tenancyID: String
    let propertyID: String?
    let unitID: String?

    init(tenancyID: String, propertyID: String? = nil, unitID: String?) {
        self.tenancyID = tenancyID
        self.propertyID = propertyID?.nilIfEmpty
        self.unitID = unitID?.nilIfEmpty
    }

    var id: String { tenancyID }
}

struct MessageAlert: Equatable, Identifiable {
    let id: String
    let route: GlobalMessageRoute
    let unitName: String
}

@MainActor
protocol MessageAlertFeedback {
    func notify(sound: Bool)
}

@MainActor
struct SystemMessageAlertFeedback: MessageAlertFeedback {
    func notify(sound: Bool) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.success)
        if sound { AudioServicesPlaySystemSound(1007) }
    }
}

@MainActor
final class MessageCenterModel: ObservableObject {
    @Published private(set) var conversations: [MessageConversation] = []
    @Published private(set) var latestAlert: MessageAlert?

    private let userID: String
    private let service: MessagesDataServicing
    private let tokenProvider: () async throws -> String
    private let feedback: MessageAlertFeedback
    private var pollTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var generation = UUID()
    private var isRefreshing = false
    private var isStopped = false
    private var hasEstablishedBaseline = false
    private var activeTenancyID: String?
    private var announcedMessageIDs = Set<String>()
    private var dismissTask: Task<Void, Never>?
    private var pendingReadSequences: [String: Int] = [:]
    private(set) var feedbackCount = 0

    init(
        userID: String,
        service: MessagesDataServicing,
        tokenProvider: @escaping () async throws -> String,
        feedback: MessageAlertFeedback? = nil
    ) {
        self.userID = userID
        self.service = service
        self.tokenProvider = tokenProvider
        self.feedback = feedback ?? SystemMessageAlertFeedback()
    }

    var totalUnreadCount: Int {
        conversations.reduce(0) { $0 + max(0, $1.unreadCount) }
    }

    func unreadCount(unitID: String?) -> Int {
        guard let unitID else { return totalUnreadCount }
        return conversations
            .filter { $0.tenancy.unitId == unitID }
            .reduce(0) { $0 + max(0, $1.unreadCount) }
    }

    func start() {
        guard pollTask == nil else { return }
        isStopped = false
        // Foreground alerts do not depend on background push authorization.
        // The system silent switch still governs AudioServices playback.
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
        }
    }

    func stop() {
        isStopped = true
        generation = UUID()
        pollTask?.cancel()
        refreshTask?.cancel()
        dismissTask?.cancel()
        pollTask = nil
        refreshTask = nil
        dismissTask = nil
        isRefreshing = false
        conversations = []
        latestAlert = nil
        activeTenancyID = nil
        announcedMessageIDs.removeAll()
        pendingReadSequences.removeAll()
        hasEstablishedBaseline = false
    }

    func refresh() async {
        guard !isStopped, !isRefreshing else { return }
        isRefreshing = true
        let requestGeneration = generation
        defer {
            if requestGeneration == generation { isRefreshing = false }
        }
        do {
            let token = try await tokenProvider()
            guard generation == requestGeneration else { return }
            let rows = try await service.listConversations(accessToken: token)
            guard generation == requestGeneration else { return }
            process(rows: rows)
        } catch {
            // Silent refresh keeps the last authorized rows. The visible
            // Messages surface reports detailed errors when opened.
        }
    }

    func setActiveTenancy(_ tenancyID: String?) {
        activeTenancyID = tenancyID
        if let tenancyID, latestAlert?.route.tenancyID == tenancyID {
            dismissAlert()
        }
        if tenancyID == nil {
            Task { await refresh() }
        }
    }

    func conversation(for tenancyID: String) -> MessageConversation? {
        conversations.first { $0.id == tenancyID }
    }

    func markRead(tenancyID: String, seq: Int) {
        guard let index = conversations.firstIndex(where: { $0.id == tenancyID }) else { return }
        conversations[index] = conversations[index].markingRead(seq: seq)
        pendingReadSequences[tenancyID] = max(pendingReadSequences[tenancyID] ?? 0, seq)
        Task { [weak self] in await self?.refresh() }
    }

    func dismissAlert() {
        dismissTask?.cancel()
        dismissTask = nil
        latestAlert = nil
    }

    private func process(rows: [MessageConversation]) {
        let previous = Dictionary(uniqueKeysWithValues: conversations.map { ($0.id, $0) })
        let processedRows = rows.map { row -> MessageConversation in
            guard let pendingSeq = pendingReadSequences[row.id], row.lastReadSeq < pendingSeq else {
                pendingReadSequences.removeValue(forKey: row.id)
                return row
            }
            return row.markingRead(seq: pendingSeq)
        }
        let sortedRows = processedRows.sorted { lhs, rhs in
            let lhsDate = lhs.lastMessage?.createdAt ?? ""
            let rhsDate = rhs.lastMessage?.createdAt ?? ""
            return lhsDate > rhsDate
        }
        if conversations != sortedRows {
            conversations = sortedRows
        }
        guard hasEstablishedBaseline else {
            hasEstablishedBaseline = true
            return
        }

        for conversation in processedRows {
            guard let last = conversation.lastMessage,
                  last.kind == "user",
                  last.senderId != userID,
                  conversation.unreadCount > 0,
                  previous[conversation.id]?.lastMessage?.id != last.id,
                  !announcedMessageIDs.contains(last.id),
                  activeTenancyID != conversation.id else { continue }
            announcedMessageIDs.insert(last.id)
            if announcedMessageIDs.count > 120 {
                announcedMessageIDs = Set(announcedMessageIDs.suffix(120))
            }
            present(MessageAlert(
                id: last.id,
                route: GlobalMessageRoute(
                    tenancyID: conversation.id,
                    propertyID: conversation.property.id,
                    unitID: conversation.tenancy.unitId
                ),
                unitName: conversation.scopeDisplayName
            ))
        }
    }

    private func present(_ alert: MessageAlert) {
        latestAlert = alert
        feedbackCount += 1
        feedback.notify(sound: true)
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            self?.latestAlert = nil
        }
    }
}
