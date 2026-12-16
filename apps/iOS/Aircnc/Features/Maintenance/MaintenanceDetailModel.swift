import Foundation
import Combine

struct MaintenanceActionDraft: Equatable, Identifiable {
    let id: String
    let action: MaintenanceAction
    var text: String = ""
    var clientEventID = UUID().uuidString.lowercased()
    var expectedStatus: MaintenanceStatus?
}

@MainActor
final class MaintenanceDetailModel: ObservableObject {
    @Published private(set) var request: MaintenanceRequest?
    @Published private(set) var isLoading = false
    @Published private(set) var isSending = false
    @Published private(set) var hasLoadedOnce = false
    @Published var comment = ""
    @Published var actionDraft: MaintenanceActionDraft?
    @Published private(set) var error: MaintenanceServiceError?
    @Published private(set) var notice: Notice?
    @Published private(set) var downloads: [String: AttachmentDownloadState] = [:]

    struct Notice: Equatable {
        let id = UUID()
        let isStale: Bool
    }

    struct AttachmentDownloadState: Equatable {
        var isLoading = false
        var localURL: URL?
        var mimeType = ""
        var kind = ""
        var failed = false
    }

    let requestID: String
    private(set) var context: MaintenanceContext
    private let service: MaintenanceDataServicing
    let translations: TranslationCoordinator
    private let tokenProvider: () async throws -> String
    private var generation = UUID()
    private var commentEventID = UUID().uuidString.lowercased()
    private var commentEventBody = ""
    private var retainedEventIDs: [MaintenanceAction: String] = [:]
    private var actionInFlight = false
    private var downloadGenerations: [String: UUID] = [:]
    private var temporaryFiles: Set<URL> = []

    init(
        requestID: String,
        context: MaintenanceContext,
        initialRequest: MaintenanceRequest? = nil,
        service: MaintenanceDataServicing,
        translationService: TranslationDataServicing? = nil,
        tokenProvider: @escaping () async throws -> String
    ) {
        self.requestID = requestID
        self.context = context
        let resolvedRequest = initialRequest?.id == requestID ? initialRequest : nil
        self.request = resolvedRequest
        if let initialRequest = resolvedRequest {
            self.context = MaintenanceContext(
                request: initialRequest,
                isLandlord: initialRequest.viewerRole == "landlord",
                allowsTenantWithoutTenancy: initialRequest.unitId == nil && initialRequest.tenancyId == nil
            )
        }
        self.service = service
        self.translations = TranslationCoordinator(
            service: translationService ?? (service as? TranslationDataServicing),
            tokenProvider: tokenProvider
        )
        self.tokenProvider = tokenProvider
    }

    deinit {
        let files = temporaryFiles
        Task { @MainActor in
            files.forEach { try? FileManager.default.removeItem(at: $0) }
        }
    }

    private func adoptFetchedContext(_ request: MaintenanceRequest) {
        context = MaintenanceContext(
            request: request,
            isLandlord: request.viewerRole == "landlord",
            allowsTenantWithoutTenancy: request.unitId == nil && request.tenancyId == nil
        )
    }

    var status: MaintenanceStatus? { request?.statusValue }
    var canWrite: Bool {
        guard status != .cancelled else { return false }
        return request?.writable == true && context.canWrite
    }
    var isLandlord: Bool { request?.isLandlord ?? context.isLandlord }

    func load(showLoading: Bool = true) async {
        let current = UUID()
        generation = current
        if showLoading, request == nil { isLoading = true }
        error = nil
        defer {
            if generation == current { isLoading = false }
        }
        do {
            let token = try await tokenProvider()
            let loaded = try await service.getRequest(requestId: requestID, accessToken: token)
            let expectedContext = context
            let samePropertyAndUnit = loaded.belongs(
                toListScope: .unit(expectedContext)
            )
            let tenantCanOpenTenancy = expectedContext.isLandlord
                || loaded.tenancyId?.nilIfEmpty == nil
                || loaded.tenancyId?.nilIfEmpty == expectedContext.tenancyId?.nilIfEmpty
            guard generation == current,
                  loaded.id == requestID,
                  samePropertyAndUnit,
                  tenantCanOpenTenancy else {
                if generation == current { error = .notAccessible }
                return
            }
            // get_maintenance_request remains the per-row authorization boundary.
            // Adopt its exact tenancy/write metadata after validating the scope;
            // a NULL-unit public request must not require a fabricated Unit.
            adoptFetchedContext(loaded)
            request = loaded
            hasLoadedOnce = true
            pruneDownloads(for: loaded)
        } catch {
            guard generation == current else { return }
            self.error = MaintenanceServiceError(error)
        }
    }

    func refreshAfterForeground() async {
        await load(showLoading: false)
    }

    func languageDidChange() {
        translations.resetAll()
    }

    func sendComment() async {
        let body = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !actionInFlight, canWrite else { return }
        if commentEventBody != body {
            commentEventBody = body
            commentEventID = UUID().uuidString.lowercased()
        }
        await perform(action: .comment, body: body, expectedStatus: nil, eventID: commentEventID)
    }

    func begin(_ action: MaintenanceAction) {
        guard !actionInFlight, canWrite else { return }
        let expected = status
        let eventID = retainedEventIDs[action] ?? UUID().uuidString.lowercased()
        switch action {
        case .acknowledge where expected?.canAcknowledge == true:
            retainedEventIDs[action] = eventID
            actionDraft = MaintenanceActionDraft(id: action.rawValue, action: action, clientEventID: eventID, expectedStatus: expected)
        case .resolve where expected == .inProgress:
            retainedEventIDs[action] = eventID
            actionDraft = MaintenanceActionDraft(id: action.rawValue, action: action, clientEventID: eventID, expectedStatus: expected)
        case .close where expected == .resolved:
            retainedEventIDs[action] = eventID
            actionDraft = MaintenanceActionDraft(id: action.rawValue, action: action, clientEventID: eventID, expectedStatus: expected)
        case .reopen where expected?.canReopen == true && !isLandlord:
            retainedEventIDs[action] = eventID
            actionDraft = MaintenanceActionDraft(id: action.rawValue, action: action, clientEventID: eventID, expectedStatus: expected)
        case .cancel where expected?.canCancel == true && isLandlord:
            retainedEventIDs[action] = eventID
            actionDraft = MaintenanceActionDraft(id: action.rawValue, action: action, clientEventID: eventID, expectedStatus: expected)
        default:
            break
        }
    }

    func cancelAction() {
        guard !isSending else { return }
        actionDraft = nil
    }

    func confirmAction() async {
        guard var draft = actionDraft, !actionInFlight else { return }
        // SwiftUI sheet text binding is committed asynchronously; read the
        // latest value from the draft at confirmation time as well.
        let currentText = actionDraft?.text ?? draft.text
        draft.text = currentText
        actionDraft?.text = currentText
        await perform(
            action: draft.action,
            body: currentText,
            expectedStatus: draft.expectedStatus,
            eventID: draft.clientEventID
        )
    }

    func dismissNotice() { notice = nil }
    func clearError() { error = nil }

    func retryActionDraft() async {
        guard actionDraft != nil else { return }
        await confirmAction()
    }

    func download(_ attachment: MaintenanceAttachment) async {
        guard downloads[attachment.id]?.isLoading != true else { return }
        let current = UUID()
        let requestGeneration = generation
        downloadGenerations[attachment.id] = current
        var state = downloads[attachment.id] ?? AttachmentDownloadState()
        state.isLoading = true
        state.failed = false
        downloads[attachment.id] = state
        do {
            let token = try await tokenProvider()
            let file = try await service.downloadAttachment(attachmentId: attachment.id, accessToken: token)
            guard downloadGenerations[attachment.id] == current,
                  generation == requestGeneration else {
                try? FileManager.default.removeItem(at: file.url)
                return
            }
            // Removal is driven by pruneDownloads and context invalidation.
            if let oldURL = downloads[attachment.id]?.localURL {
                removeTemporaryFile(oldURL)
            }
            temporaryFiles.insert(file.url)
            downloads[attachment.id] = AttachmentDownloadState(
                isLoading: false, localURL: file.url, mimeType: file.mimeType,
                kind: file.kind, failed: false
            )
        } catch {
            guard downloadGenerations[attachment.id] == current,
                  generation == requestGeneration else { return }
            downloads[attachment.id] = AttachmentDownloadState(
                isLoading: false, localURL: nil, mimeType: attachment.mimeType,
                kind: attachment.kind, failed: true
            )
        }
    }

    func cleanupDownload(_ attachmentID: String) {
        downloadGenerations[attachmentID] = nil
        if let url = downloads[attachmentID]?.localURL { removeTemporaryFile(url) }
        downloads[attachmentID] = nil
    }

    func invalidateForContextChange() {
        generation = UUID()
        translations.resetScope(requestID)
        for id in downloadGenerations.keys { downloadGenerations[id] = nil }
        for url in temporaryFiles { try? FileManager.default.removeItem(at: url) }
        temporaryFiles.removeAll()
        downloads.removeAll()
        request = nil
        comment = ""
        actionDraft = nil
        error = nil
        notice = nil
    }

    private func perform(
        action: MaintenanceAction,
        body: String,
        expectedStatus: MaintenanceStatus?,
        eventID: String
    ) async {
        guard !actionInFlight, canWrite else { return }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        switch action {
        case .resolve where trimmed.isEmpty:
            error = .resolutionNoteRequired
            return
        case .reopen where trimmed.count < 5:
            error = .reopenReasonRequired
            return
        case .comment where trimmed.isEmpty:
            return
        case .acknowledge where expectedStatus?.canAcknowledge != true:
            error = .stateConflict
            return
        case .close where expectedStatus != .resolved:
            error = .stateConflict
            return
        case .cancel where expectedStatus?.canCancel != true:
            error = .stateConflict
            return
        default:
            break
        }
        actionInFlight = true
        isSending = true
        error = nil
        notice = nil
        defer {
            actionInFlight = false
            isSending = false
        }
        do {
            let token = try await tokenProvider()
            _ = try await service.addEvent(
                requestId: requestID,
                clientEventId: eventID,
                action: action,
                body: trimmed,
                expectedStatus: expectedStatus,
                attachments: [],
                accessToken: token
            )
            if action == .comment {
                comment = ""
                commentEventBody = ""
                commentEventID = UUID().uuidString.lowercased()
            }
            actionDraft = nil
            retainedEventIDs[action] = nil
            await load(showLoading: false)
        } catch let failure as MaintenanceServiceError {
            self.error = failure
            if failure == .stateConflict || failure == .forbidden || failure == .notAccessible {
                await load(showLoading: false)
                if failure == .stateConflict {
                    actionDraft = nil
                    retainedEventIDs[action] = nil
                    notice = Notice(isStale: true)
                }
                // Keep the idempotency key and draft text after an ambiguous
                // failure. A stale response is replaced by authoritative state.
                if action == .comment {
                    // Comment text is already bound to the composer.
                }
            }
        } catch {
            self.error = MaintenanceServiceError(error)
        }
    }

    private func pruneDownloads(for request: MaintenanceRequest) {
        let visibleIDs = Set(request.allAttachments.map(\.id))
        for id in Array(downloads.keys) where !visibleIDs.contains(id) {
            cleanupDownload(id)
        }
    }

    private func removeTemporaryFile(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        temporaryFiles.remove(url)
    }
}
