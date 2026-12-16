import XCTest
@testable import Aircnc

final class AuthInputAndConfigurationTests: XCTestCase {
    func testEmailNormalizationAndValidation() {
        XCTAssertEqual(AuthInputValidator.normalizedEmail(" Owner@Example.COM "), "owner@example.com")
        XCTAssertTrue(AuthInputValidator.isValidEmail("owner@example.com"))
        XCTAssertTrue(AuthInputValidator.isValidEmail("a+b@sub.example.co"))
        XCTAssertFalse(AuthInputValidator.isValidEmail("not-an-email"))
        XCTAssertFalse(AuthInputValidator.isValidEmail("a@b"))
        XCTAssertFalse(AuthInputValidator.isValidEmail("a..b@example.com"))
    }

    func testCodeValidationAndDigitsOnly() {
        XCTAssertEqual(AuthInputValidator.normalizedCode("12a34 56"), "123456")
        XCTAssertTrue(AuthInputValidator.isValidCode("000000"))
        XCTAssertFalse(AuthInputValidator.isValidCode("12345"))
        XCTAssertFalse(AuthInputValidator.isValidCode("12345a"))
    }

    func testPublicConfigurationReadsOnlyPublicValuesAndRejectsPlaceholders() throws {
        let values = [
            "AIRCNC_SUPABASE_URL": "https://example.supabase.co",
            "AIRCNC_SUPABASE_ANON_KEY": "public-anon"
        ]
        let config = try PublicSupabaseConfig.read(environment: values, infoDictionary: nil)
        XCTAssertEqual(config.url.absoluteString, "https://example.supabase.co")
        XCTAssertEqual(config.anonKey, "public-anon")

        XCTAssertThrowsError(try PublicSupabaseConfig.read(environment: [:], infoDictionary: nil, loadBundleResource: false)) { error in
            XCTAssertEqual((error as? AircncError)?.kind, .configuration)
        }
        XCTAssertThrowsError(try PublicSupabaseConfig.read(
            environment: ["AIRCNC_SUPABASE_URL": "not-a-url", "AIRCNC_SUPABASE_ANON_KEY": "key"],
            infoDictionary: nil,
            loadBundleResource: false
        ))
        XCTAssertThrowsError(try PublicSupabaseConfig.read(
            environment: [
                "AIRCNC_SUPABASE_URL": "https://example.supabase.co",
                "AIRCNC_SUPABASE_ANON_KEY": "replace-with-local-anon-key"
            ],
            infoDictionary: nil,
            loadBundleResource: false
        ))
    }

    func testErrorClassificationSeparatesAuthRLSRateLimitAndNetwork() {
        XCTAssertEqual(AuthErrorClassifier.classify(status: 429, code: nil, message: nil), .rateLimited)
        XCTAssertEqual(AuthErrorClassifier.classify(status: 401, code: nil, message: nil), .invalidCredentials)
        XCTAssertEqual(AuthErrorClassifier.classify(status: 400, code: "otp_expired", message: nil), .invalidCredentials)
        XCTAssertEqual(AuthErrorClassifier.classify(status: 403, code: nil, message: nil), .forbidden)
        XCTAssertEqual(AuthErrorClassifier.classify(status: 200, code: "42501", message: "permission denied"), .forbidden)
        XCTAssertEqual(AuthErrorClassifier.classify(status: 400, code: "42703", message: "column properties.address_line1 does not exist"), .configuration)
        XCTAssertEqual(AuthErrorClassifier.classify(status: 404, code: "PGRST205", message: "Could not find the table public.notifications in the schema cache"), .configuration)
        XCTAssertEqual(AuthErrorClassifier.classify(status: 400, code: "no_such_bucket", message: "Bucket not found"), .configuration)
        XCTAssertEqual(AuthErrorClassifier.classify(status: 400, code: nil, message: "User does not exist"), .invalidCredentials)
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        XCTAssertEqual(AuthErrorClassifier.classify(status: nil, code: nil, message: nil, transport: offline), .network)
        XCTAssertEqual(AircncErrorClassifier.transport(CancellationError()).kind, .cancelled)
        XCTAssertEqual(AircncErrorClassifier.transport(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)).kind, .cancelled)
        XCTAssertEqual(AircncErrorClassifier.transport(AircncError(.cancelled)).kind, .cancelled)
        XCTAssertEqual(AuthErrorClassifier.classify(status: 500, code: nil, message: "database exploded"), .server)
    }

    func testSessionExpiryUsesEpochAndKeychainCodableRoundTrip() throws {
        let session = AuthSession(
            accessToken: "access",
            refreshToken: "refresh",
            expiresAt: Date(timeIntervalSince1970: 1_800_000_000),
            user: AuthUser(id: "user-1", email: "one@example.com")
        )
        XCTAssertTrue(session.isExpired(now: Date(timeIntervalSince1970: 1_799_999_950)))
        XCTAssertFalse(session.isExpired(now: Date(timeIntervalSince1970: 1_700_000_000)))
        let data = try JSONEncoder().encode(session)
        let decoded = try JSONDecoder().decode(AuthSession.self, from: data)
        XCTAssertEqual(session, decoded)
    }

    func testEndpointAppendsAuthPathToBaseURL() throws {
        let base = URL(string: "https://example.supabase.co/rest/v1")!
        let url = try SupabaseEndpoint.url(
            base: base,
            path: "profiles",
            query: [URLQueryItem(name: "select", value: "id,name")]
        )
        XCTAssertEqual(url.path, "/rest/v1/profiles")
        XCTAssertTrue(url.absoluteString.contains("select=id,name"))
    }
}

final class SupabaseAuthRequestTests: XCTestCase {
    func testOTPRedirectIsSentInQueryAndBody() async throws {
        final class CaptureSession: URLProtocol {
            static var request: URLRequest?
            static var requestBody: Data?
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                Self.request = request
                if let body = request.httpBody {
                    Self.requestBody = body
                } else if let stream = request.httpBodyStream {
                    stream.open()
                    defer { stream.close() }
                    var body = Data()
                    let bufferSize = 4096
                    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
                    defer { buffer.deallocate() }
                    while stream.hasBytesAvailable {
                        let count = stream.read(buffer, maxLength: bufferSize)
                        if count <= 0 { break }
                        body.append(buffer, count: count)
                    }
                    Self.requestBody = body
                }
                let data = Data("{}".utf8)
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CaptureSession.self]
        let session = URLSession(configuration: configuration)
        let config = try PublicSupabaseConfig.read(
            environment: [
                "AIRCNC_SUPABASE_URL": "https://example.supabase.co",
                "AIRCNC_SUPABASE_ANON_KEY": "public-anon"
            ],
            infoDictionary: nil,
            loadBundleResource: false
        )
        let client = SupabaseAPIClient(config: config, session: session)
        let redirect = URL(string: "aircnc://auth/callback")!
        try await client.requestEmailCode(
            email: "owner@example.com",
            options: EmailOTPOptions(redirectTo: redirect, codeChallenge: "challenge")
        )
        let request = try XCTUnwrap(CaptureSession.request)
        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.path, "/auth/v1/otp")
        XCTAssertEqual(components.queryItems?.first(where: { $0.name == "redirect_to" })?.value, redirect.absoluteString)
        let body = try XCTUnwrap(CaptureSession.requestBody)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(object["email_redirect_to"] as? String, redirect.absoluteString)
        XCTAssertEqual(object["code_challenge"] as? String, "challenge")
        XCTAssertEqual(object["code_challenge_method"] as? String, "s256")
    }

    func testEmailOTPWithoutPKCEOmitsChallengeMethod() async throws {
        final class Capture: URLProtocol {
            static var requestBody: Data?
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                if let body = request.httpBodyStream {
                    body.open()
                    var data = Data()
                    let bufferSize = 4096
                    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
                    defer { buffer.deallocate() }
                    while body.hasBytesAvailable {
                        let count = body.read(buffer, maxLength: bufferSize)
                        if count <= 0 { break }
                        data.append(buffer, count: count)
                    }
                    Self.requestBody = data
                } else {
                    Self.requestBody = request.httpBody
                }
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data("{}".utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Capture.self]
        let session = URLSession(configuration: configuration)
        let config = try PublicSupabaseConfig.read(environment: [
            "AIRCNC_SUPABASE_URL": "https://example.supabase.co",
            "AIRCNC_SUPABASE_ANON_KEY": "public-anon"
        ], infoDictionary: nil, loadBundleResource: false)
        let client = SupabaseAPIClient(config: config, session: session)
        try await client.requestEmailCode(
            email: "tenant@example.com",
            options: EmailOTPOptions(redirectTo: URL(string: "https://aircnc.cc/invite?token=test-token"), codeChallenge: nil)
        )
        let body = try XCTUnwrap(Capture.requestBody)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertNil(object["code_challenge"])
        XCTAssertNil(object["code_challenge_method"])
    }

    func testMembershipsRequestsAndDecodesRealUnitSummaries() async throws {
        final class SummaryCapture: URLProtocol {
            static var select: String?
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
                Self.select = components?.queryItems?.first(where: { $0.name == "select" })?.value
                let json = """
                [{"membership_id":"p-la-jolla","property_id":"p-la-jolla","property_name":"La Jolla 海景房","unit_id":null,"unit_name":null,"tenancy_id":null,"role":"landlord","status":"active","joined_at":null,"unit_summaries":[{"id":"u-villa","name":"Villa","usage_mode":"unknown","active_tenancy_id":null,"status":"available"},{"id":"u-cottage","name":"Cottage","usage_mode":"rented","active_tenancy_id":null,"status":"occupied"}]}]
                """
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(json.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SummaryCapture.self]
        let session = URLSession(configuration: configuration)
        let config = try PublicSupabaseConfig.read(environment: [
            "AIRCNC_SUPABASE_URL": "https://example.supabase.co",
            "AIRCNC_SUPABASE_ANON_KEY": "public-anon"
        ], infoDictionary: nil, loadBundleResource: false)
        let client = SupabaseAPIClient(config: config, session: session)
        let rows = try await client.loadMemberships(accessToken: "token")
        XCTAssertTrue(SummaryCapture.select?.contains("unit_summaries") == true,
                      "iOS must explicitly select unit_summaries; got \(SummaryCapture.select ?? "nil")")
        let row = try XCTUnwrap(rows.first)
        XCTAssertTrue(row.unitId.isEmpty)
        XCTAssertEqual(row.unitSummaries.map(\.name), ["Villa", "Cottage"])
        XCTAssertEqual(row.unitSummaries.last?.status, "occupied")

        let property = PropertyRecord(
            id: "p-la-jolla", ownerId: "owner", name: "La Jolla 海景房", addressLine1: nil,
            addressLine2: nil, city: nil, state: nil, postalCode: nil, country: "US",
            propertyType: "multi_family", layoutMode: .multiUnit, archivedAt: nil
        )
        let group = try XCTUnwrap(PropertyPortfolio.groups(from: rows, ownedProperties: [property]).first)
        XCTAssertEqual(group.units.count, 2)
        XCTAssertFalse(group.needsFirstUnit)
    }
}

final class EmailLinkCallbackTests: XCTestCase {
    func testParsesAuthorizationCodeFromCustomScheme() {
        let url = URL(string: "aircnc://auth/callback?code=abc%2F123&state=xyz")!
        XCTAssertEqual(EmailLinkCallbackParser.parse(url), .authorizationCode("abc/123"))
    }

    func testParsesImplicitSessionFragmentWithoutTrustingUserFields() {
        let url = URL(string: "aircnc://auth/callback#access_token=access&refresh_token=refresh&token_type=bearer&expires_at=1800000000")!
        guard case let .implicitSession(tokens) = EmailLinkCallbackParser.parse(url) else {
            return XCTFail("Expected implicit session")
        }
        XCTAssertEqual(tokens.accessToken, "access")
        XCTAssertEqual(tokens.refreshToken, "refresh")
        XCTAssertEqual(tokens.expiresAt?.timeIntervalSince1970, 1_800_000_000)
    }

    func testRejectsForeignSchemeAndMalformedCallback() {
        XCTAssertEqual(EmailLinkCallbackParser.parse(URL(string: "https://evil.example/auth/callback?code=x")!), .ignored)
        XCTAssertEqual(EmailLinkCallbackParser.parse(URL(string: "aircnc://other/callback?code=x")!), .ignored)
        XCTAssertEqual(EmailLinkCallbackParser.parse(URL(string: "aircnc://auth/callback")!), .invalid)
        XCTAssertEqual(EmailLinkCallbackParser.parse(URL(string: "https://aircnc.cc/")!), .ignored)
    }

    func testAcceptsHostedSiteRootOnlyWhenAuthenticationPayloadExists() {
        let root = URL(string: "https://aircnc.cc/#access_token=access&refresh_token=refresh")!
        guard case let .implicitSession(tokens) = EmailLinkCallbackParser.parse(root) else {
            return XCTFail("Expected site-root implicit session")
        }
        XCTAssertEqual(tokens.accessToken, "access")
        let code = URL(string: "https://www.aircnc.cc/auth/callback?code=abc")!
        XCTAssertEqual(EmailLinkCallbackParser.parse(code), .authorizationCode("abc"))
        let inviteCode = URL(string: "https://aircnc.cc/invite?invite_callback=1&invite_token=invite-token&code=abc")!
        XCTAssertEqual(EmailLinkCallbackParser.parse(inviteCode), .authorizationCode("abc"))
        let inviteSession = URL(string: "https://aircnc.cc/invite?invite_callback=1&invite_token=invite-token#access_token=access&refresh_token=refresh")!
        guard case let .implicitSession(tokens) = EmailLinkCallbackParser.parse(inviteSession) else {
            return XCTFail("Expected invitation-route implicit session")
        }
        XCTAssertEqual(tokens.accessToken, "access")
    }

    func testParsesProviderErrorWithoutLeakingDetail() {
        let url = URL(string: "aircnc://auth/callback?error=access_denied&error_description=Email%20link%20expired")!
        guard case let .failure(kind) = EmailLinkCallbackParser.parse(url) else {
            return XCTFail("Expected failure")
        }
        XCTAssertEqual(kind, .invalidCredentials)
    }

    @MainActor
    func testPKCEChallengeIsUniqueAndVerifierCanBeStored() throws {
        let one = try PKCEGenerator.makeChallenge()
        let two = try PKCEGenerator.makeChallenge()
        XCTAssertNotEqual(one.verifier, two.verifier)
        XCTAssertNotEqual(one.challenge, one.verifier)
        XCTAssertFalse(one.challenge.contains("="))

        let store = MemoryPKCEStore()
        let coordinator = EmailLinkCoordinator(auth: MemoryAuthService(), verifierStore: store)
        let options = try coordinator.makeRequestOptions()
        XCTAssertEqual(options.redirectTo?.absoluteString, "aircnc://auth/callback")
        XCTAssertFalse(options.codeChallenge?.isEmpty ?? true)
        XCTAssertNotEqual(options.codeChallenge, options.redirectTo?.absoluteString)
        XCTAssertNotNil(store.verifier)
    }

    @MainActor
    func testAuthorizationCodeCallbackRequiresMatchingVerifierAndExchangesCode() async throws {
        let auth = MemoryAuthService()
        let store = MemoryPKCEStore()
        let coordinator = EmailLinkCoordinator(auth: auth, verifierStore: store)
        _ = try coordinator.makeRequestOptions()
        let session = try await coordinator.handle(URL(string: "aircnc://auth/callback?code=one-time")!)
        XCTAssertEqual(session?.accessToken, "access-new")
        XCTAssertEqual(auth.exchangedCode, "one-time")
        XCTAssertNil(store.verifier)

        let emptyStore = MemoryPKCEStore()
        let missing = EmailLinkCoordinator(auth: auth, verifierStore: emptyStore)
        do {
            _ = try await missing.handle(URL(string: "aircnc://auth/callback?code=unexpected")!)
            XCTFail("Expected missing verifier")
        } catch let error as AircncError {
            XCTAssertEqual(error.kind, .missingSession)
        }
    }

    @MainActor
    func testImplicitCallbackResolvesUserFromAuthServer() async throws {
        let auth = MemoryAuthService()
        let coordinator = EmailLinkCoordinator(auth: auth, verifierStore: MemoryPKCEStore())
        let url = URL(string: "aircnc://auth/callback#access_token=raw-access&refresh_token=raw-refresh")!
        let session = try await coordinator.handle(url)
        XCTAssertEqual(session?.user.id, "user-from-server")
        XCTAssertEqual(auth.fetchedAccessToken, "raw-access")
    }
}

final class SessionContextTests: XCTestCase {
    let landlordA = makeMembership(id: "shared", property: "p1", unit: "u1", role: "landlord")
    let landlordB = makeMembership(id: "shared", property: "p1", unit: "u2", role: "landlord")
    let tenantA = makeMembership(id: "tm1", property: "p2", unit: "u3", tenancy: "t1", role: "tenant")
    let tenantB = makeMembership(id: "tm2", property: "p2", unit: "u3", tenancy: "t2", role: "co_tenant")

    func testDuplicatePropertyMembershipIDsStillProduceDistinctUnitContexts() {
        var context = SessionContext()
        context.replaceMemberships([landlordA, landlordB])
        XCTAssertEqual(context.memberships.count, 2)
        XCTAssertNotEqual(landlordA.contextKey, landlordB.contextKey)
        context.select(landlordB)
        XCTAssertEqual(context.selectedMembership?.unitId, "u2")
        XCTAssertEqual(context.resourceScope(for: context.selectedKey), "landlord:p1:u2:-")
    }

    func testActiveTenancyRequiresActiveMembershipAndTenancyID() {
        XCTAssertTrue(tenantA.hasActiveTenancy)
        XCTAssertFalse(landlordA.hasActiveTenancy)
        let ended = Membership(
            membershipId: tenantA.membershipId, propertyId: tenantA.propertyId,
            propertyName: tenantA.propertyName, unitId: tenantA.unitId,
            unitName: tenantA.unitName, tenancyId: "t1", role: "tenant",
            status: "ended", joinedAt: nil
        )
        let missingTenancy = Membership(
            membershipId: tenantA.membershipId, propertyId: tenantA.propertyId,
            propertyName: tenantA.propertyName, unitId: tenantA.unitId,
            unitName: tenantA.unitName, tenancyId: nil, role: "tenant",
            status: "active", joinedAt: nil
        )
        XCTAssertFalse(ended.hasActiveTenancy)
        XCTAssertFalse(missingTenancy.hasActiveTenancy)
    }

    func testSameUnitDifferentTenancyAndRoleCannotShareSelection() {
        var context = SessionContext()
        context.replaceMemberships([landlordA, tenantA, tenantB])
        context.select(tenantA)
        XCTAssertEqual(context.selectedMembership?.tenancyId, "t1")
        context.select(tenantB)
        XCTAssertEqual(context.selectedMembership?.tenancyId, "t2")
        XCTAssertNotEqual(tenantA.resourceScope, tenantB.resourceScope)
        XCTAssertNotEqual(landlordA.resourceScope, tenantA.resourceScope)
    }

    func testRefreshKeepsValidSelectionAndDropsRevokedContext() {
        var context = SessionContext()
        context.replaceMemberships([landlordA, landlordB, tenantA])
        context.select(tenantA)
        context.replaceMemberships([landlordA, landlordB])
        XCTAssertEqual(context.selectedMembership?.unitId, "u1")
        context.select(landlordB)
        context.replaceMemberships([landlordA, landlordB], preferredKey: landlordB.contextKey)
        XCTAssertEqual(context.selectedMembership?.unitId, "u2")
    }

    func testUnknownMembershipCannotBeSelectedAndMissingScopeDoesNotFallBack() {
        var context = SessionContext()
        context.replaceMemberships([landlordA])
        context.select(tenantA)
        XCTAssertEqual(context.selectedMembership?.unitId, "u1")
        XCTAssertNil(context.resourceScope(for: tenantA.contextKey))
    }

    func testContextPersistenceIsScopedByUserId() throws {
        let defaults = UserDefaults(suiteName: "SessionContextTests")!
        defaults.removePersistentDomain(forName: "SessionContextTests")
        let store = LocalPreferenceStore(userDefaults: defaults)
        store.save(tenantA.contextKey, userId: "user-a")
        XCTAssertEqual(store.load(userId: "user-a"), tenantA.contextKey)
        XCTAssertNil(store.load(userId: "user-b"))
        store.clear(userId: "user-a")
    }
}

private extension LocalPreferenceStore {
    func clear(userId: String) {
        userDefaults.removeObject(forKey: Self.contextKeyPrefix + userId)
    }
}

func makeMembership(
    id: String,
    property: String,
    unit: String,
    tenancy: String? = nil,
    role: String
) -> Membership {
    Membership(
        membershipId: id,
        propertyId: property,
        propertyName: "Property \(property)",
        unitId: unit,
        unitName: "Unit \(unit)",
        tenancyId: tenancy,
        role: role,
        status: "active",
        joinedAt: nil
    )
}

final class MemoryPKCEStore: PKCEVerifierStoring {
    var verifier: String?
    func save(_ verifier: String) throws { self.verifier = verifier }
    func load() throws -> String? { verifier }
    func clear() throws { verifier = nil }
}

@MainActor
final class MemoryAuthService: AuthServicing {
    var exchangedCode: String?
    var fetchedAccessToken: String?
    var refreshCalls = 0
    var signOutCalls = 0
    var refreshError: Error?
    var refreshHandler: ((AuthSession) async throws -> AuthSession)?

    func requestEmailCode(email: String, options: EmailOTPOptions) async throws {}
    func verifyEmailCode(email: String, code: String) async throws -> AuthSession { Self.session(userId: "user-1") }
    func exchangeAuthorizationCode(_ code: String, verifier: String) async throws -> AuthSession {
        exchangedCode = code
        return Self.session(userId: "user-1", access: "access-new")
    }
    func fetchUser(accessToken: String) async throws -> AuthUser {
        fetchedAccessToken = accessToken
        return AuthUser(id: "user-from-server", email: "link@example.com")
    }
    func refreshedSession(_ session: AuthSession) async throws -> AuthSession {
        refreshCalls += 1
        if let refreshHandler { return try await refreshHandler(session) }
        if let refreshError { throw refreshError }
        return Self.session(userId: session.user.id, access: "access-refreshed", expires: Date().addingTimeInterval(3600))
    }
    func signOut(_ session: AuthSession?) async throws { signOutCalls += 1 }
    func signInWithApple(idToken: String, nonce: String) async throws -> AuthSession {
        Self.session(userId: "apple-user")
    }

    static func session(userId: String, access: String = "access", expires: Date? = Date().addingTimeInterval(3600)) -> AuthSession {
        AuthSession(accessToken: access, refreshToken: "refresh", expiresAt: expires, user: AuthUser(id: userId, email: "user@example.com"))
    }
}

@MainActor
final class MemoryAccountService: AccountDataServicing {
    var rows: [Membership] = [makeMembership(id: "m1", property: "p1", unit: "u1", role: "landlord")]
    var profile = Profile(id: "user-1", displayName: "Server Name", preferredLanguage: .zhHans)
    var loadError: Error?
    var updateResult: Result<Profile, Error>?
    var loadCalls = 0
    var updateCalls = 0
    var lastAccessToken: String?

    func loadProfile(userId: String, accessToken: String) async throws -> Profile {
        loadCalls += 1
        lastAccessToken = accessToken
        if let loadError { throw loadError }
        return Profile(id: userId, displayName: profile.displayName, preferredLanguage: profile.preferredLanguage)
    }

    func updateProfile(_ profile: Profile, accessToken: String) async throws -> Profile {
        updateCalls += 1
        lastAccessToken = accessToken
        if let updateResult { return try updateResult.get() }
        return profile
    }

    func loadMemberships(accessToken: String) async throws -> [Membership] {
        loadCalls += 1
        lastAccessToken = accessToken
        if let loadError { throw loadError }
        return rows
    }
}

final class MemorySessionStore: SessionStoring {
    var stored: AuthSession?
    var clearCalls = 0
    init(stored: AuthSession? = nil) { self.stored = stored }
    func loadSession() throws -> AuthSession? { stored }
    func saveSession(_ session: AuthSession) throws { stored = session }
    func clearSession() throws { clearCalls += 1; stored = nil }
}

@MainActor
final class AppSessionModelTests: XCTestCase {
    func testRestoreLoadsProfileAndMembershipsAndUsesRefreshedToken() async {
        let old = MemoryAuthService.session(userId: "user-1", access: "old", expires: Date(timeIntervalSince1970: 1))
        let store = MemorySessionStore(stored: old)
        let auth = MemoryAuthService()
        let accounts = MemoryAccountService()
        let session = AppSessionModel(
            isConfigured: true,
            auth: auth,
            accounts: accounts,
            sessionStore: store,
            contextStore: nil
        )
        var language: AppLanguage?
        session.onProfileLanguage = { language = $0 }
        session.restore()
        XCTAssertEqual(session.phase, .authenticated)
        await session.loadAccount()
        XCTAssertEqual(session.loadState, .loaded)
        XCTAssertEqual(session.profile?.displayName, "Server Name")
        XCTAssertEqual(session.context.selectedMembership?.unitId, "u1")
        XCTAssertEqual(auth.refreshCalls, 1)
        XCTAssertEqual(accounts.lastAccessToken, "access-refreshed")
        XCTAssertEqual(language, .zhHans)
    }

    func testForbiddenLoadDoesNotClearSessionButShowsRetryableError() async {
        let store = MemorySessionStore(stored: MemoryAuthService.session(userId: "user-1"))
        let accounts = MemoryAccountService()
        accounts.loadError = AircncError(.forbidden)
        let session = AppSessionModel(isConfigured: true, auth: MemoryAuthService(), accounts: accounts, sessionStore: store)
        session.restore()
        await session.loadAccount()
        XCTAssertEqual(session.phase, .authenticated)
        XCTAssertEqual(session.loadState, .error(.forbidden))
        XCTAssertEqual(store.clearCalls, 0)
    }

    func testExpiredCredentialsClearSessionAndReturnToSignedOut() async {
        let store = MemorySessionStore(stored: MemoryAuthService.session(userId: "user-1"))
        let accounts = MemoryAccountService()
        accounts.loadError = AircncError(.invalidCredentials)
        let session = AppSessionModel(isConfigured: true, auth: MemoryAuthService(), accounts: accounts, sessionStore: store)
        var invalidated = false
        session.onSessionInvalidated = { invalidated = true }
        session.restore()
        await session.loadAccount()
        XCTAssertEqual(session.phase, .signedOut)
        XCTAssertTrue(invalidated)
        XCTAssertTrue(session.sessionExpiredNotice)
        XCTAssertEqual(store.clearCalls, 1)
    }

    func testProfileSaveUsesServerReturnAndTrimmedName() async {
        let session = AppSessionModel(isConfigured: true, auth: MemoryAuthService(), accounts: MemoryAccountService())
        await session.activate(MemoryAuthService.session(userId: "user-1"))
        await session.saveProfile(displayName: "  Updated Name  ", preferredLanguage: .en)
        XCTAssertEqual(session.profile?.displayName, "Updated Name")
        XCTAssertEqual(session.profile?.preferredLanguage, .en)
        XCTAssertTrue(session.profileSaved)
    }

    func testFailedProfileSaveKeepsServerBaselineAndAllowsRetry() async {
        let accounts = MemoryAccountService()
        accounts.updateResult = .failure(AircncError(.server))
        let session = AppSessionModel(isConfigured: true, auth: MemoryAuthService(), accounts: accounts)
        await session.activate(MemoryAuthService.session(userId: "user-1"))
        let original = session.profile

        await session.saveProfile(displayName: "Unsaved Draft", preferredLanguage: .zhHans)

        XCTAssertEqual(session.profile, original)
        XCTAssertEqual(session.actionError, .server)
        XCTAssertFalse(session.profileSaved)
        XCTAssertEqual(accounts.updateCalls, 1)

        accounts.updateResult = nil
        await session.saveProfile(displayName: "Unsaved Draft", preferredLanguage: .zhHans)
        XCTAssertEqual(session.profile?.displayName, "Unsaved Draft")
        XCTAssertEqual(session.profile?.preferredLanguage, .zhHans)
        XCTAssertNil(session.actionError)
        XCTAssertTrue(session.profileSaved)
        XCTAssertEqual(accounts.updateCalls, 2)
    }

    func testSignOutClearsLocalSessionEvenWhenRemoteFails() async {
        let store = MemorySessionStore(stored: MemoryAuthService.session(userId: "user-1"))
        let auth = MemoryAuthService()
        let session = AppSessionModel(isConfigured: true, auth: auth, accounts: MemoryAccountService(), sessionStore: store)
        session.restore()
        await session.signOut()
        XCTAssertEqual(session.phase, .signedOut)
        XCTAssertNil(session.userId)
        XCTAssertNil(session.selectedMembership)
        XCTAssertEqual(store.stored, nil)
        XCTAssertEqual(auth.signOutCalls, 1)
    }

    func testStaleRefreshFailureCannotInvalidateNewAccount() async {
        let old = MemoryAuthService.session(userId: "old-user", access: "old", expires: Date(timeIntervalSince1970: 1))
        let store = MemorySessionStore(stored: old)
        let auth = MemoryAuthService()
        let accounts = MemoryAccountService()
        let session = AppSessionModel(isConfigured: true, auth: auth, accounts: accounts, sessionStore: store)
        session.restore()

        let refreshStarted = XCTestExpectation(description: "old refresh started")
        let releaseRefresh = DispatchSemaphore(value: 0)
        auth.refreshHandler = { _ in
            refreshStarted.fulfill()
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    releaseRefresh.wait()
                    continuation.resume()
                }
            }
            throw AircncError(.invalidCredentials)
        }

        let oldLoad = Task { @MainActor in await session.loadAccount() }
        await fulfillment(of: [refreshStarted], timeout: 2)
        let newSession = MemoryAuthService.session(userId: "new-user", access: "new-valid")
        await session.activate(newSession)
        releaseRefresh.signal()
        await oldLoad.value

        XCTAssertEqual(session.phase, .authenticated)
        XCTAssertEqual(session.userId, "new-user")
        XCTAssertEqual(store.stored?.user.id, "new-user")
        XCTAssertEqual(store.clearCalls, 0)
    }
}

@MainActor
final class AuthFlowModelTests: XCTestCase {
    func testEmailValidationPreventsNetworkRequest() async {
        let auth = MemoryAuthService()
        let model = AuthFlowModel(auth: auth, emailLinks: nil, onAuthenticated: { _ in })
        model.email = "invalid"
        await model.sendCode()
        XCTAssertEqual(model.error, .invalidEmail)
    }

    func testCodeValidationAndSuccessfulAuthentication() async {
        let auth = MemoryAuthService()
        var authenticated = false
        let model = AuthFlowModel(auth: auth, emailLinks: nil) { _ in authenticated = true }
        model.email = "user@example.com"
        await model.sendCode()
        XCTAssertEqual(model.stage, .code)
        model.code = "123"
        await model.verifyCode()
        XCTAssertEqual(model.error, .invalidCode)
        model.code = "123456"
        await model.verifyCode()
        XCTAssertTrue(authenticated)
    }

    func testAppleCancellationIsSilentAndAppleSuccessCallsSession() async {
        struct CancelApple: AppleSignInCoordinating {
            func signIn() async throws -> AppleSignInCredential { throw AircncError(.cancelled) }
        }
        let model = AuthFlowModel(auth: MemoryAuthService(), emailLinks: nil, apple: CancelApple(), onAuthenticated: { _ in })
        await model.signInWithApple()
        XCTAssertNil(model.error)
    }
}
