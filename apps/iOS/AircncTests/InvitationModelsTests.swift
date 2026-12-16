import XCTest
@testable import Aircnc

final class InvitationModelsTests: XCTestCase {
    func testInvitationAndCreatedTokenDecodeServerFields() throws {
        let json = """
        [{"id":"inv-1","property_id":"prop-a","unit_id":"unit-a","tenancy_id":null,"email":"tenant@example.com","role":"tenant","status":"pending","expires_at":"2026-12-14T01:00:00Z","created_at":"2026-12-07T01:00:00Z","token":"raw-secret"}]
        """
        let created = try JSONDecoder().decode([CreatedUnitInvitation].self, from: Data(json.utf8))
        let row = try XCTUnwrap(created.first)
        XCTAssertEqual(row.unitId, "unit-a")
        XCTAssertNil(row.tenancyId)
        XCTAssertEqual(row.token, "raw-secret")
        XCTAssertEqual(row.invitation.normalizedStatus, .pending)
        XCTAssertTrue(row.invitation.isPending)

        let listJSON = """
        [{"id":"inv-1","property_id":"prop-a","unit_id":"unit-a","tenancy_id":"ten-1","email":"tenant@example.com","role":"co_tenant","status":"accepted","expires_at":null,"accepted_at":"2026-12-08T01:00:00.123Z","revoked_at":null,"created_at":null}]
        """
        let invitation = try JSONDecoder().decode([UnitInvitation].self, from: Data(listJSON.utf8)).first
        XCTAssertEqual(invitation?.acceptedAt, "2026-12-08T01:00:00.123Z")
        XCTAssertEqual(invitation?.normalizedStatus, .accepted)
        XCTAssertEqual(invitation?.displayStatus(now: Date()), .accepted)
    }

    func testPreviewAndAcceptanceDecode() throws {
        let previewData = Data("""
        {"status":"pending","unit_name":"Unit A","property_name":"Maple","property_city":"Austin","invited_email_hint":"t***@example.com","expires_at":null}
        """.utf8)
        let preview = try JSONDecoder().decode(InvitationPreview.self, from: previewData)
        XCTAssertEqual(preview.normalizedStatus, .pending)
        XCTAssertEqual(preview.locationSummary, "Maple · Unit A · Austin")

        let acceptanceData = Data("""
        {"tenancy_id":"ten-1","membership_id":"mem-1","unit_id":"unit-a","unit_name":"Unit A","property_id":"prop-1","property_name":"Maple","role":"tenant"}
        """.utf8)
        let accepted = try JSONDecoder().decode(AcceptedInvitation.self, from: acceptanceData)
        XCTAssertEqual(accepted.preferredContextKey, MembershipContextKey(
            appRole: .tenant, propertyId: "prop-1", unitId: "unit-a", tenancyId: "ten-1"
        ))
        XCTAssertNoThrow(try InvitationScope.validate(acceptance: accepted, expectedToken: "token"))
    }

    func testRentalOfferPreviewDecodesImmutableTermsAndRuleHashes() throws {
        let termsHash = String(repeating: "a", count: 64)
        let rulesHash = String(repeating: "b", count: 64)
        let json = """
        {"status":"pending","property_id":"prop-1","unit_id":null,"role":"tenant","offer":{"id":"offer-1","status":"sent","version":2,"terms":{"monthly_rent":4200,"currency":"USD","deposit":4200,"starts_on":"2027-01-01","ends_on":"2027-12-31","payment_note":"Monthly","additional_terms":"No smoking"},"terms_hash":"\(termsHash)","rules":{"rule_version_id":"rules-1","version":3,"title":"House rules","body":"Quiet after 10 PM","change_summary":"Quiet hours","effective_at":null},"rules_hash":"\(rulesHash)","requires_rule_confirmation":true,"expires_at":null}}
        """
        let preview = try JSONDecoder().decode(InvitationPreview.self, from: Data(json.utf8))
        let offer = try XCTUnwrap(preview.offer)
        XCTAssertEqual(preview.propertyID, "prop-1")
        XCTAssertNil(preview.unitID)
        XCTAssertEqual(offer.terms.monthlyRent, 4200)
        XCTAssertEqual(offer.terms.startsOn, "2027-01-01")
        XCTAssertEqual(offer.rules?.body, "Quiet after 10 PM")
        XCTAssertEqual(offer.termsHash, termsHash)
        XCTAssertEqual(offer.rulesHash, rulesHash)
        XCTAssertTrue(offer.requiresRuleConfirmation)
        XCTAssertEqual(InvitationErrorClassifier.classify(AircncError(.server, detail: "rental_offer_confirmation_required")), .confirmationRequired)
        XCTAssertEqual(InvitationErrorClassifier.classify(AircncError(.server, detail: "active_tenancy_already_exists")), .activeTenancyExists)
    }

    func testKnownRPCErrorsAreWhitelistedAndUnknownServerDetailIsNotPropagated() {
        let cases: [(String, InvitationError)] = [
            ("invitation_not_found", .notFound),
            ("invitation_expired", .expired),
            ("invitation_revoked", .revoked),
            ("invitation_used", .used),
            ("invitation_email_mismatch", .emailMismatch),
            ("tenancy_not_active", .tenancyNotActive),
            ("membership_revoked", .membershipRevoked),
            ("JWT expired", .unauthorized)
        ]
        for (message, expected) in cases {
            let classified = InvitationErrorClassifier.classify(AircncError(.server, detail: message))
            XCTAssertEqual(classified, expected, message)
        }
        let unknown = InvitationErrorClassifier.classify(
            AircncError(.server, detail: "database leak: token_hash=secret")
        )
        XCTAssertEqual(unknown, .server)
        XCTAssertNil(unknown.previewStatus)
        XCTAssertEqual(InvitationErrorClassifier.classify(AircncError(.network)), .network)
        XCTAssertEqual(InvitationErrorClassifier.classify(AircncError(.forbidden)), .forbidden)
    }

    func testScopeRejectsWrongUnitPropertyAndTenancy() throws {
        let invitation = UnitInvitation(
            id: "inv-1", propertyId: "prop-a", unitId: "unit-a", tenancyId: "ten-a", email: "a@example.com",
            role: "tenant", status: "pending", expiresAt: nil, acceptedAt: nil,
            revokedAt: nil, createdAt: nil
        )
        XCTAssertNoThrow(try InvitationScope.validate(invitation: invitation, propertyId: "prop-a", unitId: "unit-a"))
        XCTAssertThrowsError(try InvitationScope.validate(invitation: invitation, propertyId: "prop-a", unitId: "unit-b")) {
            XCTAssertEqual($0 as? InvitationError, .scope)
        }
        XCTAssertThrowsError(try InvitationScope.validate(invitation: invitation, propertyId: "", unitId: "unit-a"))

        let tenancy = TenancyRecord(id: "ten-a", propertyId: "prop-a", unitId: "unit-a", status: "active")
        let member = TenantMemberRecord(
            id: "mem-a", tenancyId: "ten-a", userId: "user-a", role: "tenant",
            status: "active", joinedAt: nil, removedAt: nil
        )
        XCTAssertNoThrow(try InvitationScope.validate(tenancy: tenancy, propertyId: "prop-a", unitId: "unit-a"))
        XCTAssertThrowsError(try InvitationScope.validate(tenancy: tenancy, propertyId: "prop-a", unitId: "unit-b"))
        XCTAssertThrowsError(try InvitationScope.validate(
            member: member,
            tenancy: TenancyRecord(id: "ten-b", propertyId: "prop-a", unitId: "unit-a", status: "active"),
            propertyId: "prop-a",
            unitId: "unit-a"
        )) { XCTAssertEqual($0 as? InvitationError, .scope) }
    }

    func testTokenNormalizationAcceptsFragmentAndRejectsUnsafeInput() {
        let raw = "abcdefghijklmnopqrstuvwxyz123456"
        XCTAssertEqual(InvitationToken.normalized(" https://aircnc.cc/invite.html#token=\(raw) "), raw)
        XCTAssertEqual(InvitationToken.normalized("https://aircnc.cc/invite.html?token=\(raw)"), raw)
        XCTAssertEqual(InvitationToken.normalized("https://aircnc.cc/?invite_callback=1&invite_token=\(raw)"), raw)
        XCTAssertEqual(InvitationToken.normalized("https://aircnc.cc/#access_token=session&invite_token=\(raw)"), raw)
        let link = InvitationToken.webLink(token: raw)
        XCTAssertEqual(link.absoluteString, "https://aircnc.cc/#/invite?token=\(raw)")
        XCTAssertTrue(InvitationToken.isValid(raw))
        XCTAssertFalse(InvitationToken.isValid("not found"))
        XCTAssertFalse(InvitationToken.isValid(String(repeating: "a", count: 513)))
        XCTAssertFalse(InvitationToken.isValid("../../secret"))
    }

    @MainActor
    func testCreatedInvitationSurvivesEmailRequestFailure() async throws {
        let raw = "abcdefghijklmnopqrstuvwxyz123456"
        let service = RecordingInvitationService()
        service.created = CreatedUnitInvitation(
            id: "inv-new", propertyId: "prop-a", unitId: "unit-a", tenancyId: nil, email: "tenant@example.com",
            role: "tenant", status: "pending", expiresAt: nil, createdAt: nil, token: raw
        )
        let auth = RecordingAuthService()
        auth.requestError = AircncError(.rateLimited)
        let model = TenantAccessModel(
            propertyId: "prop-a", unitId: "unit-a", service: service, auth: auth
        ) { "jwt" }

        let created = await model.createInvitation(
            email: "tenant@example.com", role: .tenant, expiry: .sevenDays
        )

        XCTAssertTrue(created)
        let createdLink = try XCTUnwrap(model.createdLink)
        XCTAssertEqual(model.emailRequestState, .rateLimited)
        XCTAssertEqual(auth.requestedEmails, ["tenant@example.com"])
        XCTAssertEqual(auth.redirectURLs.count, 1)
        let redirect = try XCTUnwrap(auth.redirectURLs.first ?? nil)
        XCTAssertTrue(redirect.absoluteString.contains("invite_callback=1"))
        XCTAssertTrue(redirect.absoluteString.contains("invite_token=\(raw)"))
        XCTAssertTrue(createdLink.absoluteString.contains("#/invite?token=\(raw)"))
    }

    @MainActor
    func testInvitationEmailCanBeRetriedAfterAcceptance() async throws {
        let raw = "abcdefghijklmnopqrstuvwxyz123456"
        let service = RecordingInvitationService()
        service.created = CreatedUnitInvitation(
            id: "inv-new", propertyId: "prop-a", unitId: "unit-a", tenancyId: nil, email: "tenant@example.com",
            role: "tenant", status: "pending", expiresAt: nil, createdAt: nil, token: raw
        )
        let auth = RecordingAuthService()
        let model = TenantAccessModel(
            propertyId: "prop-a", unitId: "unit-a", service: service, auth: auth
        ) { "jwt" }

        let created = await model.createInvitation(
            email: "tenant@example.com", role: .tenant, expiry: .sevenDays
        )
        XCTAssertTrue(created)
        XCTAssertEqual(model.emailRequestState, .requested)
        await model.resendCreatedInvitationEmail()

        XCTAssertEqual(auth.requestedEmails.count, 2)
        XCTAssertEqual(model.emailRequestState, .requested)
        XCTAssertNotNil(model.createdLink)
    }

    @MainActor
    func testInvitationEmailCanBeRetriedAfterFailure() async throws {
        let raw = "abcdefghijklmnopqrstuvwxyz123456"
        let service = RecordingInvitationService()
        service.created = CreatedUnitInvitation(
            id: "inv-new", propertyId: "prop-a", unitId: "unit-a", tenancyId: nil, email: "tenant@example.com",
            role: "tenant", status: "pending", expiresAt: nil, createdAt: nil, token: raw
        )
        let auth = RecordingAuthService()
        auth.requestError = AircncError(.network)
        let model = TenantAccessModel(
            propertyId: "prop-a", unitId: "unit-a", service: service, auth: auth
        ) { "jwt" }

        let created = await model.createInvitation(
            email: "tenant@example.com", role: .tenant, expiry: .sevenDays
        )
        XCTAssertTrue(created)
        XCTAssertEqual(model.emailRequestState, .failed)
        auth.requestError = nil
        await model.resendCreatedInvitationEmail()

        XCTAssertEqual(auth.requestedEmails.count, 2)
        XCTAssertEqual(model.emailRequestState, .requested)
    }

    @MainActor
    func testInvitationEmailCodeVerifiesThenAcceptsWithoutLosingToken() async throws {
        let raw = "abcdefghijklmnopqrstuvwxyz123456"
        let service = RecordingInvitationService()
        let accepted = AcceptedInvitation(
            tenancyId: "tenancy-a", membershipId: "member-a", unitId: "unit-a",
            unitName: "Whole home", propertyId: "property-a", propertyName: "Maple", role: "tenant"
        )
        service.accepted = accepted
        let auth = RecordingAuthService()
        auth.verificationSession = AuthSession(
            accessToken: "tenant-jwt", refreshToken: "refresh", user: AuthUser(id: "tenant", email: "tenant@example.com")
        )
        var verifiedSessions = 0
        var acceptedContexts = 0
        let model = InvitationLandingModel(
            initialToken: raw,
            service: service,
            auth: auth,
            onVerified: { _ in verifiedSessions += 1 },
            authenticatedTokenProvider: { "tenant-jwt" },
            onAccepted: { _ in acceptedContexts += 1 }
        )
        model.beginEmailVerification(prefilledEmail: "tenant@example.com")
        await model.sendVerificationCode()
        model.verificationCode = "123456"
        await model.verifyEmailCode()

        XCTAssertEqual(auth.requestedEmails, ["tenant@example.com"])
        XCTAssertEqual(auth.verifiedCodes, ["123456"])
        XCTAssertEqual(verifiedSessions, 1)
        XCTAssertEqual(acceptedContexts, 1)
        XCTAssertEqual(model.accepted, accepted)
        XCTAssertEqual(model.normalizedToken, raw)
    }

    @MainActor
    func testEmailCodeVerificationThenAcceptUsesConfirmedRentalOffer() async throws {
        let raw = "abcdefghijklmnopqrstuvwxyz123456"
        let service = RecordingInvitationService()
        let termsHash = String(repeating: "a", count: 64)
        let rulesHash = String(repeating: "b", count: 64)
        let offer = RentalOfferPreview(
            id: "offer-1", status: "sent", version: 1,
            terms: RentalOfferTerms(monthlyRent: 3200, currency: "USD", deposit: nil,
                                    startsOn: "2027-01-01", endsOn: nil,
                                    paymentNote: nil, additionalTerms: nil),
            termsHash: termsHash, rules: nil, rulesHash: rulesHash,
            requiresRuleConfirmation: true, expiresAt: nil
        )
        service.previewResult = InvitationPreview(
            status: "pending", unitName: "Unit A", propertyName: "Maple", propertyCity: nil,
            invitedEmailHint: nil, expiresAt: nil, propertyID: "prop-a", unitID: "unit-a",
            role: "tenant", offer: offer
        )
        service.accepted = AcceptedInvitation(
            tenancyId: "tenancy-a", membershipId: "member-a", unitId: "unit-a",
            unitName: "Unit A", propertyId: "prop-a", propertyName: "Maple", role: "tenant"
        )
        let auth = RecordingAuthService()
        auth.verificationSession = AuthSession(
            accessToken: "tenant-jwt", refreshToken: "refresh", user: AuthUser(id: "tenant", email: "tenant@example.com")
        )
        let model = InvitationLandingModel(
            initialToken: raw, service: service, auth: auth,
            authenticatedTokenProvider: { "tenant-jwt" }, onAccepted: { _ in }
        )
        await model.previewInvitation()
        XCTAssertFalse(model.canAccept)
        model.confirmedTerms = true
        XCTAssertTrue(model.canAccept)
        model.beginEmailVerification(prefilledEmail: "tenant@example.com")
        await model.sendVerificationCode()
        model.verificationCode = "123456"
        await model.verifyEmailCode()

        XCTAssertEqual(auth.verifiedCodes, ["123456"])
        XCTAssertEqual(service.offerAcceptanceCount, 1)
        XCTAssertEqual(service.acceptedOfferHashes, [termsHash, rulesHash])
        XCTAssertEqual(model.accepted?.tenancyId, "tenancy-a")
        XCTAssertNil(model.verificationError)
    }

    @MainActor
    func testOpeningDifferentInvitationClearsPreviousAcceptedState() async throws {
        let firstToken = "abcdefghijklmnopqrstuvwxyz123456"
        let secondToken = "zyxwvutsrqponmlkjihgfedcba654321"
        let service = RecordingInvitationService()
        service.accepted = AcceptedInvitation(
            tenancyId: "tenancy-a", membershipId: "member-a", unitId: "unit-a",
            unitName: "Whole home", propertyId: "property-a", propertyName: "Maple", role: "tenant"
        )
        let model = InvitationLandingModel(
            initialToken: firstToken,
            service: service,
            authenticatedTokenProvider: { "tenant-jwt" },
            onAccepted: { _ in }
        )
        await model.accept()
        XCTAssertNotNil(model.accepted)

        model.synchronize(token: secondToken)

        XCTAssertEqual(model.normalizedToken, secondToken)
        XCTAssertNil(model.accepted)
        XCTAssertEqual(model.verificationStage, .hidden)
        guard case .idle = model.stage else {
            return XCTFail("Expected a fresh idle state for the new token")
        }
    }

    func testTenantAccessModelDropsStaleUnitResponse() async throws {
        let service = RecordingInvitationService()
        let model = await MainActor.run {
            TenantAccessModel(propertyId: "prop-a", unitId: "unit-a", service: service) { "jwt" }
        }
        await model.load()
        let invitations = await MainActor.run { model.invitations }
        XCTAssertEqual(invitations.count, 1)
        let wrongUnit = UnitInvitation(
            id: "inv-wrong", propertyId: "prop-a", unitId: "unit-b", tenancyId: nil, email: "b@example.com",
            role: "tenant", status: "pending", expiresAt: nil, acceptedAt: nil,
            revokedAt: nil, createdAt: nil
        )
        service.invitations = [wrongUnit]
        await model.load()
        let error = await MainActor.run { model.error }
        XCTAssertEqual(error, .scope)
    }

}

private final class RecordingInvitationService: InvitationDataServicing {
    var invitations: [UnitInvitation] = []
    var created: CreatedUnitInvitation?
    var accepted: AcceptedInvitation?
    var previewResult: InvitationPreview?
    var offerInputs: [RentalOfferInput] = []
    var offerAcceptanceCount = 0
    var acceptedOfferHashes: [String] = []

    var lastPropertyID: String?
    var lastUnitID: String??

    func loadInvitations(propertyId: String, unitId: String?, accessToken: String) async throws -> [UnitInvitation] {
        lastPropertyID = propertyId
        lastUnitID = unitId
        if invitations.isEmpty {
            return [UnitInvitation(
                id: "inv-a", propertyId: propertyId, unitId: unitId, tenancyId: nil, email: "a@example.com",
                role: "tenant", status: "pending", expiresAt: nil, acceptedAt: nil,
                revokedAt: nil, createdAt: nil
            )]
        }
        return invitations
    }
    func createUnitInvitation(propertyId: String, unitId: String?, email: String, expiresInSeconds: Int, tenancyId: String?, role: String, accessToken: String) async throws -> CreatedUnitInvitation {
        if let created { return created }
        fatalError()
    }
    func createRentalOffer(_ input: RentalOfferInput, accessToken: String) async throws -> CreatedUnitInvitation {
        offerInputs.append(input)
        return CreatedUnitInvitation(
            id: "inv-offer", propertyId: input.propertyId, unitId: input.unitId,
            tenancyId: input.tenancyId, email: input.email, role: input.role,
            status: "pending", expiresAt: nil, createdAt: nil, token: "offer-token"
        )
    }
    func revokeUnitInvitation(id: String, accessToken: String) async throws {}
    func previewUnitInvitation(token: String, accessToken: String?) async throws -> InvitationPreview {
        if let previewResult { return previewResult }
        fatalError()
    }
    func previewRentalOffer(token: String, accessToken: String?) async throws -> InvitationPreview {
        try await previewUnitInvitation(token: token, accessToken: accessToken)
    }
    func acceptRentalOffer(token: String, offer: RentalOfferPreview, confirmed: Bool, accessToken: String) async throws -> AcceptedInvitation {
        offerAcceptanceCount += 1
        acceptedOfferHashes = [offer.termsHash, offer.rulesHash].compactMap { $0 }
        XCTAssertTrue(confirmed)
        if let accepted { return accepted }
        fatalError()
    }
    func acceptUnitInvitation(token: String, accessToken: String) async throws -> AcceptedInvitation {
        if let accepted { return accepted }
        fatalError()
    }
    func loadActiveTenancies(propertyId: String, unitId: String?, accessToken: String) async throws -> [TenancyRecord] { [] }
    func loadActiveMembers(tenancyIds: [String], accessToken: String) async throws -> [TenantMemberRecord] { [] }
    func removeTenantMember(_ member: TenantMemberRecord, accessToken: String) async throws -> TenantMemberRecord { fatalError() }
    func endTenancy(_ tenancy: TenancyRecord, propertyId: String, unitId: String?, accessToken: String) async throws -> TenancyRecord { fatalError() }
}

extension InvitationModelsTests {
    func testRentalOfferComposerValidatesRentAndSendsCompleteTerms() async throws {
        let service = RecordingInvitationService()
        let model = await MainActor.run {
            TenantAccessModel(propertyId: "prop-a", unitId: "unit-a", service: service) { "jwt" }
        }
        let invalid = await model.createRentalOffer(email: "tenant@example.com", role: .tenant, expiry: .sevenDays)
        XCTAssertFalse(invalid)
        let validationError = await MainActor.run { model.error }
        XCTAssertEqual(validationError, .invalidTerms)
        XCTAssertTrue(service.offerInputs.isEmpty)

        try await MainActor.run {
            model.monthlyRent = "4,200"
            model.deposit = "4200"
            model.currency = "usd"
            model.hasStartDate = true
            model.hasEndDate = true
            model.startsOn = try XCTUnwrap(Calendar(identifier: .gregorian).date(
                from: DateComponents(timeZone: TimeZone(secondsFromGMT: 0), year: 2027, month: 1, day: 1)
            ))
            model.endsOn = try XCTUnwrap(Calendar(identifier: .gregorian).date(
                from: DateComponents(timeZone: TimeZone(secondsFromGMT: 0), year: 2027, month: 12, day: 31)
            ))
            model.paymentNote = "First day"
            model.additionalTerms = "No smoking"
            model.ruleTitle = "Rules"
            model.ruleBody = "Quiet hours"
        }
        let success = await model.createRentalOffer(email: " tenant@example.com ", role: .tenant, expiry: .thirtyDays)
        let sendError = await MainActor.run { model.error }
        XCTAssertTrue(success, "send failed: \(String(describing: sendError))")
        let input = try XCTUnwrap(service.offerInputs.last)
        XCTAssertEqual(input.propertyId, "prop-a")
        XCTAssertEqual(input.unitId, "unit-a")
        XCTAssertEqual(input.email, "tenant@example.com")
        XCTAssertEqual(input.monthlyRent, 4200)
        XCTAssertEqual(input.deposit, 4200)
        XCTAssertEqual(input.currency, "USD")
        XCTAssertEqual(input.startsOn, "2027-01-01")
        XCTAssertEqual(input.endsOn, "2027-12-31")
        XCTAssertEqual(input.paymentNote, "First day")
        XCTAssertEqual(input.additionalTerms, "No smoking")
        XCTAssertEqual(input.ruleTitle, "Rules")
        XCTAssertEqual(input.ruleBody, "Quiet hours")
        XCTAssertEqual(input.expiresInSeconds, InvitationExpiry.thirtyDays.rawValue)
        let createdOffer = await MainActor.run { model.createdOffer }
        XCTAssertTrue(createdOffer)
    }

    func testAcceptRentalOfferRPCSendsExactHashesAndConfirmation() async throws {
        final class Capture: URLProtocol {
            static var requestBody: [String: Any] = [:]
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                var body = request.httpBody
                if body == nil, let stream = request.httpBodyStream {
                    stream.open()
                    defer { stream.close() }
                    var data = Data()
                    let bufferSize = 4096
                    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
                    defer { buffer.deallocate() }
                    while stream.hasBytesAvailable {
                        let count = stream.read(buffer, maxLength: bufferSize)
                        if count <= 0 { break }
                        data.append(buffer, count: count)
                    }
                    body = data
                }
                if let body,
                   let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                    Self.requestBody = object
                }
                let json = """
                [{"tenancy_id":"ten-1","membership_id":"mem-1","unit_id":"unit-a","unit_name":"Unit A","property_id":"prop-1","property_name":"Maple","role":"tenant"}]
                """
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(json.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Capture.self]
        let config = try PublicSupabaseConfig.read(environment: [
            "AIRCNC_SUPABASE_URL": "https://example.supabase.co",
            "AIRCNC_SUPABASE_ANON_KEY": "public-anon"
        ], infoDictionary: nil, loadBundleResource: false)
        let client = SupabaseAPIClient(config: config, session: URLSession(configuration: configuration))
        let termsHash = String(repeating: "a", count: 64)
        let rulesHash = String(repeating: "b", count: 64)
        let offer = RentalOfferPreview(
            id: "offer-1", status: "sent", version: 1,
            terms: RentalOfferTerms(monthlyRent: 3000, currency: "USD", deposit: nil,
                                    startsOn: nil, endsOn: nil, paymentNote: nil, additionalTerms: nil),
            termsHash: termsHash, rules: nil, rulesHash: rulesHash,
            requiresRuleConfirmation: true, expiresAt: nil
        )
        let accepted = try await client.acceptRentalOffer(
            token: "token-1", offer: offer, confirmed: true, accessToken: "jwt"
        )
        XCTAssertEqual(accepted.tenancyId, "ten-1")
        XCTAssertEqual(Capture.requestBody["p_token"] as? String, "token-1")
        XCTAssertEqual(Capture.requestBody["p_terms_hash"] as? String, termsHash)
        XCTAssertEqual(Capture.requestBody["p_rules_hash"] as? String, rulesHash)
        XCTAssertEqual(Capture.requestBody["p_confirmed"] as? Bool, true)
        XCTAssertEqual(Capture.requestBody.count, 4)
    }
}

private final class RecordingAuthService: AuthServicing {
    var requestError: Error?
    var requestedEmails: [String] = []
    var redirectURLs: [URL?] = []
    var verifiedCodes: [String] = []
    var verificationSession: AuthSession?

    func requestEmailCode(email: String, options: EmailOTPOptions) async throws {
        requestedEmails.append(email)
        redirectURLs.append(options.redirectTo)
        if let requestError { throw requestError }
    }
    func verifyEmailCode(email: String, code: String) async throws -> AuthSession {
        verifiedCodes.append(code)
        return verificationSession ?? AuthSession(
            accessToken: "jwt", refreshToken: "refresh", user: AuthUser(id: "user", email: email)
        )
    }
    func exchangeAuthorizationCode(_ code: String, verifier: String) async throws -> AuthSession { fatalError() }
    func fetchUser(accessToken: String) async throws -> AuthUser { fatalError() }
    func refreshedSession(_ session: AuthSession) async throws -> AuthSession { fatalError() }
    func signOut(_ session: AuthSession?) async throws {}
    func signInWithApple(idToken: String, nonce: String) async throws -> AuthSession { fatalError() }
}
