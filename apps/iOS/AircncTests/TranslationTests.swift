import XCTest
@testable import Aircnc

final class TranslationAPITests: XCTestCase {
    override func setUp() {
        super.setUp()
        TranslationHTTPStub.reset()
    }

    override func tearDown() {
        TranslationHTTPStub.reset()
        super.tearDown()
    }

    func testMessageEventAndRequestPayloadsUseServerResourcesOnly() async throws {
        let messageID = "11111111-1111-4111-8111-111111111111"
        let eventID = "22222222-2222-4222-8222-222222222222"
        let requestID = "33333333-3333-4333-8333-333333333333"
        var responseByResource: [String: String] = [
            messageID: "Hello", eventID: "Technician arrived.", requestID: "Kitchen leak"
        ]
        TranslationHTTPStub.handler = { request in
            XCTAssertEqual(request.url?.path, "/functions/v1/translate-text")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer user-jwt")
            XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "public-anon")
            let body = try XCTUnwrap(Self.json(request))
            XCTAssertEqual(Set(body.keys), ["kind", "resource_id", "target_language", "field"])
            XCTAssertNil(body["body"])
            XCTAssertNil(body["description"])
            XCTAssertNil(body["source_text"])
            let id = try XCTUnwrap(body["resource_id"] as? String)
            let target = try XCTUnwrap(body["target_language"] as? String)
            return (200, Data("""
            {"translated_text":"\(responseByResource[id]!)","target_language":"\(target)","cached":false}
            """.utf8))
        }
        let client = try makeClient()

        let message = try await client.translate(
            kind: .message, resourceID: messageID, field: .body, target: .en, accessToken: "user-jwt"
        )
        let event = try await client.translate(
            kind: .maintenanceEvent, resourceID: eventID, field: .body, target: .en, accessToken: "user-jwt"
        )
        let request = try await client.translate(
            kind: .maintenanceRequest, resourceID: requestID, field: .description,
            target: .zhHans, accessToken: "user-jwt"
        )
        XCTAssertEqual([message, event, request], ["Hello", "Technician arrived.", "Kitchen leak"])

        let bodies = try TranslationHTTPStub.requests.map { try XCTUnwrap(Self.json($0)) }
        XCTAssertEqual(bodies[0]["kind"] as? String, "message")
        XCTAssertEqual(bodies[0]["field"] as? String, "body")
        XCTAssertEqual(bodies[0]["target_language"] as? String, "en")
        XCTAssertEqual(bodies[1]["kind"] as? String, "maintenance_event")
        XCTAssertEqual(bodies[1]["field"] as? String, "body")
        XCTAssertEqual(bodies[2]["kind"] as? String, "maintenance_request")
        XCTAssertEqual(bodies[2]["field"] as? String, "description")
        XCTAssertEqual(bodies[2]["target_language"] as? String, "zh-Hans")
    }

    func testRateLimitAndInvalidResponseAreDistinct() async throws {
        let client = try makeClient()
        TranslationHTTPStub.handler = { _ in (429, Data("{\"message\":\"rate limit\"}".utf8)) }
        await assertTranslationError(.rateLimited, client: client)

        TranslationHTTPStub.handler = { _ in (503, Data()) }
        await assertTranslationError(.unavailable, client: client)

        TranslationHTTPStub.handler = { _ in
            (200, Data("{\"translated_text\":\"  \",\"target_language\":\"en\"}".utf8))
        }
        await assertTranslationError(.invalidResponse, client: client)

        TranslationHTTPStub.handler = { _ in
            (200, Data("{\"translated_text\":\"你好\",\"target_language\":\"zh-Hans\"}".utf8))
        }
        await assertTranslationError(.invalidResponse, client: client)
    }

    private func assertTranslationError(
        _ expected: TranslationServiceError,
        client: SupabaseAPIClient,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await client.translate(
                kind: .message, resourceID: "message-1", field: .body,
                target: .en, accessToken: "user-jwt"
            )
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch let error as TranslationServiceError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Unexpected error \(error)", file: file, line: line)
        }
    }

    private func makeClient() throws -> SupabaseAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationHTTPStub.self]
        let session = URLSession(configuration: configuration)
        let config = try PublicSupabaseConfig.read(
            environment: [
                "AIRCNC_SUPABASE_URL": "https://example.supabase.co",
                "AIRCNC_SUPABASE_ANON_KEY": "public-anon"
            ],
            infoDictionary: nil,
            loadBundleResource: false
        )
        return SupabaseAPIClient(config: config, session: session)
    }

    private static func json(_ request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

@MainActor
final class TranslationCoordinatorTests: XCTestCase {
    func testSuccessToggleAndPerResourceIndependence() async throws {
        let service = ControlledTranslationService()
        service.results["message-1"] = .success("Hello")
        service.results["message-2"] = .success("Good morning")
        let coordinator = TranslationCoordinator(service: service, tokenProvider: { "jwt" })
        let first = resource(scope: "tenancy-a", id: "message-1")
        let second = resource(scope: "tenancy-a", id: "message-2")

        let firstTask = coordinator.translate(first)
        XCTAssertEqual(coordinator.state(for: first).phase, .loading)
        XCTAssertEqual(coordinator.state(for: second).phase, .idle)
        await firstTask?.value
        let secondTask = coordinator.translate(second)
        await secondTask?.value

        XCTAssertEqual(coordinator.state(for: first).phase, .translated)
        XCTAssertEqual(coordinator.state(for: first).translatedText, "Hello")
        XCTAssertEqual(coordinator.state(for: second).translatedText, "Good morning")
        XCTAssertEqual(coordinator.state(for: first).displayedText(original: "你好"), "Hello")
        coordinator.toggleOriginal(first)
        XCTAssertFalse(coordinator.state(for: first).isShowingTranslation)
        XCTAssertEqual(coordinator.state(for: first).displayedText(original: "你好"), "你好")
        XCTAssertEqual(coordinator.state(for: second).displayedText(original: "早上好"), "Good morning")
        coordinator.toggleOriginal(first)
        XCTAssertEqual(coordinator.state(for: first).displayedText(original: "你好"), "Hello")
        XCTAssertEqual(service.calls.map(\.resourceID), ["message-1", "message-2"])
        XCTAssertEqual(service.calls.first?.field, .body)
        XCTAssertEqual(service.calls.first?.target, .en)
    }

    func testFailureRateLimitAndRetryUseSameResource() async throws {
        let service = ControlledTranslationService()
        service.results["event-1"] = .failure(.unavailable)
        let coordinator = TranslationCoordinator(service: service, tokenProvider: { "jwt" })
        let resource = resource(
            scope: "request-1", kind: .maintenanceEvent, id: "event-1", target: .zhHans
        )

        await coordinator.retry(resource)?.value
        XCTAssertEqual(coordinator.state(for: resource).phase, .error)
        XCTAssertEqual(coordinator.state(for: resource).failure, .unavailable)
        XCTAssertEqual(coordinator.state(for: resource).displayedText(original: "Original"), "Original")

        service.results["event-1"] = .failure(.rateLimited)
        await coordinator.retry(resource)?.value
        XCTAssertEqual(coordinator.state(for: resource).failure, .rateLimited)

        service.results["event-1"] = .success("译文")
        await coordinator.retry(resource)?.value
        XCTAssertEqual(coordinator.state(for: resource).phase, .translated)
        XCTAssertEqual(service.calls.count, 3)
        XCTAssertTrue(service.calls.allSatisfy {
            $0.resourceID == "event-1" && $0.kind == .maintenanceEvent &&
                $0.field == .body && $0.target == .zhHans && $0.accessToken == "jwt"
        })
    }

    func testResetScopeIgnoresOldResponseAndDoesNotFillNewResource() async throws {
        let service = ControlledTranslationService()
        service.blockedResourceIDs = ["old-message", "new-message"]
        service.results["old-message"] = .success("Stale translation")
        service.results["new-message"] = .success("New translation")
        let control = service.control
        let coordinator = TranslationCoordinator(service: service, tokenProvider: { "jwt" })
        let old = resource(scope: "tenancy-old", id: "old-message")
        let new = resource(scope: "tenancy-new", id: "new-message")

        let oldTask = coordinator.translate(old)
        await control.waitForStart("old-message")
        coordinator.resetScope("tenancy-old")
        XCTAssertEqual(coordinator.state(for: old).phase, .idle)

        let newTask = coordinator.translate(new)
        await control.waitForStart("new-message")
        await control.resume("new-message")
        await newTask?.value
        XCTAssertEqual(coordinator.state(for: new).translatedText, "New translation")

        await control.resume("old-message")
        await oldTask?.value
        XCTAssertEqual(coordinator.state(for: old).phase, .idle)
        XCTAssertNil(coordinator.state(for: old).translatedText)
        XCTAssertEqual(coordinator.state(for: new).translatedText, "New translation")
        XCTAssertEqual(service.calls.map(\.resourceID), ["old-message", "new-message"])
    }

    func testResetAllInvalidatesInFlightTargetChange() async throws {
        let service = ControlledTranslationService()
        service.blockedResourceIDs = ["message-1"]
        service.results["message-1"] = .success("Old target")
        let control = service.control
        let coordinator = TranslationCoordinator(service: service, tokenProvider: { "jwt" })
        let resource = resource(scope: "tenancy-a", id: "message-1")

        let task = coordinator.translate(resource)
        await control.waitForStart("message-1")
        coordinator.resetAll()
        await control.resume("message-1")
        await task?.value
        XCTAssertEqual(coordinator.state(for: resource).phase, .idle)
        XCTAssertNil(coordinator.state(for: resource).translatedText)
    }

    func testEligibilityExcludesSystemEmptyAndSubmittedDescription() {
        let system = ChatMessage(
            id: "system", seq: 1, tenancyId: "t", senderId: "system", senderName: nil,
            body: "System", kind: "system", eventCode: nil, createdAt: "", attachment: nil
        )
        let empty = ChatMessage(
            id: "empty", seq: 2, tenancyId: "t", senderId: "other", senderName: nil,
            body: "  \n", kind: "user", eventCode: nil, createdAt: "", attachment: nil
        )
        let user = ChatMessage(
            id: "user", seq: 3, tenancyId: "t", senderId: "other", senderName: nil,
            body: "Hello", kind: "user", eventCode: nil, createdAt: "", attachment: nil
        )
        XCTAssertFalse(TranslationEligibility.canTranslate(message: system))
        XCTAssertFalse(TranslationEligibility.canTranslate(message: empty))
        XCTAssertTrue(TranslationEligibility.canTranslate(message: user))

        let submitted = MaintenanceEvent(id: "event-submit", eventType: "submitted", body: "Leak", createdAt: "")
        let comment = MaintenanceEvent(id: "event-comment", eventType: "comment", body: "Leak", createdAt: "")
        let emptyEvent = MaintenanceEvent(id: "event-empty", eventType: "note", body: "", createdAt: "")
        XCTAssertFalse(TranslationEligibility.canTranslate(event: submitted, requestDescription: "Leak"))
        XCTAssertTrue(TranslationEligibility.canTranslate(event: submitted, requestDescription: ""))
        XCTAssertTrue(TranslationEligibility.canTranslate(event: comment, requestDescription: "Leak"))
        XCTAssertFalse(TranslationEligibility.canTranslate(event: emptyEvent, requestDescription: "Leak"))
    }

    private func resource(
        scope: String,
        kind: TranslationKind = .message,
        id: String,
        target: TranslationTarget = .en
    ) -> TranslationResource {
        TranslationResource(scopeID: scope, kind: kind, resourceID: id, target: target)
    }
}

private struct TranslationCall: Equatable {
    let kind: TranslationKind
    let resourceID: String
    let field: TranslationField
    let target: TranslationTarget
    let accessToken: String
}

@MainActor
private final class ControlledTranslationService: TranslationDataServicing {
    enum Result {
        case success(String)
        case failure(TranslationServiceError)
    }

    let control = TranslationCallControl()
    var results: [String: Result] = [:]
    var blockedResourceIDs: Set<String> = []
    private(set) var calls: [TranslationCall] = []

    func translate(
        kind: TranslationKind,
        resourceID: String,
        field: TranslationField,
        target: TranslationTarget,
        accessToken: String
    ) async throws -> String {
        calls.append(TranslationCall(
            kind: kind, resourceID: resourceID, field: field,
            target: target, accessToken: accessToken
        ))
        await control.markStarted(resourceID)
        if blockedResourceIDs.contains(resourceID) {
            await control.waitForResume(resourceID)
        }
        switch results[resourceID] ?? .failure(.unavailable) {
        case let .success(text): return text
        case let .failure(error): throw error
        }
    }
}

private actor TranslationCallControl {
    private var started: Set<String> = []
    private var startWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var gates: [String: CheckedContinuation<Void, Never>] = [:]

    func markStarted(_ id: String) {
        started.insert(id)
        startWaiters.removeValue(forKey: id)?.forEach { $0.resume() }
    }

    func waitForStart(_ id: String) async {
        if started.contains(id) { return }
        await withCheckedContinuation { continuation in
            startWaiters[id, default: []].append(continuation)
        }
    }

    func waitForResume(_ id: String) async {
        await withCheckedContinuation { continuation in
            gates[id] = continuation
        }
    }

    func resume(_ id: String) {
        gates.removeValue(forKey: id)?.resume()
    }
}

private final class TranslationHTTPStub: URLProtocol {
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
