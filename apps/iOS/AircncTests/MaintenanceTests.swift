import XCTest
@testable import Aircnc

@MainActor
final class MaintenanceTests: XCTestCase {
    private let tenantContext = MaintenanceContext(
        propertyId: "property-rental", unitId: "unit-a", tenancyId: "tenancy-current", isLandlord: false
    )
    private lazy var landlordContext = MaintenanceContext(
        propertyId: "property-rental", unitId: "unit-a", tenancyId: "tenancy-current", isLandlord: true
    )

    func testPayloadDecodesDirectNestedAndSingleRPCObjects() throws {
        let row = Self.request(id: "request-1", tenancy: "tenancy-current", role: "tenant")
        let object = try JSONEncoder().encode(row)
        XCTAssertEqual(try MaintenancePayload.decodeObject(MaintenanceRequest.self, from: object), row)
        XCTAssertEqual(try MaintenancePayload.decodeArray(MaintenanceRequest.self, from: object), [row])
        let nested = Data("[[\(String(decoding: object, as: UTF8.self))]]".utf8)
        XCTAssertEqual(try MaintenancePayload.decodeArray(MaintenanceRequest.self, from: nested), [row])
        XCTAssertEqual(try MaintenancePayload.decodeArray(MaintenanceRequest.self, from: Data("null".utf8)), [])
    }

    func testLandlordRetainsOldTenancyHistoryButTenantDoesNot() async throws {
        let old = Self.request(
            id: "request-old", tenancy: "tenancy-ended", role: "landlord", canWrite: false
        )
        let current = Self.request(
            id: "request-current", tenancy: "tenancy-current", role: "landlord", canWrite: true
        )
        XCTAssertTrue(old.belongs(to: landlordContext))
        XCTAssertTrue(current.belongs(to: landlordContext))
        XCTAssertFalse(old.belongs(to: tenantContext))
        XCTAssertTrue(current.belongs(to: tenantContext))

        let service = ControlledMaintenanceService()
        service.rows = [old, current]
        let landlordList = MaintenanceListModel(
            context: landlordContext, service: service, tokenProvider: { "token" }
        )
        await landlordList.load()
        XCTAssertEqual(Set(landlordList.requests.map(\.id)), ["request-old", "request-current"])

        let tenantRows = [old, Self.request(
            id: "request-current", tenancy: "tenancy-current", role: "tenant", canWrite: true
        )]
        service.rows = tenantRows
        let tenantList = MaintenanceListModel(
            context: tenantContext, service: service, tokenProvider: { "token" }
        )
        await tenantList.load()
        XCTAssertEqual(tenantList.requests.map(\.id), ["request-current"])

        let detail = MaintenanceDetailModel(
            requestID: old.id, context: landlordContext, service: service, tokenProvider: { "token" }
        )
        service.detail = old
        await detail.load()
        XCTAssertEqual(detail.request?.id, old.id)
        XCTAssertFalse(detail.canWrite)
        detail.begin(.acknowledge)
        XCTAssertNil(detail.actionDraft)
        detail.begin(.resolve)
        XCTAssertNil(detail.actionDraft)
        detail.begin(.close)
        XCTAssertNil(detail.actionDraft)
        detail.begin(.reopen)
        XCTAssertNil(detail.actionDraft)
        await detail.sendComment()
        XCTAssertEqual(service.eventCalls.count, 0)
    }

    func testTenantCannotOpenOtherTenancyDetailAndStaleResponseIsRejected() async throws {
        let old = Self.request(id: "request-old", tenancy: "tenancy-ended", role: "tenant")
        let service = ControlledMaintenanceService()
        service.detail = old
        let detail = MaintenanceDetailModel(
            requestID: old.id, context: tenantContext, service: service, tokenProvider: { "token" }
        )
        await detail.load()
        XCTAssertNil(detail.request)
        XCTAssertEqual(detail.error, .notAccessible)

        let first = Self.request(id: "request-1", tenancy: "tenancy-a", role: "tenant")
        let second = Self.request(id: "request-2", tenancy: "tenancy-b", role: "tenant")
        let gate = ControlledMaintenanceService.Gate()
        service.detail = first
        service.beforeDetailHook = { id in
            if id == first.id { await gate.wait() }
        }
        let model = MaintenanceDetailModel(
            requestID: first.id, context: MaintenanceContext(
                propertyId: "property-rental", unitId: "unit-a", tenancyId: "tenancy-a", isLandlord: false
            ), service: service, tokenProvider: { "token" }
        )
        let oldTask = Task { await model.load() }
        await service.waitForDetailCall(first.id)
        model.invalidateForContextChange()
        let newContext = MaintenanceContext(
            propertyId: "property-rental", unitId: "unit-a", tenancyId: "tenancy-b", isLandlord: false
        )
        let newModel = MaintenanceDetailModel(
            requestID: second.id, context: newContext, service: service, tokenProvider: { "token" }
        )
        service.detail = second
        await newModel.load()
        await gate.resume()
        await oldTask.value
        XCTAssertNil(model.request)
        XCTAssertEqual(newModel.request?.id, second.id)
    }

    func testComposerRetainsInputAndReusesClientIDAndUploadPath() async throws {
        let service = ControlledMaintenanceService()
        service.failUploadAttempts = 1
        service.failSubmitAttempts = 1
        let model = MaintenanceComposerModel(
            context: tenantContext, currentUserID: "user-a",
            service: service, tokenProvider: { "token" },
            clientRequestID: "11111111-1111-4111-8111-111111111111"
        )
        let png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2])
        model.addPhotoData(png)
        model.descriptionText = "Kitchen leak"
        model.accessWindow = "After 6"
        model.category = .waterLeak
        model.urgency = .urgent
        let photoID = try XCTUnwrap(model.photos.first?.id)

        await model.submit()
        XCTAssertEqual(model.error, .network)
        XCTAssertEqual(model.descriptionText, "Kitchen leak")
        XCTAssertEqual(service.uploadCalls, 1)
        XCTAssertEqual(service.submitCalls, 0)

        await model.submit()
        XCTAssertEqual(service.uploadCalls, 2)
        XCTAssertEqual(service.submitCalls, 1)
        let path = try XCTUnwrap(model.photos.first?.storagePath)
        XCTAssertEqual(service.attemptedUploadPaths, [path, path])
        XCTAssertEqual(service.lastUpload?.id, photoID)
        XCTAssertEqual(service.lastSubmit?.clientRequestId, model.clientRequestID)

        await model.submit()
        XCTAssertEqual(service.submitCalls, 2)
        XCTAssertEqual(service.lastSubmit?.clientRequestId, model.clientRequestID)
        XCTAssertEqual(service.lastSubmit?.attachments.first?.storagePath, path)
        XCTAssertTrue(model.didSucceed)
    }

    func testResolveAndReopenValidationAndExpectedStatus() async throws {
        let service = ControlledMaintenanceService()
        let inProgress = Self.request(id: "request-1", tenancy: "tenancy-current", status: "in_progress", role: "landlord")
        service.detail = inProgress
        let landlord = MaintenanceDetailModel(
            requestID: inProgress.id, context: landlordContext, service: service, tokenProvider: { "token" }
        )
        await landlord.load()
        landlord.begin(.resolve)
        XCTAssertNotNil(landlord.actionDraft)
        landlord.actionDraft?.text = ""
        await landlord.confirmAction()
        XCTAssertEqual(landlord.error, .resolutionNoteRequired)
        XCTAssertEqual(service.eventCalls.count, 0)
        landlord.actionDraft?.text = "Replaced the trap"
        await landlord.confirmAction()
        XCTAssertEqual(service.eventCalls.first?.action, .resolve)
        XCTAssertEqual(service.eventCalls.first?.expectedStatus, .inProgress)

        let resolved = Self.request(id: "request-2", tenancy: "tenancy-current", status: "resolved", role: "tenant")
        service.detail = resolved
        let tenant = MaintenanceDetailModel(
            requestID: resolved.id, context: tenantContext, service: service, tokenProvider: { "token" }
        )
        await tenant.load()
        tenant.begin(.reopen)
        tenant.actionDraft?.text = "bad"
        await tenant.confirmAction()
        XCTAssertEqual(tenant.error, .reopenReasonRequired)
        XCTAssertEqual(service.eventCalls.count, 1)
        tenant.actionDraft?.text = "The leak returned"
        await tenant.confirmAction()
        XCTAssertEqual(service.eventCalls.last?.action, .reopen)
        XCTAssertEqual(service.eventCalls.last?.body, "The leak returned")
        XCTAssertEqual(service.eventCalls.last?.expectedStatus, .resolved)
    }

    func testCancellationOwnerStateBoundariesAndTerminalReadonly() async throws {
        for status in ["submitted", "reopened", "in_progress"] {
            XCTAssertTrue(MaintenanceStatus(rawValue: status)?.canCancel == true)
        }
        for status in ["resolved", "closed", "cancelled"] {
            XCTAssertFalse(MaintenanceStatus(rawValue: status)?.canCancel == true)
        }

        let service = ControlledMaintenanceService()
        let submitted = Self.request(id: "request-open", tenancy: "tenancy-current", status: "submitted", role: "landlord")
        service.detail = submitted
        let landlord = MaintenanceDetailModel(
            requestID: submitted.id, context: landlordContext, service: service, tokenProvider: { "token" }
        )
        await landlord.load()
        landlord.begin(.cancel)
        XCTAssertNotNil(landlord.actionDraft)
        await landlord.confirmAction() // Empty reason is valid.
        XCTAssertEqual(service.eventCalls.last?.action, .cancel)
        XCTAssertEqual(service.eventCalls.last?.body, "")
        XCTAssertEqual(service.eventCalls.last?.expectedStatus, .submitted)

        let tenantRequest = Self.request(id: "request-tenant", tenancy: "tenancy-current", status: "submitted", role: "tenant")
        service.detail = tenantRequest
        let tenant = MaintenanceDetailModel(
            requestID: tenantRequest.id, context: tenantContext, service: service, tokenProvider: { "token" }
        )
        await tenant.load()
        tenant.begin(.cancel)
        XCTAssertNil(tenant.actionDraft)

        for status in ["resolved", "closed"] {
            let resolved = Self.request(id: "request-\(status)", tenancy: "tenancy-current", status: status, role: "landlord")
            service.detail = resolved
            let model = MaintenanceDetailModel(
                requestID: resolved.id, context: landlordContext, service: service, tokenProvider: { "token" }
            )
            await model.load()
            model.begin(.cancel)
            XCTAssertNil(model.actionDraft)
        }

        let cancelled = Self.request(id: "request-cancelled", tenancy: "tenancy-current", status: "cancelled", role: "landlord")
        service.detail = cancelled
        let readOnly = MaintenanceDetailModel(
            requestID: cancelled.id, context: landlordContext, service: service, tokenProvider: { "token" }
        )
        await readOnly.load()
        XCTAssertFalse(readOnly.canWrite)
        readOnly.begin(.cancel)
        readOnly.begin(.acknowledge)
        readOnly.begin(.resolve)
        readOnly.begin(.close)
        readOnly.begin(.reopen)
        XCTAssertNil(readOnly.actionDraft)
        readOnly.comment = "Should not be sent"
        await readOnly.sendComment()
        XCTAssertEqual(service.eventCalls.filter { $0.action == .comment }.count, 0)
    }

    func testCancellationFailureKeepsReasonAndSameIdempotencyKey() async throws {
        let inProgress = Self.request(id: "request-cancel-retry", tenancy: "tenancy-current", status: "in_progress", role: "landlord")
        let service = ControlledMaintenanceService()
        service.detail = inProgress
        service.eventError = .network
        let model = MaintenanceDetailModel(
            requestID: inProgress.id, context: landlordContext, service: service, tokenProvider: { "token" }
        )
        await model.load()
        model.begin(.cancel)
        let eventID = try XCTUnwrap(model.actionDraft?.clientEventID)
        model.actionDraft?.text = "Created by mistake"
        await model.confirmAction()
        XCTAssertEqual(model.error, .network)
        XCTAssertEqual(model.actionDraft?.text, "Created by mistake")
        XCTAssertNotNil(model.actionDraft)

        service.eventError = nil
        await model.retryActionDraft()
        XCTAssertEqual(service.eventCalls.count, 2)
        XCTAssertEqual(service.eventCalls[0].clientEventId, eventID)
        XCTAssertEqual(service.eventCalls[1].clientEventId, eventID)
        XCTAssertEqual(service.eventCalls[1].body, "Created by mistake")
        XCTAssertEqual(service.eventCalls[1].expectedStatus, .inProgress)
        XCTAssertNil(model.actionDraft)
    }

    func testAmbiguousStatusFailureRetainsEventIDForRetry() async throws {
        let submitted = Self.request(id: "request-1", tenancy: "tenancy-current", status: "submitted", role: "landlord")
        let service = ControlledMaintenanceService()
        service.detail = submitted
        service.eventError = .network
        let model = MaintenanceDetailModel(
            requestID: submitted.id, context: landlordContext, service: service, tokenProvider: { "token" }
        )
        await model.load()
        model.begin(.acknowledge)
        let firstID = try XCTUnwrap(model.actionDraft?.clientEventID)
        await model.confirmAction()
        XCTAssertEqual(model.error, .network)
        XCTAssertNotNil(model.actionDraft)
        model.begin(.acknowledge)
        await model.confirmAction()
        XCTAssertEqual(service.eventCalls.count, 2)
        XCTAssertEqual(service.eventCalls[0].clientEventId, firstID)
        XCTAssertEqual(service.eventCalls[1].clientEventId, firstID)
        XCTAssertEqual(service.eventCalls[0].expectedStatus, .submitted)
        XCTAssertEqual(service.eventCalls[1].expectedStatus, .submitted)
    }

    func testStateConflictRefetchesAndClearsStaleDraft() async throws {
        let submitted = Self.request(id: "request-1", tenancy: "tenancy-current", status: "submitted", role: "landlord")
        let changed = Self.request(id: "request-1", tenancy: "tenancy-current", status: "in_progress", role: "landlord")
        let service = ControlledMaintenanceService()
        service.detail = submitted
        let model = MaintenanceDetailModel(
            requestID: submitted.id, context: landlordContext, service: service, tokenProvider: { "token" }
        )
        await model.load()
        model.begin(.acknowledge)
        service.detail = changed
        service.eventError = .stateConflict
        await model.confirmAction()
        XCTAssertEqual(model.request?.statusValue, .inProgress)
        XCTAssertNil(model.actionDraft)
        XCTAssertNotNil(model.notice)
    }

    func testPropertyAllAcceptsEveryRealUnitAndSharedRowsInOneRPC() async throws {
        let first = Self.request(
            id: "request-a", tenancy: "tenancy-a", unitId: "unit-a", unitName: "Unit A"
        )
        let second = Self.request(
            id: "request-b", tenancy: "tenancy-b", unitId: "unit-b", unitName: "Unit B",
            createdAt: "2026-12-09T10:00:00Z"
        )
        let shared = Self.request(
            id: "request-public", tenancy: "", unitId: nil, unitName: nil
        )
        let service = ControlledMaintenanceService()
        service.rows = [first, second, shared]
        let scope = MaintenanceScope.property(propertyId: "property-rental")
        let model = MaintenanceListModel(
            scope: scope, service: service, tokenProvider: { "token" }
        )

        await model.load()

        XCTAssertNil(model.error)
        XCTAssertEqual(Set(model.requests.map(\.id)), ["request-a", "request-b", "request-public"])
        XCTAssertEqual(service.requestedScopes, [.propertyAll])
        XCTAssertEqual(service.requestedPropertyIDs, ["property-rental"])
        XCTAssertEqual(service.requestedUnitIDs, [nil])
        XCTAssertTrue(model.canSubmit)
        XCTAssertEqual(model.scope, scope)
        XCTAssertEqual(model.scope?.scopeKey, scope.scopeKey)
    }

    func testPropertyAndPublicScopesRejectCrossPropertyOrWrongNullability() async throws {
        let wrongProperty = Self.request(
            id: "request-wrong-property", tenancy: "tenancy-x",
            propertyId: "property-other", unitId: "unit-b"
        )
        let unitRowInPublic = Self.request(
            id: "request-unit-in-public", tenancy: "tenancy-x",
            propertyId: "property-rental", unitId: "unit-a"
        )

        for (suspicious, scope) in [
            (wrongProperty, MaintenanceScope.property(propertyId: "property-rental")),
            (unitRowInPublic, MaintenanceScope.publicArea(propertyId: "property-rental"))
        ] {
            let service = ControlledMaintenanceService()
            service.rows = [suspicious]
            service.bypassResponseFiltering = true
            let model = MaintenanceListModel(
                scope: scope, service: service, tokenProvider: { "token" }
            )

            await model.load()

            XCTAssertEqual(model.error, .invalidResponse)
            XCTAssertTrue(model.requests.isEmpty)
        }
    }

    func testBlankPropertyIDIsInvalidAndNeverBecomesAllProperties() async throws {
        let service = ControlledMaintenanceService()
        service.rows = [Self.request(id: "must-not-load", tenancy: "tenancy-a")]
        for scope in [
            MaintenanceScope.property(propertyId: " "),
            MaintenanceScope.publicArea(propertyId: "")
        ] {
            let model = MaintenanceListModel(
                scope: scope, service: service, tokenProvider: { "token" }
            )

            await model.load()

            XCTAssertEqual(model.error, .invalidInput)
            XCTAssertTrue(model.requests.isEmpty)
            XCTAssertTrue(model.hasLoadedOnce)
        }
        XCTAssertEqual(service.listCallCount, 0)
        XCTAssertNil(service.lastRequestedUnitID)
    }

    func testPublicScopeCallsExplicitPublicRPCAndAcceptsOnlyNullUnit() async throws {
        let shared = Self.request(id: "request-public", tenancy: "", unitId: nil, unitName: nil)
        let service = ControlledMaintenanceService()
        service.rows = [shared]
        let scope = MaintenanceScope.publicArea(propertyId: "property-rental")
        let model = MaintenanceListModel(
            scope: scope, service: service, tokenProvider: { "token" }
        )

        await model.load()

        XCTAssertNil(model.error)
        XCTAssertEqual(model.requests.map(\.id), ["request-public"])
        XCTAssertEqual(service.requestedScopes, [.publicArea])
        XCTAssertEqual(service.requestedPropertyIDs, ["property-rental"])
        XCTAssertEqual(service.requestedUnitIDs, [nil])
        XCTAssertTrue(model.canSubmit)
    }

    func testAllPropertiesCallsNilAndAcceptsMultipleProperties() async throws {
        let first = Self.request(
            id: "request-a", tenancy: "tenancy-a",
            propertyId: "property-a", propertyName: "Home A",
            unitId: "unit-a", unitName: "Unit A"
        )
        let second = Self.request(
            id: "request-b", tenancy: "tenancy-b",
            propertyId: "property-b", propertyName: "Home B",
            unitId: "unit-b", unitName: "Unit B"
        )
        let service = ControlledMaintenanceService()
        service.rows = [first, second]
        let model = MaintenanceListModel(
            scope: .allProperties, service: service, tokenProvider: { "token" }
        )

        await model.load()

        XCTAssertNil(model.error)
        XCTAssertEqual(Set(model.requests.map(\.propertyId)), ["property-a", "property-b"])
        XCTAssertEqual(service.requestedUnitIDs, [nil])
        XCTAssertFalse(model.canSubmit)
    }

    func testLatePropertyResponseCannotOverwriteNewScope() async throws {
        let oldFirst = Self.request(id: "request-old-1", tenancy: "tenancy-a", unitId: "unit-a")
        let oldSecond = Self.request(id: "request-old-2", tenancy: "tenancy-b", unitId: "unit-b")
        let newRow = Self.request(id: "request-new", tenancy: "tenancy-c", unitId: "unit-c")
        let service = ControlledMaintenanceService()
        let gate = ControlledMaintenanceService.Gate()
        service.rows = [oldFirst, oldSecond]
        service.beforeListHook = { _, scope in
            if scope == .propertyAll { await gate.wait() }
        }
        let oldScope = MaintenanceScope.property(propertyId: "property-rental")
        let newScope = MaintenanceScope.unit(MaintenanceContext(
            propertyId: "property-rental", unitId: "unit-c", tenancyId: nil, isLandlord: true
        ))
        service.rowsByUnit = ["unit-c": [newRow]]
        let model = MaintenanceListModel(
            scope: oldScope, service: service, tokenProvider: { "token" }
        )

        let oldTask = Task { await model.load() }
        await service.waitForListCall(propertyID: "property-rental", scope: .propertyAll)
        service.rows = [newRow]
        model.replaceScope(newScope)
        await model.load()
        XCTAssertEqual(model.requests.map(\.id), ["request-new"])

        await gate.resume()
        await oldTask.value
        XCTAssertEqual(model.scope, newScope)
        XCTAssertEqual(model.requests.map(\.id), ["request-new"])
        XCTAssertNil(model.error)
    }

    private static func request(
        id: String,
        tenancy: String,
        status: String = "submitted",
        role: String = "landlord",
        canWrite: Bool = true,
        propertyId: String = "property-rental",
        propertyName: String = "Home",
        unitId: String? = "unit-a",
        unitName: String? = "Unit A",
        createdAt: String = "2026-12-08T10:00:00Z"
    ) -> MaintenanceRequest {
        MaintenanceRequest(
            id: id, reference: "MR-000001", category: "plumbing", urgency: "routine",
            description: "Leak", accessWindow: nil, status: status, createdBy: "tenant",
            createdAt: createdAt, updatedAt: nil, lastEventAt: nil,
            tenancyId: tenancy, unitId: unitId, propertyId: propertyId,
            canWrite: canWrite, viewerRole: role,
            property: MaintenanceProperty(id: propertyId, name: propertyName),
            unit: unitId.flatMap { id in unitName.map { MaintenanceUnit(id: id, name: $0) } }, events: [],
            photoCount: 0, eventCount: 0
        )
    }
}

@MainActor
private final class ControlledMaintenanceService: MaintenanceDataServicing {
    struct SubmitCall {
        let clientRequestId: String
        let category: MaintenanceCategory
        let description: String
        let urgency: MaintenanceUrgency
        let accessWindow: String?
        let attachments: [MaintenanceAttachmentInput]
    }
    struct EventCall {
        let clientEventId: String
        let action: MaintenanceAction
        let body: String
        let expectedStatus: MaintenanceStatus?
    }
    final class Gate {
        private var continuation: CheckedContinuation<Void, Never>?
        func wait() async { await withCheckedContinuation { continuation = $0 } }
        func resume() { continuation?.resume(); continuation = nil }
    }

    var rows: [MaintenanceRequest] = []
    var bypassResponseFiltering = false
    var rowsByUnit: [String: [MaintenanceRequest]] = [:]
    var detail: MaintenanceRequest?
    var failUploadAttempts = 0
    var failSubmitAttempts = 0
    var eventError: MaintenanceServiceError?
    var beforeDetailHook: ((String) async -> Void)?
    var beforeListHook: ((String?, MaintenanceListScope) async -> Void)?
    private var detailContinuations: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var detailCallCounts: [String: Int] = [:]
    private var listContinuations: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var listCallCounts: [String: Int] = [:]
    private(set) var requestedUnitIDs: [String?] = []
    private(set) var requestedPropertyIDs: [String?] = []
    private(set) var requestedScopes: [MaintenanceListScope] = []
    var listCallCount: Int { requestedUnitIDs.count }
    var lastRequestedUnitID: String? { requestedUnitIDs.last ?? nil }
    private(set) var uploadCalls = 0
    private(set) var uploadedPaths: [String] = []
    private(set) var attemptedUploadPaths: [String] = []
    private(set) var submitCalls = 0
    private(set) var lastSubmit: SubmitCall?
    private(set) var lastUpload: MaintenancePhotoPayload?
    private(set) var eventCalls: [EventCall] = []

    func listRequests(
        propertyId: String?,
        scope: MaintenanceListScope,
        unitId: String?,
        accessToken: String
    ) async throws -> [MaintenanceRequest] {
        requestedUnitIDs.append(unitId)
        requestedPropertyIDs.append(propertyId)
        requestedScopes.append(scope)
        let key = "\(propertyId ?? "-").\(scope.rawValue).\(unitId ?? "")"
        listCallCounts[key, default: 0] += 1
        if listCallCounts[key] == 1 {
            for continuation in listContinuations[key] ?? [] { continuation.resume() }
            listContinuations[key] = []
        }
        await beforeListHook?(unitId, scope)
        if bypassResponseFiltering { return rows }
        if scope == .propertyAll || scope == .accessible {
            return rows.filter { propertyId == nil || $0.propertyId == propertyId }
        }
        if let unitId, let grouped = rowsByUnit[unitId] { return grouped }
        return rows.filter { $0.unitId == unitId }
    }

    func getRequest(requestId: String, accessToken: String) async throws -> MaintenanceRequest {
        detailCallCounts[requestId, default: 0] += 1
        if detailCallCounts[requestId] == 1 {
            for continuation in detailContinuations[requestId] ?? [] { continuation.resume() }
            detailContinuations[requestId] = []
        }
        await beforeDetailHook?(requestId)
        guard let detail else { throw MaintenanceServiceError.notAccessible }
        return detail
    }

    func submitRequest(
        tenancyId: String, clientRequestId: String, category: MaintenanceCategory,
        description: String, urgency: MaintenanceUrgency, accessWindow: String?,
        attachments: [MaintenanceAttachmentInput], accessToken: String
    ) async throws -> MaintenanceSubmissionResult {
        submitCalls += 1
        lastSubmit = SubmitCall(
            clientRequestId: clientRequestId, category: category, description: description,
            urgency: urgency, accessWindow: accessWindow, attachments: attachments
        )
        if submitCalls <= failSubmitAttempts { throw MaintenanceServiceError.network }
        return MaintenanceSubmissionResult(id: "request-new", reference: "MR-000009", status: "submitted")
    }

    func addEvent(
        requestId: String, clientEventId: String, action: MaintenanceAction,
        body: String, expectedStatus: MaintenanceStatus?,
        attachments: [MaintenanceAttachmentInput], accessToken: String
    ) async throws -> MaintenanceEventResult {
        eventCalls.append(EventCall(
            clientEventId: clientEventId, action: action, body: body, expectedStatus: expectedStatus
        ))
        if let eventError { throw eventError }
        return MaintenanceEventResult(
            id: "event-\(eventCalls.count)", requestId: requestId,
            status: expectedStatus?.rawValue, createdAt: nil, duplicate: false
        )
    }

    func uploadPhoto(
        tenancyId: String, userId: String, photo: MaintenancePhotoPayload, accessToken: String
    ) async throws -> String {
        uploadCalls += 1
        lastUpload = photo
        let path = photo.storagePath ?? "\(tenancyId)/\(userId)/\(photo.id).\(photo.fileExtension)"
        attemptedUploadPaths.append(path)
        if uploadCalls <= failUploadAttempts { throw MaintenanceServiceError.network }
        uploadedPaths.append(path)
        var updated = photo
        updated.storagePath = path
        lastUpload = updated
        return path
    }

    func downloadAttachment(attachmentId: String, accessToken: String) async throws -> MaintenanceDownload {
        throw MaintenanceServiceError.notAccessible
    }

    func waitForDetailCall(_ id: String) async {
        if detailCallCounts[id, default: 0] > 0 { return }
        await withCheckedContinuation { continuation in
            detailContinuations[id, default: []].append(continuation)
        }
    }

    func waitForListCall(propertyID: String?, scope: MaintenanceListScope, unitID: String? = nil) async {
        let key = "\(propertyID ?? "-").\(scope.rawValue).\(unitID ?? "")"
        if listCallCounts[key, default: 0] > 0 { return }
        await withCheckedContinuation { continuation in
            listContinuations[key, default: []].append(continuation)
        }
    }
}
