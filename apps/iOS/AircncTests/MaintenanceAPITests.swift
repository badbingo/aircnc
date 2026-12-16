import XCTest
@testable import Aircnc

final class MaintenanceAPITests: XCTestCase {
    override func setUp() {
        super.setUp()
        MaintenanceHTTPStub.reset()
    }

    override func tearDown() {
        MaintenanceHTTPStub.reset()
        super.tearDown()
    }

    func testRPCBodiesExpectedStatusAndNestedDecoding() async throws {
        let requestID = "request-1"
        let eventID = "22222222-2222-4222-8222-222222222222"
        MaintenanceHTTPStub.handler = { request in
            switch request.url?.lastPathComponent {
            case "get_maintenance_request":
                return (200, Data("[[{\"id\":\"\(requestID)\",\"reference\":\"MR-000101\",\"category\":\"plumbing\",\"urgency\":\"routine\",\"description\":\"Leak\",\"status\":\"submitted\",\"created_at\":\"2026-12-08T10:00:00Z\",\"tenancy_id\":\"tenancy-a\",\"unit_id\":\"unit-a\",\"property_id\":\"property-a\",\"can_write\":true,\"viewer_role\":\"landlord\",\"property\":{\"id\":\"property-a\",\"name\":\"Home\"},\"unit\":{\"id\":\"unit-a\",\"name\":\"A\"},\"events\":[]}]]".utf8))
            case "add_maintenance_event":
                return (200, Data("{\"id\":\"event-1\",\"request_id\":\"\(requestID)\",\"status\":\"in_progress\",\"duplicate\":false}".utf8))
            case "get_maintenance_attachment_access":
                return (200, Data("[]".utf8))
            default:
                XCTFail("Unexpected path \(request.url?.path ?? "")")
                return (500, Data())
            }
        }
        let client = try makeClient()
        let request = try await client.getRequest(requestId: requestID, accessToken: "jwt")
        XCTAssertEqual(request.reference, "MR-000101")
        _ = try await client.addEvent(
            requestId: requestID, clientEventId: eventID, action: .acknowledge,
            body: "", expectedStatus: .submitted, attachments: [], accessToken: "jwt"
        )
        do {
            _ = try await client.downloadAttachment(attachmentId: "missing", accessToken: "jwt")
            XCTFail("Empty access rows must deny storage")
        } catch let error as MaintenanceServiceError {
            XCTAssertEqual(error, .notAccessible)
        }

        let get = try XCTUnwrap(MaintenanceHTTPStub.requests.first { $0.url?.lastPathComponent == "get_maintenance_request" })
        XCTAssertEqual(try body(get)["p_request_id"] as? String, requestID)
        let event = try XCTUnwrap(MaintenanceHTTPStub.requests.first { $0.url?.lastPathComponent == "add_maintenance_event" })
        let body = try body(event)
        XCTAssertEqual(body["p_client_event_id"] as? String, eventID)
        XCTAssertEqual(body["p_expected_status"] as? String, "submitted")
        XCTAssertEqual(body["p_action"] as? String, "acknowledge")
        let access = try XCTUnwrap(MaintenanceHTTPStub.requests.last)
        XCTAssertEqual(access.value(forHTTPHeaderField: "Authorization"), "Bearer jwt")
    }

    func testCancelRPCPreservesOptionalReasonAndExpectedStatus() async throws {
        let requestID = "request-1"
        let eventID = "22222222-2222-4222-8222-222222222223"
        MaintenanceHTTPStub.handler = { request in
            guard request.url?.lastPathComponent == "add_maintenance_event" else {
                XCTFail("Unexpected path \(request.url?.path ?? "")")
                return (500, Data())
            }
            return (200, Data("{\"id\":\"event-cancel\",\"request_id\":\"\(requestID)\",\"status\":\"cancelled\",\"duplicate\":false}".utf8))
        }
        let client = try makeClient()
        _ = try await client.addEvent(
            requestId: requestID, clientEventId: eventID, action: .cancel,
            body: "", expectedStatus: .reopened, attachments: [], accessToken: "jwt"
        )
        let request = try XCTUnwrap(MaintenanceHTTPStub.requests.first)
        let body = try body(request)
        XCTAssertEqual(body["p_action"] as? String, "cancel")
        XCTAssertEqual(body["p_body"] as? String, "")
        XCTAssertEqual(body["p_expected_status"] as? String, "reopened")
        XCTAssertEqual(body["p_client_event_id"] as? String, eventID)
    }

    func testLandlordSubmissionUsesOwnedUnitRPCWithoutTenancy() async throws {
        let clientRequestID = "22222222-2222-4222-8222-222222222222"
        MaintenanceHTTPStub.handler = { request in
            switch request.url?.lastPathComponent {
            case "submit_landlord_maintenance_request":
                return (200, Data("{\"id\":\"request-new\",\"reference\":\"MR-000201\",\"status\":\"submitted\",\"created_at\":\"2026-12-10T12:00:00Z\",\"duplicate\":false}".utf8))
            case "get_maintenance_request":
                return (200, Data("[[{\"id\":\"request-new\",\"reference\":\"MR-000201\",\"category\":\"plumbing\",\"urgency\":\"routine\",\"description\":\"Owner found a leak\",\"status\":\"submitted\",\"created_at\":\"2026-12-10T12:00:00Z\",\"tenancy_id\":null,\"unit_id\":\"unit-a\",\"property_id\":\"property-a\",\"can_write\":true,\"viewer_role\":\"landlord\",\"property\":{\"id\":\"property-a\",\"name\":\"Home\"},\"unit\":{\"id\":\"unit-a\",\"name\":\"A\"},\"events\":[]}]]".utf8))
            default:
                XCTFail("Unexpected path \(request.url?.path ?? "")")
                return (500, Data())
            }
        }
        let client = try makeClient()
        let context = MaintenanceContext(
            propertyId: "property-a", unitId: "unit-a", tenancyId: nil,
            isLandlord: true, canWrite: true
        )
        let result = try await client.submitUnitRequest(
            context: context, clientRequestId: clientRequestID, category: .plumbing,
            description: "Owner found a leak", urgency: .routine,
            accessWindow: nil, attachments: [], accessToken: "jwt"
        )
        XCTAssertEqual(result.id, "request-new")
        let request = try XCTUnwrap(MaintenanceHTTPStub.requests.first)
        let body = try body(request)
        XCTAssertEqual(body["p_unit_id"] as? String, "unit-a")
        XCTAssertNil(body["p_tenancy_id"])
        XCTAssertEqual(body["p_client_request_id"] as? String, clientRequestID)
        XCTAssertEqual(body["p_category"] as? String, "plumbing")
        let detail = try await client.getRequest(requestId: "request-new", accessToken: "jwt")
        XCTAssertNil(detail.tenancyId)
    }

    func testUploadUsesStablePathUpsertAndAuthenticatedPrivateDownload() async throws {
        let png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2])
        var uploadPaths: [String] = []
        MaintenanceHTTPStub.handler = { request in
            if request.url?.path.hasPrefix("/storage/v1/object/maintenance-files/") == true {
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-upsert"), "true")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer jwt")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "image/png")
                uploadPaths.append(request.url?.path ?? "")
                return (200, Data("{}".utf8))
            }
            if request.url?.lastPathComponent == "get_maintenance_attachment_access" {
                return (200, Data("[{\"storage_path\":\"tenancy-a/user-a/photo.png\",\"mime_type\":\"image/png\",\"size_bytes\":10,\"kind\":\"photo\"}]".utf8))
            }
            if request.url?.path == "/storage/v1/object/authenticated/maintenance-files/tenancy-a/user-a/photo.png" {
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer jwt")
                XCTAssertNil(request.url?.query)
                return (200, png)
            }
            XCTFail("Unexpected request \(request.url?.path ?? "")")
            return (404, Data())
        }
        let client = try makeClient()
        var photo = try XCTUnwrap(MaintenancePhotoPayload(data: png, id: "photo-uuid"))
        let first = try await client.uploadPhoto(
            tenancyId: "tenancy-a", userId: "user-a", photo: photo, accessToken: "jwt"
        )
        photo.storagePath = first
        let second = try await client.uploadPhoto(
            tenancyId: "tenancy-a", userId: "user-a", photo: photo, accessToken: "jwt"
        )
        XCTAssertEqual(first, second)
        XCTAssertEqual(uploadPaths.count, 2)
        XCTAssertEqual(Set(uploadPaths).count, 1)
        XCTAssertTrue(first.hasSuffix("photo-uuid.png"))

        let download = try await client.downloadAttachment(attachmentId: "attachment-1", accessToken: "jwt")
        XCTAssertEqual(try Data(contentsOf: download.url), png)
        try? FileManager.default.removeItem(at: download.url)
    }

    func testStateConflictMappingAndValidation() async throws {
        MaintenanceHTTPStub.handler = { request in
            let response = """
            {"code":"P0001","message":"request status changed; refresh the timeline and retry"}
            """
            return (403, Data(response.utf8))
        }
        let client = try makeClient()
        do {
            _ = try await client.addEvent(
                requestId: "request-1", clientEventId: "22222222-2222-4222-8222-222222222222",
                action: .close, body: "", expectedStatus: .resolved, attachments: [], accessToken: "jwt"
            )
            XCTFail("Expected stale status failure")
        } catch let error as MaintenanceServiceError {
            XCTAssertEqual(error, .stateConflict)
        }
    }

    func testHouseholdDraftValidationAndFrequencyEncoding() throws {
        let draft = try HouseholdServiceDraft(
            displayName: "Fictional Gardener",
            contactPhone: "+1 555 010 4004",
            contactEmail: "gardener@example.com",
            weekdays: [3, 3, 1],
            serviceDetails: "Weeding"
        ).validated()
        XCTAssertEqual(draft.weekdays, [1, 3])
        XCTAssertNil(draft.monthlyCount)
        XCTAssertThrowsError(try HouseholdServiceDraft(displayName: "No frequency").validated()) {
            XCTAssertEqual($0 as? HouseholdServiceValidationError, .frequencyRequired)
        }
        XCTAssertThrowsError(try HouseholdServiceDraft(displayName: "Bad count", monthlyCount: 0).validated()) {
            XCTAssertEqual($0 as? HouseholdServiceValidationError, .invalidMonthlyCount)
        }
        XCTAssertThrowsError(try HouseholdServiceDraft(displayName: "Bad phone", contactPhone: "abc", weekdays: [3]).validated()) {
            XCTAssertEqual($0 as? HouseholdServiceValidationError, .invalidPhone)
        }
        let record = HouseholdServiceProvider(
            id: "provider-1", propertyId: "property-1", displayName: "Pool",
            weekdays: [], monthlyCount: 2
        )
        let data = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(HouseholdServiceProvider.self, from: data)
        XCTAssertEqual(decoded.monthlyCount, 2)
        XCTAssertEqual(decoded.phoneURL, nil)
    }

    @MainActor
    func testHouseholdSaveSeparatesWriteFailureFromRefreshFailure() async throws {
        let service = HouseholdModelStub()
        let model = HouseholdServiceModel(
            propertyID: "property-1",
            service: service,
            tokenProvider: { "jwt" }
        )
        let draft = HouseholdServiceDraft(displayName: "Fictional Gardener", weekdays: [3])
        service.failNextCreate = true
        var saved = await model.save(draft, editing: nil)
        XCTAssertFalse(saved)
        XCTAssertNotNil(model.saveError)
        XCTAssertEqual(service.createAttempts, 1)
        XCTAssertEqual(service.createCalls, 0)

        service.failNextCreate = false
        service.failNextRefresh = true
        saved = await model.save(draft, editing: nil)
        XCTAssertTrue(saved)
        XCTAssertNil(model.saveError)
        XCTAssertTrue(model.refreshWarning)
        XCTAssertEqual(model.providers.count, 1)
        XCTAssertEqual(service.createAttempts, 2)
        XCTAssertEqual(service.createCalls, 1)
    }

    @MainActor
    func testHouseholdRejectsCrossPropertyResponseAndFiltersUnitScope() async throws {
        let service = HouseholdModelStub()
        service.rows = [
            HouseholdServiceProvider(id: "p1", propertyId: "property-1", displayName: "Gardener", weekdays: [3]),
            HouseholdServiceProvider(id: "p2", propertyId: "property-1", unitId: "unit-b", displayName: "Pool", monthlyCount: 2),
            HouseholdServiceProvider(id: "p3", propertyId: "property-2", displayName: "Other", weekdays: [1])
        ]
        let model = HouseholdServiceModel(
            propertyID: "property-1", unitFilter: "unit-b",
            service: service, tokenProvider: { "jwt" }
        )
        await model.load()
        XCTAssertNotNil(model.loadError)
        XCTAssertFalse(model.didLoad)

        service.rows.removeLast()
        await model.load()
        XCTAssertTrue(model.didLoad)
        XCTAssertEqual(model.activeProviders.map(\.id).sorted(), ["p1", "p2"])
    }

    func testHouseholdMissingTableIsServerErrorNotInvalidInput() {
        let missingTable = AircncError(.server, detail: "Could not find the table 'public.household_service_providers' in the schema cache")
        XCTAssertEqual(HouseholdServiceError(missingTable), .server)
        let missingRelation = AircncError(.server, detail: "relation public.household_service_providers does not exist")
        XCTAssertEqual(HouseholdServiceError(missingRelation), .server)
        let constraint = AircncError(.server, detail: "household_service_providers_frequency_required")
        XCTAssertEqual(HouseholdServiceError(constraint), .invalidInput)
    }

    @MainActor
    func testHouseholdStaleLoadCannotOverwriteArchiveWrite() async throws {
        let service = HouseholdModelStub()
        let original = HouseholdServiceProvider(id: "p1", propertyId: "property-1", displayName: "Gardener", weekdays: [3])
        service.rows = [original]
        let gate = HouseholdLoadGate()
        service.loadGate = gate
        let model = HouseholdServiceModel(
            propertyID: "property-1",
            service: service,
            tokenProvider: { "jwt" }
        )

        let loadTask = Task { await model.load() }
        await gate.waitForLoadToStart()
        await model.setArchived(original, archived: true)
        XCTAssertNotNil(model.providers.first?.archivedAt)

        await gate.release(with: [original])
        await loadTask.value
        XCTAssertNotNil(model.providers.first?.archivedAt, "Stale GET replaced the successful archive")
        XCTAssertFalse(model.isLoading)
        XCTAssertNil(model.actionError)
    }

    @MainActor
    func testHouseholdFailedRefreshKeepsExistingRosterAndExposesError() async throws {
        let service = HouseholdModelStub()
        service.rows = [
            HouseholdServiceProvider(id: "p1", propertyId: "property-1", displayName: "Gardener", weekdays: [3])
        ]
        let model = HouseholdServiceModel(
            propertyID: "property-1",
            service: service,
            tokenProvider: { "jwt" }
        )
        await model.load()
        XCTAssertTrue(model.didLoad)
        XCTAssertNil(model.loadError)

        service.failNextRefresh = true
        await model.load()
        XCTAssertNotNil(model.loadError)
        XCTAssertTrue(model.didLoad)
        XCTAssertEqual(model.activeProviders.map(\.id), ["p1"])

        await model.load()
        XCTAssertNil(model.loadError)
        XCTAssertEqual(model.activeProviders.count, 1)
    }

    @MainActor
    func testHouseholdArchiveCanRunForDifferentProviders() async throws {
        let service = HouseholdModelStub()
        let first = HouseholdServiceProvider(id: "p1", propertyId: "property-1", displayName: "Gardener", weekdays: [3])
        let second = HouseholdServiceProvider(id: "p2", propertyId: "property-1", displayName: "Pool", monthlyCount: 2)
        service.rows = [first, second]
        let gate = HouseholdArchiveGate()
        service.archiveGate = gate
        let model = HouseholdServiceModel(
            propertyID: "property-1",
            service: service,
            tokenProvider: { "jwt" }
        )

        let firstTask = Task { await model.setArchived(first, archived: true) }
        await gate.waitForFirstArchiveToStart()
        XCTAssertTrue(model.isArchiving(first))
        XCTAssertFalse(model.isArchiving(second))

        await model.setArchived(second, archived: true)
        XCTAssertNotNil(model.providers.first(where: { $0.id == "p2" })?.archivedAt)
        XCTAssertNil(model.actionError)

        await gate.releaseFirstArchive()
        await firstTask.value
        XCTAssertNotNil(model.providers.first(where: { $0.id == "p1" })?.archivedAt)
        XCTAssertFalse(model.isArchiving(first))
    }

    @MainActor
    func testHouseholdDeleteSuccessAndFailureKeepRosterConsistent() async throws {
        let service = HouseholdModelStub()
        let provider = HouseholdServiceProvider(id: "p1", propertyId: "property-1", displayName: "Gardener", weekdays: [3])
        service.rows = [provider]
        let model = HouseholdServiceModel(propertyID: "property-1", service: service, tokenProvider: { "jwt" })
        await model.load()

        service.failNextDelete = true
        var deleted = await model.delete(provider)
        XCTAssertFalse(deleted)
        XCTAssertEqual(model.providers.map(\.id), ["p1"])
        XCTAssertEqual(model.actionError, .forbidden)

        deleted = await model.delete(provider)
        XCTAssertTrue(deleted)
        XCTAssertTrue(model.providers.isEmpty)
        XCTAssertNil(model.actionError)
        XCTAssertEqual(service.deleteAttempts, 2)
    }

    @MainActor
    func testHouseholdDeleteIgnoresSecondSubmitWhileDeleting() async throws {
        let service = HouseholdModelStub()
        let provider = HouseholdServiceProvider(id: "p1", propertyId: "property-1", displayName: "Gardener", weekdays: [3])
        service.rows = [provider]
        let gate = HouseholdDeleteGate()
        service.deleteGate = gate
        let model = HouseholdServiceModel(propertyID: "property-1", service: service, tokenProvider: { "jwt" })

        let first = Task { await model.delete(provider) }
        await gate.waitForFirstDeleteToStart()
        XCTAssertTrue(model.isDeleting(provider))
        let second = await model.delete(provider)
        XCTAssertFalse(second)
        XCTAssertEqual(service.deleteAttempts, 1)

        await gate.releaseFirstDelete()
        let firstResult = await first.value
        XCTAssertTrue(firstResult)
        XCTAssertTrue(model.providers.isEmpty)
        XCTAssertFalse(model.isDeleting(provider))
    }

    func testDeleteHouseholdProviderBuildsScopedRequest() async throws {
        let provider = makeAPIHousehold()
        MaintenanceHTTPStub.handler = { _ in
            (200, try JSONEncoder().encode([provider]))
        }
        let client = try makeClient()

        try await client.deleteProvider(provider, accessToken: "jwt")

        let request = try XCTUnwrap(MaintenanceHTTPStub.requests.first)
        XCTAssertEqual(request.httpMethod, "DELETE")
        XCTAssertEqual(request.url?.path, "/rest/v1/household_service_providers")
        let query = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value) }), [
            "id": "eq.\(provider.id)",
            "property_id": "eq.\(provider.propertyId)"
        ])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Prefer"), "return=representation")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer jwt")
    }

    func testDeleteHouseholdProviderRejectsInvalidRepresentationAndNon2xx() async throws {
        let provider = makeAPIHousehold()
        let encoder = JSONEncoder()
        let cases: [(String, Data)] = [
            ("empty", Data("[]".utf8)),
            ("multiple", try encoder.encode([provider, provider])),
            ("wrong ID", try encoder.encode([makeAPIHousehold(id: UUID().uuidString)])),
            ("wrong property", try encoder.encode([makeAPIHousehold(propertyID: UUID().uuidString)]))
        ]
        let client = try makeClient()

        for (name, representation) in cases {
            MaintenanceHTTPStub.handler = { _ in (200, representation) }
            do {
                try await client.deleteProvider(provider, accessToken: "jwt")
                XCTFail("Expected \(name) representation to be rejected")
            } catch let error as HouseholdServiceError {
                XCTAssertEqual(error, name == "empty" ? .notFound : .invalidResponse, name)
            }
        }

        MaintenanceHTTPStub.handler = { _ in
            (403, Data(#"{"code":"42501","message":"permission denied for table household_service_providers"}"#.utf8))
        }
        do {
            try await client.deleteProvider(provider, accessToken: "jwt")
            XCTFail("Expected forbidden error")
        } catch let error as HouseholdServiceError {
            XCTAssertEqual(error, .forbidden)
        }
    }

    func testDeletePlanBuildsScopedRequestAndChecksReturnedRow() async throws {
        let plan = makeAPIPlan()
        MaintenanceHTTPStub.handler = { _ in
            (200, try JSONEncoder().encode([plan]))
        }
        let client = try makeClient()

        try await client.deletePlan(plan, accessToken: "jwt")

        let request = try XCTUnwrap(MaintenanceHTTPStub.requests.first)
        XCTAssertEqual(request.httpMethod, "DELETE")
        XCTAssertEqual(request.url?.path, "/rest/v1/maintenance_plans")
        let query = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value) }), [
            "id": "eq.plan-1",
            "property_id": "eq.property-1",
            "unit_id": "eq.unit-1"
        ])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Prefer"), "return=representation")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer jwt")
    }

    func testDeletePlanRejectsInvalidRepresentationAndScopeMismatch() async throws {
        let plan = makeAPIPlan()
        let encoder = JSONEncoder()
        let cases: [(String, Data)] = [
            ("empty", Data("[]".utf8)),
            ("multiple", try encoder.encode([plan, plan])),
            ("wrong ID", try encoder.encode([makeAPIPlan(id: "plan-other")])),
            ("wrong property", try encoder.encode([makeAPIPlan(propertyID: "property-other")])),
            ("wrong unit", try encoder.encode([makeAPIPlan(unitID: "unit-other")]))
        ]
        let client = try makeClient()

        for (name, representation) in cases {
            MaintenanceHTTPStub.handler = { _ in (200, representation) }
            do {
                try await client.deletePlan(plan, accessToken: "jwt")
                XCTFail("Expected \(name) representation to be rejected")
            } catch let error as MaintenancePlanError {
                XCTAssertEqual(error, .invalidResponse, name)
            } catch {
                XCTFail("Unexpected error for \(name): \(error)")
            }
        }
    }

    func testDeletePlanNon2xxIsRejected() async throws {
        MaintenanceHTTPStub.handler = { _ in
            (403, Data(#"{"code":"42501","message":"permission denied for table maintenance_plans"}"#.utf8))
        }
        let client = try makeClient()

        do {
            try await client.deletePlan(makeAPIPlan(), accessToken: "jwt")
            XCTFail("Expected forbidden error")
        } catch let error as MaintenancePlanError {
            XCTAssertEqual(error, .forbidden)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    private func makeAPIHousehold(
        id: String = "11111111-1111-4111-8111-111111111111",
        propertyID: String = "22222222-2222-4222-8222-222222222222"
    ) -> HouseholdServiceProvider {
        HouseholdServiceProvider(
            id: id,
            propertyId: propertyID,
            displayName: "Fictional Gardener",
            weekdays: [3]
        )
    }

    private func makeAPIPlan(
        id: String = "plan-1",
        propertyID: String = "property-1",
        unitID: String = "unit-1"
    ) -> MaintenancePlan {
        MaintenancePlan(
            id: id,
            propertyId: propertyID,
            unitId: unitID,
            assetId: nil,
            title: "HVAC check",
            description: "",
            category: MaintenancePlanCategory.hvac.rawValue,
            intervalValue: 3,
            intervalUnit: .month,
            lastCompletedOn: nil,
            nextDueOn: "2027-01-15",
            remindDaysBefore: 14,
            isActive: true
        )
    }

    private func makeClient() throws -> SupabaseAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MaintenanceHTTPStub.self]
        let session = URLSession(configuration: configuration)
        let config = try PublicSupabaseConfig.read(
            environment: [
                "AIRCNC_SUPABASE_URL": "https://example.supabase.co",
                "AIRCNC_SUPABASE_ANON_KEY": "public-anon"
            ],
            infoDictionary: nil, loadBundleResource: false
        )
        return SupabaseAPIClient(config: config, session: session)
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

@MainActor
private final class HouseholdModelStub: HouseholdServiceProviding {
    var rows: [HouseholdServiceProvider] = []
    var failNextCreate = false
    var failNextRefresh = false
    var createCalls = 0
    var createAttempts = 0
    var loadGate: HouseholdLoadGate?
    var archiveGate: HouseholdArchiveGate?
    var deleteGate: HouseholdDeleteGate?
    var failNextDelete = false
    private(set) var deleteAttempts = 0

    func loadProviders(propertyID: String, includeArchived: Bool, accessToken: String) async throws -> [HouseholdServiceProvider] {
        if let loadGate {
            self.loadGate = nil
            return try await loadGate.waitForRelease()
        }
        if failNextRefresh {
            failNextRefresh = false
            throw HouseholdServiceError.network
        }
        return rows.filter { includeArchived || !$0.isArchived }
    }

    func createProvider(propertyID: String, draft: HouseholdServiceDraft, accessToken: String) async throws -> HouseholdServiceProvider {
        createAttempts += 1
        if failNextCreate {
            failNextCreate = false
            throw HouseholdServiceError.network
        }
        createCalls += 1
        let record = HouseholdServiceProvider(id: "created-\(createCalls)", propertyId: propertyID, unitId: draft.unitID, displayName: draft.displayName, weekdays: draft.weekdays, monthlyCount: draft.monthlyCount)
        rows.append(record)
        return record
    }

    func updateProvider(id: String, propertyID: String, draft: HouseholdServiceDraft, accessToken: String) async throws -> HouseholdServiceProvider {
        fatalError("Not used in these tests")
    }

    func setProviderArchived(id: String, propertyID: String, archived: Bool, accessToken: String) async throws -> HouseholdServiceProvider {
        if id == "p1", let archiveGate {
            self.archiveGate = nil
            await archiveGate.waitForRelease()
        }
        guard var provider = rows.first(where: { $0.id == id }) else {
            throw HouseholdServiceError.invalidResponse
        }
        provider.archivedAt = archived ? "2026-12-10T12:00:00Z" : nil
        if let index = rows.firstIndex(where: { $0.id == id }) {
            rows[index] = provider
        }
        return provider
    }

    func deleteProvider(id: String, propertyID: String, accessToken: String) async throws {
        deleteAttempts += 1
        if id == "p1", let deleteGate {
            self.deleteGate = nil
            await deleteGate.waitForRelease()
        }
        if failNextDelete {
            failNextDelete = false
            throw HouseholdServiceError.forbidden
        }
        guard let index = rows.firstIndex(where: { $0.id == id && $0.propertyId == propertyID }) else {
            throw HouseholdServiceError.notFound
        }
        rows.remove(at: index)
    }
}

private actor HouseholdDeleteGate {
    private var started: CheckedContinuation<Void, Never>?
    private var released: CheckedContinuation<Void, Never>?
    private var didStart = false

    func waitForFirstDeleteToStart() async {
        if didStart { return }
        await withCheckedContinuation { started = $0 }
    }

    func waitForRelease() async {
        didStart = true
        started?.resume()
        started = nil
        await withCheckedContinuation { released = $0 }
    }

    func releaseFirstDelete() {
        released?.resume()
        released = nil
    }
}

private actor HouseholdLoadGate {
    private var started: CheckedContinuation<Void, Never>?
    private var released: CheckedContinuation<[HouseholdServiceProvider], Error>?
    private var didStart = false
    private var pendingRows: [HouseholdServiceProvider]?

    func waitForLoadToStart() async {
        if didStart { return }
        await withCheckedContinuation { started = $0 }
    }

    func waitForRelease() async throws -> [HouseholdServiceProvider] {
        didStart = true
        started?.resume()
        started = nil
        if let pendingRows { return pendingRows }
        return try await withCheckedThrowingContinuation { released = $0 }
    }

    func release(with rows: [HouseholdServiceProvider]) {
        pendingRows = rows
        released?.resume(returning: rows)
        released = nil
    }
}

private actor HouseholdArchiveGate {
    private var started: CheckedContinuation<Void, Never>?
    private var released: CheckedContinuation<Void, Never>?
    private var didStart = false
    private var isReleased = false

    func waitForFirstArchiveToStart() async {
        if didStart { return }
        await withCheckedContinuation { started = $0 }
    }

    func waitForRelease() async {
        didStart = true
        started?.resume()
        started = nil
        if isReleased { return }
        await withCheckedContinuation { released = $0 }
    }

    func releaseFirstArchive() {
        isReleased = true
        released?.resume()
        released = nil
    }
}

private final class MaintenanceHTTPStub: URLProtocol {
    static var requests: [URLRequest] = []
    static var handler: ((URLRequest) throws -> (Int, Data))?

    static func reset() {
        requests = []
        handler = nil
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var captured = request
        if captured.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data()
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 8192)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
                let count = stream.read(buffer, maxLength: 8192)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            captured.httpBody = data
        }
        Self.requests.append(captured)
        do {
            let (status, data) = try Self.handler?(captured) ?? (500, Data())
            let response = HTTPURLResponse(
                url: captured.url!, statusCode: status, httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty { client?.urlProtocol(self, didLoad: data) }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
