import XCTest
@testable import Aircnc

final class NotificationTests: XCTestCase {
    override func setUp() {
        super.setUp()
        NotificationHTTPStub.reset()
    }

    override func tearDown() {
        NotificationHTTPStub.reset()
        super.tearDown()
    }

    func testInboxDecodesContractAndSendsPaginationParameters() async throws {
        let date = Date(timeIntervalSince1970: 1_796_000_000)
        let id = "11111111-1111-4111-8111-111111111111"
        let resource = "22222222-2222-4222-8222-222222222222"
        let property = "55555555-5555-4555-8555-555555555555"
        let tenancy = "33333333-3333-4333-8333-333333333333"
        let unit = "44444444-4444-4444-8444-444444444444"
        NotificationHTTPStub.handler = { request in
            XCTAssertEqual(request.url?.path, "/rest/v1/rpc/get_notification_inbox")
            return (200, Data("""
            [{
              "id":"\(id)","category":"maintenance","kind":"comment",
              "title_key":"notification.title.maintenance",
              "body_key":"notification.body.maintenance.comment",
              "body_params":{"reference":"MR-000123","unsafe":"<script>ignored</script>"},
              "resource_type":"maintenance_request","resource_id":"\(resource)",
              "property_id":"\(property)",
              "tenancy_id":"\(tenancy)","unit_id":"\(unit)","read_at":null,
              "created_at":"2026-12-07T10:00:00.123Z","can_open":true
            }]
            """.utf8))
        }
        let client = try makeClient()
        let rows = try await client.inbox(limit: 30, before: date, beforeID: id, accessToken: "jwt")
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.id, id)
        XCTAssertEqual(row.categoryValue, .maintenance)
        XCTAssertEqual(row.resourceID, resource)
        XCTAssertEqual(row.propertyID, property)
        XCTAssertEqual(row.tenancyID, tenancy)
        XCTAssertEqual(row.unitID, unit)
        XCTAssertNil(row.readAt)
        XCTAssertTrue(row.canOpen)
        XCTAssertEqual(row.safeMaintenanceReference, "MR-000123")
        XCTAssertNotNil(row.createdAt)

        let request = try XCTUnwrap(NotificationHTTPStub.requests.first)
        let body = try requestJSON(request)
        XCTAssertEqual(body["p_limit"] as? Int, 30)
        XCTAssertEqual(body["p_before"] as? String, NotificationDate.string(date))
        XCTAssertEqual(body["p_before_id"] as? String, id)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer jwt")
    }

    func testPropertyLevelNotificationDecodesWithoutUnitOrTenancy() throws {
        let property = "55555555-5555-4555-8555-555555555555"
        let resource = "22222222-2222-4222-8222-222222222222"
        let data = Data("""
        {
          "id":"11111111-1111-4111-8111-111111111111",
          "category":"maintenance","kind":"created","title_key":"",
          "body_key":"","body_params":{},
          "resource_type":"maintenance_request","resource_id":"\(resource)",
          "property_id":"\(property)","tenancy_id":null,"unit_id":null,
          "read_at":null,"created_at":"2026-12-07T10:00:00Z","can_open":true
        }
        """.utf8)
        let row = try JSONDecoder().decode(AppNotification.self, from: data)
        XCTAssertEqual(row.propertyID, property)
        XCTAssertNil(row.unitID)
        XCTAssertNil(row.tenancyID)
        XCTAssertTrue(row.canOpen)

        let encoded = try JSONEncoder().encode(row)
        let roundTrip = try JSONDecoder().decode(AppNotification.self, from: encoded)
        XCTAssertEqual(roundTrip, row)
    }

    func testCountAcceptsBigintStringAndPreferencesRoundTrip() async throws {
        let category = "message"
        NotificationHTTPStub.handler = { request in
            switch request.url?.lastPathComponent {
            case "get_notification_unread_count":
                return (200, Data("[{\"unread_count\":\"42\"}]".utf8))
            case "get_notification_preferences":
                return (200, Data("""
                [{"category":"message","channel":"push","enabled":false},
                 {"category":"system","channel":"email","enabled":true}]
                """.utf8))
            case "set_notification_preference":
                return (200, Data("""
                [{"category":"message","channel":"email","enabled":false}]
                """.utf8))
            default:
                return (500, Data())
            }
        }
        let client = try makeClient()
        let count = try await client.unreadCount(accessToken: "jwt")
        XCTAssertEqual(count, 42)

        let preferences = try await client.preferences(accessToken: "jwt")
        XCTAssertEqual(preferences.first?.category, .message)
        XCTAssertEqual(preferences.first?.enabled, false)

        let updated = try await client.setPreference(
            category: .message, channel: .email, enabled: false, accessToken: "jwt"
        )
        XCTAssertEqual(updated.channel, .email)
        XCTAssertFalse(updated.enabled)
        let request = try XCTUnwrap(NotificationHTTPStub.requests.last)
        let body = try requestJSON(request)
        XCTAssertEqual(body["p_category"] as? String, category)
        XCTAssertEqual(body["p_channel"] as? String, "email")
        XCTAssertEqual(body["p_enabled"] as? Bool, false)
    }

    func testOpenZeroRowsAndVoidRPCs() async throws {
        let id = "11111111-1111-4111-8111-111111111111"
        NotificationHTTPStub.handler = { request in
            switch request.url?.lastPathComponent {
            case "open_notification", "mark_notification_read", "mark_all_notifications_read":
                return (200, Data("[]".utf8))
            default:
                return (500, Data())
            }
        }
        let client = try makeClient()
        let opened = try await client.open(notificationID: id, accessToken: "jwt")
        XCTAssertNil(opened)
        try await client.markRead(notificationID: id, accessToken: "jwt")
        try await client.markAllRead(accessToken: "jwt")
        let markBody = try requestJSON(NotificationHTTPStub.requests.dropFirst().first)
        XCTAssertEqual(markBody["p_notification_id"] as? String, id)
    }

    func test401And429MapWithoutPublishingServerDetail() async throws {
        let client = try makeClient()
        NotificationHTTPStub.handler = { _ in
            (401, Data("{\"message\":\"jwt expired secret detail\"}".utf8))
        }
        do {
            _ = try await client.unreadCount(accessToken: "bad")
            XCTFail("Expected 401")
        } catch let error as NotificationServiceError {
            XCTAssertEqual(error, .unauthorized)
        }
        NotificationHTTPStub.handler = { _ in
            (429, Data("{\"message\":\"too many requests\"}".utf8))
        }
        do {
            _ = try await client.unreadCount(accessToken: "jwt")
            XCTFail("Expected 429")
        } catch let error as NotificationServiceError {
            XCTAssertEqual(error, .rateLimited)
        }
    }

    func testDeviceTokenRequestBodyNeverAppearsInErrorDescription() async throws {
        let token = String(repeating: "a", count: 64)
        NotificationHTTPStub.handler = { request in
            let body = try? self.requestJSON(request)
            XCTAssertEqual(body?["p_token"] as? String, token)
            XCTAssertEqual(body?["p_platform"] as? String, "ios")
            XCTAssertEqual(body?["p_bundle_id"] as? String, "com.jnostudio.aircnc")
            return (200, Data())
        }
        let client = try makeClient()
        try await client.registerPushDevice(
            token: token, bundleID: "com.jnostudio.aircnc", accessToken: "jwt"
        )
        XCTAssertFalse(String(describing: NotificationServiceError.network).contains(token))
    }

    private func makeClient() throws -> SupabaseAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NotificationHTTPStub.self]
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

    private func requestJSON(_ request: URLRequest?) throws -> [String: Any] {
        let request = try XCTUnwrap(request)
        let data = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

@MainActor
extension NotificationTests {
    func testOpenZeroRowsShowsNoAccessWithoutAuthorizationData() async {
        let service = MemoryNotificationService()
        let model = makeModel(service: service)
        let row = notification(resourceType: "message", resourceID: "message-1", tenancyID: "tenancy-old")
        service.openResults[row.id] = nil

        let opened = await model.authorizeOpen(row)

        XCTAssertNil(opened)
        XCTAssertEqual(model.openFailure, .noAccess)
        XCTAssertEqual(service.openCalls, [row.id])
    }

    func testOpenSuccessReturnsFreshAuthorizedRowForResourceLoading() async {
        let service = MemoryNotificationService()
        let model = makeModel(service: service)
        let row = notification()
        let opened = notification(
            id: row.id, resourceType: "maintenance_request",
            resourceID: UUID().uuidString, tenancyID: UUID().uuidString
        )
        service.openResults[row.id] = opened

        let result = await model.authorizeOpen(row)

        XCTAssertEqual(result?.resourceType, "maintenance_request")
        XCTAssertEqual(result?.resourceID, opened.resourceID)
        XCTAssertEqual(service.openCalls, [row.id])
    }

    func testPreferenceFailureRestoresPreviousValue() async {
        let service = MemoryNotificationService()
        let model = makeModel(service: service)
        await model.loadPreferences()
        let key = "message.push"
        let previous = model.preferences.first { $0.id == key }?.enabled

        service.preferenceError = NotificationServiceError.network
        model.setPreference(category: .message, channel: .push, enabled: !(previous ?? true))
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertEqual(model.preferences.first { $0.id == key }?.enabled, previous)
        XCTAssertTrue(model.preferencesError)
    }

    func testResetPreventsLateOldAccountRowsFromAppearing() async {
        let service = MemoryNotificationService()
        service.inboxDelayNanoseconds = 150_000_000
        let model = makeModel(service: service)

        let task = Task { await model.refresh() }
        try? await Task.sleep(for: .milliseconds(30))
        model.reset()
        await task.value

        XCTAssertTrue(model.notifications.isEmpty)
        XCTAssertEqual(model.unreadCount, 0)
        XCTAssertEqual(model.listState, .idle)
    }

    func testMarkAllReadRollsBackOnFailure() async {
        let service = MemoryNotificationService()
        let model = makeModel(service: service)
        await model.refresh()
        let before = model.unreadCount
        service.markAllError = NotificationServiceError.server

        await model.markAllRead()

        XCTAssertEqual(model.unreadCount, before)
        XCTAssertTrue(model.notifications.contains(where: \.isUnread))
    }

    func testLanguageChangeResetsRowsAndRefreshes() async {
        let service = MemoryNotificationService()
        let model = makeModel(service: service)
        await model.refresh()
        XCTAssertFalse(model.notifications.isEmpty)

        model.languageDidChange()
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertEqual(model.listState, .loaded)
        XCTAssertFalse(model.notifications.isEmpty)
    }

    private func makeModel(service: MemoryNotificationService) -> NotificationCenterModel {
        NotificationCenterModel(userID: "user-a", service: service, tokenProvider: { "jwt" })
    }
}

@MainActor
extension NotificationTests {
    func testActivateNewUserReplacesCenterAndInvalidatesOldTokenProvider() async throws {
        let store = MemorySessionStore()
        let auth = MemoryAuthService()
        let accountA = MemoryAccountService()
        let session = AppSessionModel(
            isConfigured: true, auth: auth, accounts: accountA,
            notificationsData: MemoryNotificationService(), sessionStore: store
        )
        let app = AppModel(
            userDefaults: UserDefaults(suiteName: "notification-isolation-\(UUID().uuidString)")!,
            launchArguments: [], session: session
        )
        await session.activate(MemoryAuthService.session(userId: "user-a"))
        let old = try XCTUnwrap(app.notificationCenter)
        XCTAssertEqual(old.userID, "user-a")

        await session.activate(MemoryAuthService.session(userId: "user-b"))
        let new = try XCTUnwrap(app.notificationCenter)
        XCTAssertNotIdentical(old, new)
        XCTAssertEqual(new.userID, "user-b")
        XCTAssertTrue(old.notifications.isEmpty)
    }
}

private func notification(
    id: String = UUID().uuidString,
    resourceType: String = "message",
    resourceID: String? = UUID().uuidString,
    tenancyID: String? = UUID().uuidString
) -> AppNotification {
    AppNotification(
        id: id, category: "message", kind: "message.new",
        titleKey: "notification.title.message", bodyKey: "notification.body.message",
        resourceType: resourceType, resourceID: resourceID, tenancyID: tenancyID,
        unitID: nil, readAt: nil, createdAt: Date(), canOpen: true
    )
}

@MainActor
private final class MemoryNotificationService: NotificationDataServicing {
    var rows: [AppNotification] = [notification()]
    var count = 3
    var openResults: [String: AppNotification?] = [:]
    var openCalls: [String] = []
    var preferenceError: Error?
    var markAllError: Error?
    var inboxDelayNanoseconds: UInt64 = 0
    var storedPreferences = NotificationCategory.allCases.flatMap { category in
        NotificationChannel.allCases.map { NotificationPreference(category: category, channel: $0, enabled: true) }
    }

    func inbox(limit: Int, before: Date?, beforeID: String?, accessToken: String) async throws -> [AppNotification] {
        if inboxDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: inboxDelayNanoseconds)
        }
        return rows
    }

    func unreadCount(accessToken: String) async throws -> Int { count }
    func markRead(notificationID: String, accessToken: String) async throws {}
    func markAllRead(accessToken: String) async throws { if let markAllError { throw markAllError } }

    func open(notificationID: String, accessToken: String) async throws -> AppNotification? {
        openCalls.append(notificationID)
        if let result = openResults[notificationID] { return result }
        return rows.first { $0.id == notificationID }
    }

    func preferences(accessToken: String) async throws -> [NotificationPreference] { storedPreferences }

    func setPreference(
        category: NotificationCategory, channel: NotificationChannel, enabled: Bool, accessToken: String
    ) async throws -> NotificationPreference {
        if let preferenceError { throw preferenceError }
        let preference = NotificationPreference(category: category, channel: channel, enabled: enabled)
        if let index = storedPreferences.firstIndex(where: { $0.id == preference.id }) {
            storedPreferences[index] = preference
        }
        return preference
    }

    func registerPushDevice(token: String, bundleID: String?, accessToken: String) async throws {}
    func unregisterPushDevice(token: String, accessToken: String) async throws {}
}

private final class NotificationHTTPStub: URLProtocol {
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
                let length = stream.read(buffer, maxLength: 8192)
                if length <= 0 { break }
                data.append(buffer, count: length)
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
