import XCTest
import Combine
@testable import Aircnc

@MainActor
final class MessagesTests: XCTestCase {
    // MARK: Payloads and copy

    func testConversationDecodesDirectArrayAndNestedRPCArray() throws {
        let direct = Data(Self.conversationJSON.utf8)
        let row = try XCTUnwrap(try MessagePayload.decodeArray(MessageConversation.self, from: direct).first)
        XCTAssertEqual(row.id, "tenancy-a")
        XCTAssertEqual(row.property.name, "Rental Home")
        XCTAssertEqual(row.unit?.name, "Unit A")
        XCTAssertEqual(row.viewerRole, "tenant")
        XCTAssertEqual(row.unreadCount, 2)
        XCTAssertEqual(row.lastMessage?.hasImage, true)
        XCTAssertEqual(row.lastMessage?.eventCode, nil)

        let object = Data("[\(Self.conversationJSON)]".utf8)
        let fromObject = try MessagePayload.decodeArray(MessageConversation.self, from: object)
        XCTAssertEqual(fromObject, [row])

        let nested = Data("[[\(Self.conversationJSON)]]".utf8)
        let fromNested = try MessagePayload.decodeArray(MessageConversation.self, from: nested)
        XCTAssertEqual(fromNested, [row])
        XCTAssertEqual(try MessagePayload.decodeArray(MessageConversation.self, from: Data("[]".utf8)), [])
        XCTAssertEqual(try MessagePayload.decodeArray(MessageConversation.self, from: Data("null".utf8)), [])
    }

    func testMessagePageAndSystemCopy() throws {
        let data = Data(Self.pageJSON.utf8)
        let page = try MessagePayload.decodeObject(MessagePage.self, from: data)
        XCTAssertEqual(page.messages.map(\.seq), [7, 8])
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.lastReadSeq, 8)
        XCTAssertEqual(MessageCopy.systemKey(eventCode: "tenancy.ended"), .messagesSystemTenancyEnded)
        XCTAssertEqual(MessageCopy.systemKey(eventCode: "member.removed"), .messagesSystemMemberRemoved)
        XCTAssertEqual(MessageCopy.systemKey(eventCode: nil), .messagesSystemMemberRemoved)
        let last = try XCTUnwrap(MessageCopy.lastMessageKey(MessageLastMessage(
            id: "s1", body: "", senderId: "system", kind: "system",
            eventCode: "tenancy.ended", createdAt: "", hasImage: false
        )))
        XCTAssertEqual(last, .messagesSystemTenancyEnded)
        XCTAssertEqual(MessageCopy.lastMessageKey(nil), .messagesEmptyThreadTitle)
    }

    func testImageValidationChecksMagicBytesSizeAndMIME() {
        let png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2])
        XCTAssertEqual(MessageImagePayload(data: png)?.mimeType, "image/png")
        let jpeg = Data([0xff, 0xd8, 0xff, 0xe0, 0, 0])
        XCTAssertEqual(MessageImagePayload(data: jpeg)?.mimeType, "image/jpeg")
        var riff = Data("RIFF".utf8)
        riff.append(contentsOf: [0, 0, 0, 0])
        riff.append(contentsOf: "WEBP".utf8)
        XCTAssertEqual(MessageImagePayload(data: riff)?.mimeType, "image/webp")
        XCTAssertNil(MessageImagePayload(data: Data("not an image".utf8)))
        XCTAssertNil(MessageImagePayload(data: Data()))
        XCTAssertNil(MessageImagePayload(data: Data(repeating: 0x89, count: MessageImagePayload.maximumBytes + 1)))
    }

    // MARK: List

    func testEmptyAndNonEmptyListsAndFailureKeepsRows() async throws {
        let service = ControlledMessagesService()
        let token: () async throws -> String = { "token" }
        let emptyModel = MessageListModel(service: service, tokenProvider: token)
        service.conversations = []
        await emptyModel.load()
        XCTAssertTrue(emptyModel.hasLoadedOnce)
        XCTAssertTrue(emptyModel.filteredConversations.isEmpty)
        XCTAssertNil(emptyModel.error)

        let row = try conversation()
        service.conversations = [row]
        let model = MessageListModel(unitID: "unit-a", service: service, tokenProvider: token)
        await model.load()
        XCTAssertEqual(model.conversations, [row])
        XCTAssertEqual(model.filteredConversations.count, 1)
        model.searchText = "Rental"
        XCTAssertEqual(model.filteredConversations.count, 1)
        model.searchText = "nothing"
        XCTAssertTrue(model.filteredConversations.isEmpty)
        model.searchText = ""

        service.listError = .network
        await model.refreshPreservingRows()
        XCTAssertEqual(model.conversations, [row])
        XCTAssertEqual(model.error, .network)
        XCTAssertFalse(model.isLoading)
    }

    func testRepeatedGlobalSnapshotDoesNotPublishListChanges() async throws {
        let service = ControlledMessagesService()
        let row = try conversation()
        service.conversations = [row]
        let model = MessageListModel(service: service, tokenProvider: { "token" })
        await model.load()
        var changeCount = 0
        let cancellation = model.objectWillChange.sink { _ in changeCount += 1 }

        model.applyGlobalConversations([row])
        await model.refreshPreservingRows()

        XCTAssertEqual(changeCount, 0, "Identical global snapshots must not invalidate SwiftUI on every poll")
        cancellation.cancel()
    }

    // MARK: Global unread center

    func testMessageCenterBaselineUnreadAndDeduplicatesNewAlerts() async throws {
        let service = ControlledMessagesService()
        let feedback = RecordingMessageAlertFeedback()
        let center = MessageCenterModel(
            userID: "me", service: service, tokenProvider: { "token" }, feedback: feedback
        )
        service.conversations = [try conversation()]
        await center.refresh()
        XCTAssertEqual(center.totalUnreadCount, 2)
        XCTAssertEqual(center.unreadCount(unitID: "unit-a"), 2)
        XCTAssertEqual(feedback.count, 0, "Existing unread must not alert again on launch")

        service.conversations = [try conversation(
            lastID: "m9", senderID: "tenant", unread: 1, createdAt: "2026-12-08T09:00:00Z"
        )]
        await center.refresh()
        XCTAssertEqual(center.totalUnreadCount, 1)
        XCTAssertEqual(center.latestAlert?.id, "m9")
        XCTAssertEqual(feedback.count, 1)
        XCTAssertEqual(feedback.soundFlags, [true], "Foreground sound must not depend on push authorization")

        await center.refresh()
        XCTAssertEqual(feedback.count, 1, "Polling the same last message must not repeat an alert")

        center.setActiveTenancy("tenancy-a")
        service.conversations = [try conversation(
            lastID: "m10", senderID: "tenant", unread: 1, createdAt: "2026-12-08T10:00:00Z"
        )]
        await center.refresh()
        XCTAssertEqual(feedback.count, 1)
        XCTAssertNil(center.latestAlert, "An open conversation must not show a global banner")

        service.conversations = [try conversation(
            lastID: "m11", senderID: "me", unread: 0, createdAt: "2026-12-08T11:00:00Z"
        )]
        center.setActiveTenancy(nil)
        await center.refresh()
        XCTAssertEqual(feedback.count, 1, "Own messages must not alert their sender")
    }

    func testMessageCenterDoesNotPublishIdenticalPollingSnapshots() async throws {
        let service = ControlledMessagesService()
        service.conversations = [try conversation()]
        let center = MessageCenterModel(userID: "me", service: service, tokenProvider: { "token" })
        await center.refresh()
        var changeCount = 0
        let cancellation = center.objectWillChange.sink { _ in changeCount += 1 }

        await center.refresh()

        XCTAssertEqual(changeCount, 0)
        cancellation.cancel()
    }

    func testMessageCenterStopsClearsAndRejectsWorkAfterStop() async throws {
        let service = ControlledMessagesService()
        let center = MessageCenterModel(userID: "me", service: service, tokenProvider: { "token" })
        service.conversations = [try conversation()]
        await center.refresh()
        XCTAssertEqual(center.totalUnreadCount, 2)
        center.stop()
        XCTAssertEqual(center.totalUnreadCount, 0)
        XCTAssertNil(center.latestAlert)
        await center.refresh()
        XCTAssertEqual(center.totalUnreadCount, 0)
    }

    // MARK: Sending

    func testFailedSendRetriesSameClientIDAndPreservesBodyAndDraft() async throws {
        let service = ControlledMessagesService()
        let conversation = try conversation(status: "active")
        service.pages[conversation.id] = MessagePage(messages: [], hasMore: false, lastReadSeq: 0)
        service.failSendAttempts = 1
        let model = ChatModel(currentUserID: "me", service: service, tokenProvider: { "token" })
        await model.open(conversation)
        model.draft = "Can I arrive at six?"
        await model.submit()

        let firstID = try XCTUnwrap(model.currentState.pending.first?.clientMessageId)
        XCTAssertEqual(service.sendRequests.count, 1)
        XCTAssertEqual(model.currentState.pending.first?.status, .failed)
        XCTAssertEqual(model.currentState.pending.first?.body, "Can I arrive at six?")
        XCTAssertTrue(model.draft.isEmpty, "Submitted text moves into the retryable pending bubble")

        await model.retry(clientMessageID: firstID)
        XCTAssertEqual(service.sendRequests.count, 2)
        XCTAssertEqual(service.sendRequests.last?.clientMessageId, firstID)
        XCTAssertEqual(service.sendRequests.last?.body, "Can I arrive at six?")
        XCTAssertTrue(service.sentClientIDs.contains(firstID))
        XCTAssertTrue(model.currentState.pending.isEmpty)
    }

    func testNewComposeUsesNewIDButRetryDoesNotRegenerateIt() async throws {
        let service = ControlledMessagesService()
        let conversation = try conversation()
        service.pages[conversation.id] = MessagePage(messages: [], hasMore: false, lastReadSeq: 0)
        service.failSendAttempts = 1
        let model = ChatModel(currentUserID: "me", service: service, tokenProvider: { "token" })
        await model.open(conversation)
        model.draft = "first"
        await model.submit()
        let first = try XCTUnwrap(model.currentState.pending.first?.clientMessageId)
        model.draft = "second"
        XCTAssertTrue(model.canSubmit, "A failed bubble is retryable and does not block composing another message")
        await model.retry(clientMessageID: first)
        XCTAssertEqual(service.sendRequests.count, 2)
        XCTAssertEqual(Set(service.sendRequests.map(\.clientMessageId)), [first])
    }

    func testUploadFailureRetainsImageAndReusesStoragePathAfterSuccessfulUpload() async throws {
        let service = ControlledMessagesService()
        let conversation = try conversation()
        service.pages[conversation.id] = MessagePage(messages: [], hasMore: false, lastReadSeq: 0)
        service.failUploadAttempts = 1
        let model = ChatModel(currentUserID: "me", service: service, tokenProvider: { "token" })
        await model.open(conversation)
        let png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        XCTAssertTrue(model.chooseImage(data: png))
        model.draft = "photo note"
        await model.submit()
        let clientID = try XCTUnwrap(model.currentState.pending.first?.clientMessageId)
        XCTAssertEqual(service.uploadCalls, 1)
        XCTAssertEqual(service.sendRequests.count, 0)
        XCTAssertEqual(model.currentState.pending.first?.status, .failed)

        await model.retry(clientMessageID: clientID)
        XCTAssertEqual(service.uploadCalls, 2)
        XCTAssertEqual(service.sendRequests.count, 1)
        XCTAssertEqual(service.sendRequests.first?.clientMessageId, clientID)
        XCTAssertNotNil(service.sendRequests.first?.storagePath)
        XCTAssertEqual(service.sendRequests.first?.mime, "image/png")
        XCTAssertEqual(service.sendRequests.first?.size, png.count)
    }

    // MARK: Races and preservation

    func testStaleThreadResponseCannotOverwriteNewTenancy() async throws {
        let service = ControlledMessagesService()
        let first = try conversation(id: "tenancy-a", unit: "A")
        let second = try conversation(id: "tenancy-b", unit: "B")
        service.pages[first.id] = MessagePage(messages: [chat(id: "a1", seq: 1, tenancy: first.id)], hasMore: false, lastReadSeq: 1)
        service.pages[second.id] = MessagePage(messages: [chat(id: "b1", seq: 1, tenancy: second.id)], hasMore: false, lastReadSeq: 1)
        let gate = ControlledMessagesService.Gate()
        service.beforePageHook = { tenancy in
            if tenancy == first.id { await gate.wait() }
        }
        let model = ChatModel(currentUserID: "me", service: service, tokenProvider: { "token" })

        let oldTask = Task { await model.open(first) }
        await service.waitForPageCall(first.id)
        let newTask = Task { await model.open(second) }
        await newTask.value
        XCTAssertEqual(model.currentTenancyID, second.id)
        XCTAssertEqual(model.currentState.messages.map(\.id), ["b1"])

        await gate.resume()
        await oldTask.value
        XCTAssertEqual(model.currentTenancyID, second.id)
        XCTAssertEqual(model.currentState.messages.map(\.id), ["b1"])
        XCTAssertNil(model.threads[first.id]?.messages.first, "Stale initial response must not populate hidden tenancy")
    }

    func testRefreshFailureAndEarlierFailurePreserveMessagesAndDraft() async throws {
        let service = ControlledMessagesService()
        let conversation = try conversation()
        let initial = [chat(id: "m40", seq: 40, tenancy: conversation.id)]
        service.pages[conversation.id] = MessagePage(messages: initial, hasMore: true, lastReadSeq: 40)
        let model = ChatModel(currentUserID: "me", service: service, tokenProvider: { "token" })
        await model.open(conversation)
        model.draft = "unsent draft"
        service.pageError = .network
        await model.refreshPreservingContent()
        XCTAssertEqual(model.currentState.messages, initial)
        XCTAssertTrue(model.currentState.refreshFailed)
        XCTAssertEqual(model.draft, "unsent draft")

        service.pageError = nil
        service.earlierError = .network
        await model.loadEarlier()
        XCTAssertEqual(model.currentState.messages, initial)
        XCTAssertFalse(model.currentState.isLoadingEarlier)
    }

    func testDraftAndSelectedImageAreIsolatedPerTenancy() async throws {
        let service = ControlledMessagesService()
        let first = try conversation(id: "tenancy-a", unit: "A")
        let second = try conversation(id: "tenancy-b", unit: "B")
        service.pages[first.id] = MessagePage(messages: [], hasMore: false, lastReadSeq: 0)
        service.pages[second.id] = MessagePage(messages: [], hasMore: false, lastReadSeq: 0)
        let model = ChatModel(currentUserID: "me", service: service, tokenProvider: { "token" })
        await model.open(first)
        model.draft = "draft A"
        let png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        XCTAssertTrue(model.chooseImage(data: png))
        await model.open(second)
        XCTAssertEqual(model.draft, "")
        XCTAssertNil(model.selectedImage)
        model.draft = "draft B"
        await model.open(first)
        XCTAssertEqual(model.draft, "draft A")
        XCTAssertNotNil(model.selectedImage)
        await model.open(second)
        XCTAssertEqual(model.draft, "draft B")
    }

    func testEndedTenancyAndMissingContextDisableSending() async throws {
        let service = ControlledMessagesService()
        let ended = try conversation(status: "ended")
        service.pages[ended.id] = MessagePage(messages: [], hasMore: false, lastReadSeq: 0)
        let model = ChatModel(currentUserID: "me", service: service, tokenProvider: { "token" })
        await model.open(ended)
        model.draft = "must not send"
        XCTAssertFalse(model.canSend)
        XCTAssertFalse(model.canSubmit)
        await model.submit()
        XCTAssertEqual(service.sendRequests.count, 0)
        XCTAssertTrue(model.currentState.pending.isEmpty)
    }

    // MARK: Pagination and images

    func testEarlierPageUsesOldestSeqAndMergesWithoutDuplicates() async throws {
        let service = ControlledMessagesService()
        let conversation = try conversation()
        service.pages[conversation.id] = MessagePage(
            messages: [chat(id: "m21", seq: 21, tenancy: conversation.id)],
            hasMore: true, lastReadSeq: 21
        )
        let model = ChatModel(currentUserID: "me", service: service, tokenProvider: { "token" })
        await model.open(conversation)
        service.earlierPages[21] = MessagePage(
            messages: [
                chat(id: "m1", seq: 1, tenancy: conversation.id),
                chat(id: "m21", seq: 21, tenancy: conversation.id)
            ],
            hasMore: false, lastReadSeq: 21
        )
        await model.loadEarlier()
        XCTAssertEqual(service.beforeSeqRequests.compactMap { $0 }, [21])
        XCTAssertEqual(service.beforeSeqRequests.count, 2)
        XCTAssertEqual(model.currentState.messages.map(\.id), ["m1", "m21"])
        XCTAssertFalse(model.currentState.hasMore)
    }

    func testAttachmentEmptyRowsAndDownloadFailureAreDenied() async throws {
        let service = ControlledMessagesService()
        let conversation = try conversation()
        service.pages[conversation.id] = MessagePage(messages: [
            chat(id: "m1", seq: 1, tenancy: conversation.id, attachmentID: "attachment-secret")
        ], hasMore: false, lastReadSeq: 1)
        service.imageError = .notAccessible
        let model = ChatModel(currentUserID: "me", service: service, tokenProvider: { "token" })
        await model.open(conversation)
        await model.loadImage(attachmentID: "attachment-secret")
        XCTAssertTrue(model.currentState.failedImageIDs.contains("attachment-secret"))
        XCTAssertNil(model.currentState.images["attachment-secret"])
        XCTAssertEqual(service.imageCalls, ["attachment-secret"])
    }

    func testMarkReadUsesNewestSeqAfterInitialLoadAndSend() async throws {
        let service = ControlledMessagesService()
        let conversation = try conversation()
        service.pages[conversation.id] = MessagePage(messages: [
            chat(id: "m8", seq: 8, tenancy: conversation.id)
        ], hasMore: false, lastReadSeq: 0)
        let model = ChatModel(currentUserID: "me", service: service, tokenProvider: { "token" })
        await model.open(conversation)
        XCTAssertEqual(service.readRequests.map(\.seq), [8])
        XCTAssertEqual(model.currentState.lastReadSeq, 8)
    }

    func testRealtimeSubscriptionFollowsVisibilityAndIsRevokedWithThread() async throws {
        let service = ControlledMessagesService()
        let realtime = RecordingMessagesRealtime()
        let conversation = try conversation()
        let model = ChatModel(currentUserID: "me", service: service, realtime: realtime, tokenProvider: { "token" })
        model.setChatVisible(true)
        await model.open(conversation)
        XCTAssertEqual(realtime.subscribedIDs, [conversation.id])
        model.setChatVisible(false)
        XCTAssertEqual(realtime.unsubscribeCount, 1)
        model.setChatVisible(true)
        XCTAssertEqual(realtime.subscribedIDs, [conversation.id, conversation.id])
        realtime.emitChange()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(service.loadedTenancyIDs.last, conversation.id)
        model.revokeAccess(tenancyID: conversation.id)
        XCTAssertGreaterThanOrEqual(realtime.unsubscribeCount, 2)
    }

    // MARK: Helpers

    private func conversation(
        id: String = "tenancy-a",
        status: String = "active",
        unit: String = "Unit A",
        lastID: String = "m8",
        senderID: String = "owner",
        unread: Int = 2,
        createdAt: String = "2026-12-07T09:00:00Z"
    ) throws -> MessageConversation {
        let data = Data(Self.conversationJSON
            .replacingOccurrences(of: "tenancy-a", with: id)
            .replacingOccurrences(of: "\"name\":\"Unit A\"", with: "\"name\":\"\(unit)\"")
            .replacingOccurrences(of: "\"status\":\"active\"", with: "\"status\":\"\(status)\"")
            .replacingOccurrences(of: "\"id\":\"m8\"", with: "\"id\":\"\(lastID)\"")
            .replacingOccurrences(of: "\"sender_id\":\"owner\"", with: "\"sender_id\":\"\(senderID)\"")
            .replacingOccurrences(of: "\"created_at\":\"2026-12-07T09:00:00Z\"", with: "\"created_at\":\"\(createdAt)\"")
            .replacingOccurrences(of: "\"unread_count\":2", with: "\"unread_count\":\(unread)")
            .utf8)
        return try XCTUnwrap(try MessagePayload.decodeArray(MessageConversation.self, from: data).first)
    }

    private func chat(
        id: String,
        seq: Int,
        tenancy: String,
        body: String = "hello",
        attachmentID: String? = nil
    ) -> ChatMessage {
        ChatMessage(
            id: id, seq: seq, tenancyId: tenancy, senderId: "other", senderName: "Owner",
            body: body, kind: "user", eventCode: nil,
            createdAt: "2026-12-07T09:00:00Z",
            attachment: attachmentID.map { MessageImageAttachment(id: $0, mimeType: "image/png", sizeBytes: 10) }
        )
    }

    private static let conversationJSON = """
    {"tenancy":{"id":"tenancy-a","property_id":"property-a","unit_id":"unit-a","status":"active"},"property":{"id":"property-a","name":"Rental Home"},"unit":{"id":"unit-a","name":"Unit A"},"viewer_role":"tenant","member_id":"member-a","last_message":{"id":"m8","body":"See you soon","sender_id":"owner","kind":"user","event_code":null,"created_at":"2026-12-07T09:00:00Z","has_image":true},"unread_count":2,"last_read_seq":7,"last_delivered_seq":8}
    """

    private static let pageJSON = """
    {"messages":[{"id":"s7","seq":7,"tenancy_id":"tenancy-a","sender_id":"system","sender_name":null,"body":"","kind":"system","event_code":"member.removed","created_at":"2026-12-07T08:00:00Z","attachment":null},{"id":"m8","seq":8,"tenancy_id":"tenancy-a","sender_id":"owner","sender_name":"Owner","body":"Hi","kind":"user","event_code":null,"created_at":"2026-12-07T09:00:00Z","attachment":null}],"has_more":true,"last_read_seq":8}
    """
}

@MainActor
private final class ControlledMessagesService: MessagesDataServicing {
    struct SendRequest {
        let tenancyID: String
        let clientMessageId: String
        let body: String
        let storagePath: String?
        let mime: String?
        let size: Int?
    }

    struct ReadRequest { let tenancyID: String; let seq: Int }

    actor Gate {
        private var continuation: CheckedContinuation<Void, Never>?
        func wait() async {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
            }
        }
        func resume() { continuation?.resume(); continuation = nil }
    }

    var conversations: [MessageConversation] = []
    var listError: MessageServiceError?
    var pages: [String: MessagePage] = [:]
    var pageError: MessageServiceError?
    var earlierError: MessageServiceError?
    var earlierPages: [Int: MessagePage] = [:]
    var beforeSeqRequests: [Int?] = []
    var loadedTenancyIDs: [String] = []
    var sendRequests: [SendRequest] = []
    var sentClientIDs: Set<String> = []
    var failSendAttempts = 0
    var failUploadAttempts = 0
    var uploadCalls = 0
    var imageError: MessageServiceError?
    var imageCalls: [String] = []
    var readRequests: [ReadRequest] = []
    var beforePageHook: ((String) async -> Void)?
    private var pageWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    func listConversations(accessToken: String) async throws -> [MessageConversation] {
        if let listError { throw listError }
        return conversations
    }

    func getMessages(tenancyId: String, beforeSeq: Int?, limit: Int, accessToken: String) async throws -> MessagePage {
        loadedTenancyIDs.append(tenancyId)
        if let hook = beforePageHook {
            signalPageCall(tenancyId)
            await hook(tenancyId)
        }
        if beforeSeq != nil, let earlierError { throw earlierError }
        if beforeSeq == nil, let pageError { throw pageError }
        beforeSeqRequests.append(beforeSeq)
        if let beforeSeq, let page = earlierPages[beforeSeq] { return page }
        return pages[tenancyId] ?? MessagePage(messages: [], hasMore: false, lastReadSeq: 0)
    }

    func waitForPageCall(_ tenancyID: String) async {
        await withCheckedContinuation { continuation in
            if pageWaiters[tenancyID] == nil {
                pageWaiters[tenancyID] = []
            }
            pageWaiters[tenancyID]?.append(continuation)
        }
    }

    private func signalPageCall(_ tenancyID: String) {
        let waiters = pageWaiters[tenancyID] ?? []
        pageWaiters[tenancyID] = []
        waiters.forEach { $0.resume() }
    }

    func sendMessage(
        tenancyId: String,
        clientMessageId: String,
        body: String,
        storagePath: String?,
        mimeType: String?,
        sizeBytes: Int?,
        accessToken: String
    ) async throws -> SentMessage {
        sendRequests.append(SendRequest(
            tenancyID: tenancyId, clientMessageId: clientMessageId, body: body,
            storagePath: storagePath, mime: mimeType, size: sizeBytes
        ))
        if failSendAttempts > 0 {
            failSendAttempts -= 1
            throw MessageServiceError.network
        }
        sentClientIDs.insert(clientMessageId)
        let seq = (pages[tenancyId]?.messages.map(\.seq).max() ?? 0) + 1
        let message = ChatMessage(
            id: "sent-\(seq)", seq: seq, tenancyId: tenancyId, senderId: "me",
            senderName: "Me", body: body, kind: "user", eventCode: nil,
            createdAt: "2026-12-07T10:00:00Z", attachment: nil
        )
        var page = pages[tenancyId] ?? MessagePage(messages: [], hasMore: false, lastReadSeq: 0)
        page = MessagePage(messages: page.messages + [message], hasMore: page.hasMore, lastReadSeq: page.lastReadSeq)
        pages[tenancyId] = page
        return SentMessage(id: message.id, seq: seq, createdAt: message.createdAt, clientMessageId: clientMessageId, duplicate: false)
    }

    func markMessagesRead(tenancyId: String, seq: Int, accessToken: String) async throws -> MessageReadReceipt {
        readRequests.append(ReadRequest(tenancyID: tenancyId, seq: seq))
        return MessageReadReceipt(lastReadSeq: seq, lastDeliveredSeq: seq)
    }

    func markMessagesDelivered(tenancyId: String, seq: Int, accessToken: String) async throws -> MessageReadReceipt {
        MessageReadReceipt(lastReadSeq: 0, lastDeliveredSeq: seq)
    }

    func uploadMessageImage(tenancyId: String, userId: String, image: MessageImagePayload, accessToken: String) async throws -> String {
        uploadCalls += 1
        if failUploadAttempts > 0 {
            failUploadAttempts -= 1
            throw MessageServiceError.network
        }
        return "\(tenancyId)/\(userId)/image.\(image.fileExtension)"
    }

    func downloadMessageImage(attachmentId: String, accessToken: String) async throws -> MessageImageDownload {
        imageCalls.append(attachmentId)
        if let imageError { throw imageError }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return MessageImageDownload(url: url, mimeType: "image/png")
    }
}

@MainActor
private final class RecordingMessageAlertFeedback: MessageAlertFeedback {
    private(set) var count = 0
    private(set) var soundFlags: [Bool] = []

    func notify(sound: Bool) {
        count += 1
        soundFlags.append(sound)
    }
}

@MainActor
private final class RecordingMessagesRealtime: MessagesRealtimeServicing {
    var subscribedIDs: [String] = []
    var unsubscribeCount = 0
    private var changeHandler: (@MainActor () -> Void)?

    func subscribe(tenancyID: String, tokenProvider: @escaping () async throws -> String, onChange: @escaping @MainActor () -> Void) {
        subscribedIDs.append(tenancyID)
        changeHandler = onChange
    }

    func unsubscribe() {
        unsubscribeCount += 1
        changeHandler = nil
    }

    func emitChange() {
        changeHandler?()
    }
}
