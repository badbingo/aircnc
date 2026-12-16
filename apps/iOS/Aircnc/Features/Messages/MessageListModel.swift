import Foundation
import Combine

@MainActor
final class MessageListModel: ObservableObject {
    @Published private(set) var conversations: [MessageConversation] = []
    @Published private(set) var isLoading = false
    @Published private(set) var error: MessageServiceError?
    @Published private(set) var hasLoadedOnce = false
    @Published var searchText = ""

    private let service: MessagesDataServicing
    private let tokenProvider: () async throws -> String
    private let propertyID: String?
    private let unitID: String?
    private let tenancyID: String?
    private var generation = UUID()

    init(
        propertyID: String? = nil,
        unitID: String? = nil,
        tenancyID: String? = nil,
        service: MessagesDataServicing,
        tokenProvider: @escaping () async throws -> String
    ) {
        self.propertyID = propertyID?.nilIfEmpty
        self.unitID = unitID?.nilIfEmpty
        self.tenancyID = tenancyID?.nilIfEmpty
        self.service = service
        self.tokenProvider = tokenProvider
    }

    var scopedConversations: [MessageConversation] {
        conversations.filter { conversation in
            guard conversation.belongs(toPropertyID: propertyID, unitID: unitID) else { return false }
            // A deep link without a unit still targets exactly one tenancy. Do
            // not interpret its nil unit as "all conversations".
            if let tenancyID { return conversation.id == tenancyID }
            return true
        }
    }

    var filteredConversations: [MessageConversation] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return scopedConversations }
        return scopedConversations.filter { conversation in
            conversation.property.name.localizedCaseInsensitiveContains(query) ||
            conversation.scopeDisplayName.localizedCaseInsensitiveContains(query) ||
            conversation.lastMessage?.body.localizedCaseInsensitiveContains(query) == true
        }
    }

    /// Existing rows stay visible on refresh failure; drafts belong to chat
    /// models and are intentionally untouched here.
    func load() async {
        let currentGeneration = UUID()
        generation = currentGeneration
        if conversations.isEmpty && !isLoading { isLoading = true }
        if error != nil { error = nil }
        defer {
            if generation == currentGeneration && isLoading { isLoading = false }
        }
        do {
            let token = try await tokenProvider()
            let rows = try await service.listConversations(accessToken: token)
            guard generation == currentGeneration else { return }
            apply(rows: rows)
        } catch {
            guard generation == currentGeneration else { return }
            self.error = MessageServiceError(error)
        }
    }

    func refreshPreservingRows() async {
        await load()
    }

    func applyGlobalConversations(_ rows: [MessageConversation]) {
        guard !rows.isEmpty || hasLoadedOnce else { return }
        apply(rows: rows)
    }

    private func apply(rows: [MessageConversation]) {
        let sortedRows = Self.sorted(rows)
        if conversations != sortedRows {
            conversations = sortedRows
        }
        if !hasLoadedOnce {
            hasLoadedOnce = true
        }
    }

    private static func sorted(_ rows: [MessageConversation]) -> [MessageConversation] {
        rows.sorted { lhs, rhs in
            let lhsDate = lhs.lastMessage?.createdAt ?? ""
            let rhsDate = rhs.lastMessage?.createdAt ?? ""
            if lhsDate != rhsDate { return lhsDate > rhsDate }
            if lhs.property.name != rhs.property.name {
                return lhs.property.name.localizedStandardCompare(rhs.property.name) == .orderedAscending
            }
            return lhs.scopeDisplayName.localizedStandardCompare(rhs.scopeDisplayName) == .orderedAscending
        }
    }
}
