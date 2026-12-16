import Foundation
import Combine
import UIKit

enum MessageSendStatus: Equatable {
    case uploading
    case sending
    case failed
}

struct PendingChatMessage: Identifiable {
    let clientMessageId: String
    let body: String
    let image: MessageImagePayload?
    var storagePath: String?
    var status: MessageSendStatus

    var id: String { clientMessageId }
}

struct ChatThreadState {
    var messages: [ChatMessage] = []
    var pending: [PendingChatMessage] = []
    var hasMore = false
    var didPageEarlier = false
    var lastReadSeq = 0
    var lastDeliveredSeq = 0
    var isLoading = false
    var isLoadingEarlier = false
    var loadError: MessageServiceError?
    var refreshFailed = false
    var invalidImage = false
    var images: [String: URL] = [:]
    var loadingImageIDs: Set<String> = []
    var failedImageIDs: Set<String> = []

    var isSending: Bool {
        pending.contains { $0.status == .uploading || $0.status == .sending }
    }
}

@MainActor
final class ChatModel: ObservableObject {
    @Published private(set) var threads: [String: ChatThreadState] = [:]
    @Published private(set) var activeConversation: MessageConversation?
    @Published private(set) var currentTenancyID: String?
    @Published var draft = ""
    @Published var selectedImage: MessageImagePayload?

    private let service: MessagesDataServicing
    private let realtime: MessagesRealtimeServicing?
    let translations: TranslationCoordinator
    private let tokenProvider: () async throws -> String
    var onMessagesRead: ((String, Int) -> Void)?
    private let currentUserID: String
    private var drafts: [String: String] = [:]
    private var draftImages: [String: MessageImagePayload] = [:]
    private var loadGenerations: [String: UUID] = [:]
    private var earlierGenerations: [String: UUID] = [:]
    private var imageGenerations: [String: UUID] = [:]
    private var lastLoadedAt: [String: Date] = [:]
    private var subscribedTenancyID: String?
    private var activationGeneration = UUID()
    private var isChatVisible = true
    private var isAtBottom = true
    @Published private(set) var highlightedMessageID: String?

    init(
        currentUserID: String,
        service: MessagesDataServicing,
        realtime: MessagesRealtimeServicing? = nil,
        translationService: TranslationDataServicing? = nil,
        tokenProvider: @escaping () async throws -> String
    ) {
        self.currentUserID = currentUserID
        self.service = service
        self.realtime = realtime
        self.translations = TranslationCoordinator(
            service: translationService ?? (service as? TranslationDataServicing),
            tokenProvider: tokenProvider
        )
        self.tokenProvider = tokenProvider
    }

    var currentState: ChatThreadState {
        guard let currentTenancyID else { return ChatThreadState() }
        return threads[currentTenancyID] ?? ChatThreadState()
    }

    var canSend: Bool {
        guard let conversation = activeConversation, conversation.isActive else { return false }
        return currentTenancyID == conversation.tenancy.id
    }

    var canSubmit: Bool {
        guard canSend, !currentState.isSending else { return false }
        let hasText = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasText || selectedImage != nil
    }

    func isOwn(_ message: ChatMessage) -> Bool {
        message.senderId == currentUserID
    }

    func languageDidChange() {
        translations.resetAll()
    }

    func sync(conversations: [MessageConversation]) {
        let visibleIDs = Set(conversations.map(\.id))
        for removedID in threads.keys where !visibleIDs.contains(removedID) {
            revokeAccess(tenancyID: removedID)
        }
        guard let currentTenancyID else { return }
        if let matching = conversations.first(where: { $0.id == currentTenancyID }) {
            activeConversation = matching
        } else {
            activeConversation = nil
        }
    }

    func open(_ conversation: MessageConversation) async {
        let nextID = conversation.tenancy.id
        isChatVisible = true
        if currentTenancyID != nextID {
            persistDraft()
            if let previousID = currentTenancyID {
                translations.resetScope(previousID)
            }
            activationGeneration = UUID()
            currentTenancyID = nextID
            draft = drafts[nextID] ?? ""
            selectedImage = draftImages[nextID]
            if threads[nextID] == nil { threads[nextID] = ChatThreadState() }
        }
        activeConversation = conversation
        startRealtimeIfNeeded(tenancyID: nextID)
        reauthorizeImagesOnForeground(tenancyID: nextID)
        let shouldRefresh = lastLoadedAt[nextID].map { Date().timeIntervalSince($0) > 2 } ?? true
        if shouldRefresh || currentState.messages.isEmpty {
            await loadThread(tenancyID: nextID, showsLoading: currentState.messages.isEmpty, force: shouldRefresh)
        }
    }

    func setChatVisible(_ visible: Bool) {
        isChatVisible = visible
        if visible, let tenancyID = currentTenancyID {
            startRealtimeIfNeeded(tenancyID: tenancyID)
        } else if subscribedTenancyID != nil {
            subscribedTenancyID = nil
            realtime?.unsubscribe()
        }
    }

    func setBottomVisible(_ visible: Bool) {
        isAtBottom = visible
        guard visible else { return }
        Task { await markVisibleMessagesRead() }
    }

    func handleSceneActive() async {
        guard let tenancyID = currentTenancyID else { return }
        if isChatVisible { startRealtimeIfNeeded(tenancyID: tenancyID) }
        reauthorizeImagesOnForeground(tenancyID: tenancyID)
        await refreshPreservingContent()
    }

    private func startRealtimeIfNeeded(tenancyID: String) {
        guard isChatVisible, activeConversation?.id == tenancyID else { return }
        if subscribedTenancyID == tenancyID { return }
        if subscribedTenancyID != nil { realtime?.unsubscribe() }
        subscribedTenancyID = tenancyID
        realtime?.subscribe(tenancyID: tenancyID, tokenProvider: tokenProvider) { [weak self] in
            Task { @MainActor in
                guard let self,
                      self.isChatVisible,
                      self.currentTenancyID == tenancyID else { return }
                await self.loadThread(tenancyID: tenancyID, showsLoading: false)
            }
        }
    }

    /// Appearance, foreground and manual refresh all preserve messages, draft,
    /// selected image and pending sends.
    func refreshPreservingContent() async {
        guard let tenancyID = currentTenancyID else { return }
        await loadThread(tenancyID: tenancyID, showsLoading: false)
    }

    func retryInitialLoad() async {
        guard let tenancyID = currentTenancyID else { return }
        updateThread(tenancyID) { $0.loadError = nil }
        await loadThread(tenancyID: tenancyID, showsLoading: currentState.messages.isEmpty, force: true)
    }

    func loadThread(tenancyID: String, showsLoading: Bool, force: Bool = false) async {
        guard var state = threads[tenancyID] else { return }
        if state.isLoading && !force { return }
        let generation = UUID()
        let activation = activationGeneration
        loadGenerations[tenancyID] = generation
        // A latest-page refresh supersedes an in-flight older-page request.
        earlierGenerations[tenancyID] = UUID()
        state.isLoading = true
        state.isLoadingEarlier = false
        state.loadError = nil
        if showsLoading { state.refreshFailed = false }
        threads[tenancyID] = state

        do {
            let token = try await tokenProvider()
            let page = try await service.getMessages(
                tenancyId: tenancyID,
                beforeSeq: nil,
                limit: 40,
                accessToken: token
            )
            if loadGenerations[tenancyID] == generation {
                updateThread(tenancyID) { $0.isLoading = false }
            }
            guard loadGenerations[tenancyID] == generation,
                  activationGeneration == activation,
                  currentTenancyID == tenancyID else { return }
            guard var current = threads[tenancyID] else { return }
            let existing = current.messages
            current.messages = Self.merged(page.messages, into: existing)
            // Once older pages have been merged, a latest-page response must
            // not reset the history cursor. Even before the first older page,
            // never clear a known `hasMore` during a silent refresh.
            if current.didPageEarlier {
                current.hasMore = current.hasMore || page.hasMore
            } else if !showsLoading, !existing.isEmpty, current.hasMore {
                current.hasMore = current.hasMore || page.hasMore
            } else {
                current.hasMore = page.hasMore
            }
            current.lastReadSeq = max(current.lastReadSeq, page.lastReadSeq)
            current.loadError = nil
            current.refreshFailed = false
            current.isLoading = false
            threads[tenancyID] = current
            lastLoadedAt[tenancyID] = Date()
            await markDeliveryAndReadIfNeeded(
                tenancyID: tenancyID,
                markRead: isChatVisible && isAtBottom && currentTenancyID == tenancyID
            )
        } catch {
            if loadGenerations[tenancyID] == generation {
                updateThread(tenancyID) { $0.isLoading = false }
            }
            guard loadGenerations[tenancyID] == generation,
                  activationGeneration == activation,
                  currentTenancyID == tenancyID else { return }
            guard var current = threads[tenancyID] else { return }
            if current.messages.isEmpty {
                current.loadError = MessageServiceError(error)
            } else {
                current.refreshFailed = true
            }
            current.isLoading = false
            threads[tenancyID] = current
        }
    }

    /// Notification deep links may target a message older than the latest
    /// page. This only pages within the already authorized tenancy and never
    /// treats a missing resource as a permission failure.
    func revealMessage(_ messageID: String, maxPages: Int = 20) async {
        guard let tenancyID = currentTenancyID else { return }
        highlightedMessageID = messageID
        for _ in 0..<maxPages {
            guard let state = threads[tenancyID] else { return }
            if state.messages.contains(where: { $0.id == messageID }) { return }
            guard state.hasMore, let first = state.messages.first else { return }
            let generation = UUID()
            earlierGenerations[tenancyID] = generation
            let token = try? await tokenProvider()
            guard let token else { return }
            let page = try? await service.getMessages(
                tenancyId: tenancyID, beforeSeq: first.seq, limit: 40, accessToken: token
            )
            guard let page,
                  currentTenancyID == tenancyID,
                  earlierGenerations[tenancyID] == generation,
                  var current = threads[tenancyID] else { return }
            let existing = Set(current.messages.map(\.id))
            current.messages = (page.messages.filter { !existing.contains($0.id) } + current.messages)
                .sorted { $0.seq < $1.seq }
            current.hasMore = page.hasMore
            current.didPageEarlier = true
            threads[tenancyID] = current
        }
    }

    func loadEarlier() async {
        guard let tenancyID = currentTenancyID,
              var state = threads[tenancyID],
              let first = state.messages.first,
              state.hasMore,
              !state.isLoadingEarlier else { return }
        let generation = UUID()
        earlierGenerations[tenancyID] = generation
        state.isLoadingEarlier = true
        threads[tenancyID] = state

        do {
            let token = try await tokenProvider()
            let page = try await service.getMessages(
                tenancyId: tenancyID,
                beforeSeq: first.seq,
                limit: 40,
                accessToken: token
            )
            guard earlierGenerations[tenancyID] == generation,
                  currentTenancyID == tenancyID else { return }
            guard var current = threads[tenancyID] else { return }
            let existing = Set(current.messages.map(\.id))
            let older = page.messages.filter { !existing.contains($0.id) }
            current.messages = (older + current.messages).sorted { $0.seq < $1.seq }
            current.hasMore = page.hasMore
            current.didPageEarlier = true
            current.lastReadSeq = max(current.lastReadSeq, page.lastReadSeq)
            current.isLoadingEarlier = false
            threads[tenancyID] = current
        } catch {
            guard earlierGenerations[tenancyID] == generation,
                  currentTenancyID == tenancyID else { return }
            var current = threads[tenancyID]
            current?.isLoadingEarlier = false
            current?.refreshFailed = true
            if let current { threads[tenancyID] = current }
        }
    }

    func submit() async {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend, !currentState.isSending, !trimmed.isEmpty || selectedImage != nil,
              let tenancyID = currentTenancyID else { return }
        let clientID = UUID().uuidString.lowercased()
        let pending = PendingChatMessage(
            clientMessageId: clientID,
            body: trimmed,
            image: selectedImage,
            storagePath: nil,
            status: selectedImage == nil ? .sending : .uploading
        )
        updateThread(tenancyID) { $0.pending.append(pending) }
        draft = ""
        drafts[tenancyID] = ""
        selectedImage = nil
        draftImages[tenancyID] = nil
        await deliver(clientMessageID: clientID)
    }

    func retry(clientMessageID: String) async {
        guard let tenancyID = currentTenancyID,
              let pending = currentState.pending.first(where: { $0.clientMessageId == clientMessageID }),
              pending.status == .failed else { return }
        await deliver(clientMessageID: clientMessageID)
    }

    private func deliver(clientMessageID: String) async {
        guard let tenancyID = currentTenancyID,
              var pending = threads[tenancyID]?.pending.first(where: { $0.clientMessageId == clientMessageID }) else {
            return
        }
        let activation = activationGeneration
        pending.status = pending.storagePath == nil && pending.image != nil ? .uploading : .sending
        updatePending(tenancyID, clientID: clientMessageID) { $0 = pending }

        do {
            let token = try await tokenProvider()
            var storagePath = pending.storagePath
            if storagePath == nil, let image = pending.image {
                storagePath = try await service.uploadMessageImage(
                    tenancyId: tenancyID,
                    userId: currentUserID,
                    image: image,
                    accessToken: token
                )
                updatePending(tenancyID, clientID: clientMessageID) { item in
                    item.storagePath = storagePath
                    item.status = .sending
                }
                guard activationGeneration == activation else { return }
            }
            let sent = try await service.sendMessage(
                tenancyId: tenancyID,
                clientMessageId: clientMessageID,
                body: pending.body,
                storagePath: storagePath,
                mimeType: pending.image?.mimeType,
                sizeBytes: pending.image?.data.count,
                accessToken: token
            )
            _ = sent
            // Delivery belongs to the original tenancy even after the user
            // switches away; never leave its bubble stuck in sending.
            updateThread(tenancyID) { state in
                state.pending.removeAll { $0.clientMessageId == clientMessageID }
            }
            if activationGeneration == activation, currentTenancyID == tenancyID {
                await loadThread(tenancyID: tenancyID, showsLoading: false, force: true)
            }
        } catch {
            updatePending(tenancyID, clientID: clientMessageID) { item in
                item.status = .failed
            }
        }
    }

    private func markDeliveryAndReadIfNeeded(tenancyID: String, markRead: Bool) async {
        guard var state = threads[tenancyID], let newest = state.messages.last else { return }
        let activation = activationGeneration
        let seq = newest.seq
        guard seq > 0 else { return }
        let token = try? await tokenProvider()
        guard let token else { return }

        let delivered = try? await service.markMessagesDelivered(
            tenancyId: tenancyID,
            seq: seq,
            accessToken: token
        )
        if let delivered {
            apply(readReceipt: delivered, tenancyID: tenancyID)
        }
        guard markRead,
              currentTenancyID == tenancyID,
              activationGeneration == activation else { return }
        let read = try? await service.markMessagesRead(
            tenancyId: tenancyID,
            seq: seq,
            accessToken: token
        )
        if let read {
            apply(readReceipt: read, tenancyID: tenancyID)
            onMessagesRead?(tenancyID, read.lastReadSeq)
        }
    }

    private func apply(readReceipt: MessageReadReceipt, tenancyID: String) {
        guard var current = threads[tenancyID] else { return }
        current.lastReadSeq = max(current.lastReadSeq, readReceipt.lastReadSeq)
        current.lastDeliveredSeq = max(current.lastDeliveredSeq, readReceipt.lastDeliveredSeq)
        threads[tenancyID] = current
    }

    func markVisibleMessagesRead() async {
        guard isChatVisible, let tenancyID = currentTenancyID else { return }
        await markDeliveryAndReadIfNeeded(tenancyID: tenancyID, markRead: true)
    }

    func chooseImage(data: Data) -> Bool {
        guard let image = MessageImagePayload(data: data) else {
            if let id = currentTenancyID { updateThread(id) { $0.invalidImage = true } }
            return false
        }
        selectedImage = image
        if let id = currentTenancyID {
            draftImages[id] = image
            updateThread(id) { $0.invalidImage = false }
        }
        return true
    }

    func removeSelectedImage() {
        selectedImage = nil
        if let id = currentTenancyID { draftImages[id] = nil }
    }

    func clearInvalidImage() {
        guard let id = currentTenancyID else { return }
        updateThread(id) { $0.invalidImage = false }
    }

    func loadImage(attachmentID: String, forceReauthorization: Bool = false) async {
        guard let tenancyID = currentTenancyID,
              var state = threads[tenancyID],
              forceReauthorization || state.images[attachmentID] == nil,
              !state.loadingImageIDs.contains(attachmentID) else { return }
        let generation = UUID()
        imageGenerations["\(tenancyID).\(attachmentID)"] = generation
        if forceReauthorization {
            removeImageFile(attachmentID: attachmentID, tenancyID: tenancyID, state: &state)
        }
        state.loadingImageIDs.insert(attachmentID)
        state.failedImageIDs.remove(attachmentID)
        threads[tenancyID] = state
        do {
            let token = try await tokenProvider()
            let download = try await service.downloadMessageImage(
                attachmentId: attachmentID,
                accessToken: token
            )
            let key = "\(tenancyID).\(attachmentID)"
            guard imageGenerations[key] == generation,
                  currentTenancyID == tenancyID,
                  var current = threads[tenancyID] else {
                try? FileManager.default.removeItem(at: download.url)
                return
            }
            current.loadingImageIDs.remove(attachmentID)
            current.failedImageIDs.remove(attachmentID)
            if let oldURL = current.images[attachmentID] {
                try? FileManager.default.removeItem(at: oldURL)
            }
            current.images[attachmentID] = download.url
            threads[tenancyID] = current
        } catch {
            guard var current = threads[tenancyID] else { return }
            current.loadingImageIDs.remove(attachmentID)
            current.failedImageIDs.insert(attachmentID)
            threads[tenancyID] = current
        }
    }

    func saveDraft() {
        persistDraft()
    }

    func cleanupTemporaryFiles(tenancyID: String) {
        guard var state = threads[tenancyID] else { return }
        for attachmentID in state.images.keys {
            imageGenerations["\(tenancyID).\(attachmentID)"] = UUID()
        }
        for url in state.images.values {
            try? FileManager.default.removeItem(at: url)
        }
        state.images = [:]
        threads[tenancyID] = state
    }

    func revokeAccess(tenancyID: String) {
        if subscribedTenancyID == tenancyID {
            subscribedTenancyID = nil
            realtime?.unsubscribe()
        }
        earlierGenerations[tenancyID] = UUID()
        loadGenerations[tenancyID] = UUID()
        translations.resetScope(tenancyID)
        for key in imageGenerations.keys where key.hasPrefix("\(tenancyID).") {
            imageGenerations[key] = UUID()
        }
        if let state = threads[tenancyID] {
            for url in state.images.values {
                try? FileManager.default.removeItem(at: url)
            }
        }
        threads.removeValue(forKey: tenancyID)
        drafts.removeValue(forKey: tenancyID)
        draftImages.removeValue(forKey: tenancyID)
        lastLoadedAt.removeValue(forKey: tenancyID)
        if currentTenancyID == tenancyID {
            currentTenancyID = nil
            activeConversation = nil
            draft = ""
            selectedImage = nil
            activationGeneration = UUID()
        }
    }

    private func reauthorizeImagesOnForeground(tenancyID: String) {
        guard var state = threads[tenancyID], !state.images.isEmpty || !state.failedImageIDs.isEmpty else { return }
        let ids = Set(state.images.keys).union(state.failedImageIDs)
        for id in ids {
            imageGenerations["\(tenancyID).\(id)"] = UUID()
            removeImageFile(attachmentID: id, tenancyID: tenancyID, state: &state)
            state.failedImageIDs.remove(id)
        }
        threads[tenancyID] = state
    }

    private func removeImageFile(attachmentID: String, tenancyID: String, state: inout ChatThreadState) {
        if let url = state.images.removeValue(forKey: attachmentID) {
            try? FileManager.default.removeItem(at: url)
        }
        imageGenerations["\(tenancyID).\(attachmentID)"] = UUID()
    }

    private func persistDraft() {
        guard let id = currentTenancyID else { return }
        drafts[id] = draft
        draftImages[id] = selectedImage
    }

    private func updateThread(_ tenancyID: String, update: (inout ChatThreadState) -> Void) {
        guard var state = threads[tenancyID] else { return }
        update(&state)
        threads[tenancyID] = state
    }

    private func updatePending(
        _ tenancyID: String,
        clientID: String,
        update: (inout PendingChatMessage) -> Void
    ) {
        updateThread(tenancyID) { state in
            guard let index = state.pending.firstIndex(where: { $0.clientMessageId == clientID }) else { return }
            update(&state.pending[index])
        }
    }

    private static func merged(_ page: [ChatMessage], into existing: [ChatMessage]) -> [ChatMessage] {
        guard !existing.isEmpty else {
            return page.sorted { $0.seq < $1.seq }
        }
        var byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        for message in page { byID[message.id] = message }
        return byID.values.sorted { lhs, rhs in
            if lhs.seq != rhs.seq { return lhs.seq < rhs.seq }
            return lhs.createdAt < rhs.createdAt
        }
    }
}
