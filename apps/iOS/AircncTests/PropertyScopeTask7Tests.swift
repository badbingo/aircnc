import XCTest
@testable import Aircnc

final class PropertyScopeTask7Tests: XCTestCase {
    private let property = "22222222-2222-4222-8222-222222222222"
    private let unitA = "33333333-3333-4333-8333-333333333333"
    private let unitB = "44444444-4444-4444-8444-444444444444"
    private let tenancy = "55555555-5555-4555-8555-555555555555"
    private let invitation = "66666666-6666-4666-8666-666666666666"
    private let photo = "77777777-7777-4777-8777-777777777777"

    override func setUp() {
        super.setUp()
        Task7HTTPStub.reset()
    }

    override func tearDown() {
        Task7HTTPStub.reset()
        super.tearDown()
    }

    // MARK: Invitation / tenancy queries and payloads

    func testPropertyScopedInvitationAndTenancyQueriesUsePropertyAndNullUnit() async throws {
        let client = try makeClient()
        Task7HTTPStub.handler = { request in
            let path = request.url?.path ?? ""
            let body: String
            if path.hasSuffix("/invitations") {
                body = #"[{"id":"\#(self.invitation)","property_id":"\#(self.property)","unit_id":null,"tenancy_id":null,"email":"owner@example.com","role":"tenant","status":"pending","expires_at":null,"accepted_at":null,"revoked_at":null,"created_at":null}]"#
            } else {
                body = #"[{"id":"\#(self.tenancy)","property_id":"\#(self.property)","unit_id":null,"status":"active"}]"#
            }
            return (self.response(request, status: 200), Data(body.utf8))
        }

        let invitations = try await client.loadInvitations(
            propertyId: property, unitId: nil, accessToken: "token"
        )
        let tenancies = try await client.loadActiveTenancies(
            propertyId: property, unitId: "  ", accessToken: "token"
        )

        XCTAssertNil(invitations.first?.unitId)
        XCTAssertNil(tenancies.first?.unitId)
        XCTAssertEqual(Task7HTTPStub.requests.count, 2)
        for request in Task7HTTPStub.requests {
            let query = try XCTUnwrap(Self.query(request))
            XCTAssertEqual(query["property_id"], "eq.\(property)")
            XCTAssertEqual(query["unit_id"], "is.null")
        }
    }

    func testUnitScopedQueriesUseEqAndRejectCrossPropertyOrUnitRows() async throws {
        let client = try makeClient()
        Task7HTTPStub.handler = { request in
            let body = #"[{"id":"\#(self.invitation)","property_id":"\#(self.property)","unit_id":"\#(self.unitB)","tenancy_id":null,"email":"owner@example.com","role":"tenant","status":"pending","expires_at":null,"accepted_at":null,"revoked_at":null,"created_at":null}]"#
            return (self.response(request, status: 200), Data(body.utf8))
        }

        do {
            _ = try await client.loadInvitations(
                propertyId: property, unitId: unitA, accessToken: "token"
            )
            XCTFail("A row from another unit must be rejected")
        } catch let error as InvitationError {
            XCTAssertEqual(error, .scope)
        }
        let request = try XCTUnwrap(Task7HTTPStub.requests.first)
        let query = try XCTUnwrap(Self.query(request))
        XCTAssertEqual(query["unit_id"], "eq.\(unitA)")

        let otherProperty = "88888888-8888-4888-8888-888888888888"
        let wrongProperty = UnitInvitation(
            id: invitation, propertyId: otherProperty, unitId: unitA, tenancyId: nil,
            email: "tenant@example.com", role: "tenant", status: "pending", expiresAt: nil,
            acceptedAt: nil, revokedAt: nil, createdAt: nil
        )
        XCTAssertThrowsError(try InvitationScope.validate(
            invitation: wrongProperty, propertyId: property, unitId: unitA
        )) { XCTAssertEqual($0 as? InvitationError, .scope) }
    }

    func testCreateInvitationEncodesExplicitNullsAndValidatesCreatedScope() async throws {
        let client = try makeClient()
        Task7HTTPStub.handler = { request in
            let body = #"[{"id":"\#(self.invitation)","property_id":"\#(self.property)","unit_id":null,"tenancy_id":"\#(self.tenancy)","email":"tenant@example.com","role":"tenant","status":"pending","expires_at":null,"created_at":null,"token":"raw-token"}]"#
            return (self.response(request, status: 200), Data(body.utf8))
        }

        let created = try await client.createUnitInvitation(
            propertyId: property, unitId: nil, email: "tenant@example.com",
            expiresInSeconds: 604800, tenancyId: tenancy, role: "tenant", accessToken: "token"
        )

        XCTAssertNil(created.unitId)
        let request = try XCTUnwrap(Task7HTTPStub.requests.first)
        XCTAssertEqual(request.url?.path, "/rest/v1/rpc/create_unit_invitation")
        let body = try Self.jsonObject(request)
        XCTAssertEqual(body["p_property_id"] as? String, property)
        XCTAssertTrue(body.keys.contains("p_unit_id"))
        XCTAssertEqual(body["p_unit_id"] as? NSNull, NSNull())
    }

    func testMultiUnitMissingUnitAndDatabaseUnitRequiredMapToActionableError() async throws {
        let client = try makeClient()
        Task7HTTPStub.handler = { request in
            let body = #"{"code":"23514","message":"multi-unit tenancy/invitation/message requires unit_id"}"#
            return (self.response(request, status: 400), Data(body.utf8))
        }

        do {
            _ = try await client.createUnitInvitation(
                propertyId: property, unitId: nil, email: "tenant@example.com",
                expiresInSeconds: 604800, tenancyId: nil, role: "tenant", accessToken: "token"
            )
            XCTFail("Database must reject a missing multi-unit unit_id")
        } catch let error as InvitationError {
            XCTAssertEqual(error, .unitRequired)
        }
    }

    func testEndTenancyPatchesExactPropertyAndNullUnitAndValidatesResponse() async throws {
        let client = try makeClient()
        let original = TenancyRecord(id: tenancy, propertyId: property, unitId: nil, status: "active")
        Task7HTTPStub.handler = { request in
            let body = #"[{"id":"\#(self.tenancy)","property_id":"\#(self.property)","unit_id":null,"status":"ended"}]"#
            return (self.response(request, status: 200), Data(body.utf8))
        }

        let ended = try await client.endTenancy(
            original, propertyId: property, unitId: nil, accessToken: "token"
        )
        XCTAssertEqual(ended.status, "ended")
        let request = try XCTUnwrap(Task7HTTPStub.requests.first)
        let query = try XCTUnwrap(Self.query(request))
        XCTAssertEqual(query["id"], "eq.\(tenancy)")
        XCTAssertEqual(query["property_id"], "eq.\(property)")
        XCTAssertEqual(query["unit_id"], "is.null")
    }

    // MARK: Profile sharing for property-scoped tenancy

    func testWholeHomeVisibilityQueriesAndBulkGrantUseNullUnit() async throws {
        let client = try makeClient()
        Task7HTTPStub.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/tenancies") {
                let body = #"[{"id":"\#(self.tenancy)","property_id":"\#(self.property)","unit_id":null,"status":"active","starts_on":null,"ends_on":null}]"#
                return (self.response(request, status: 200), Data(body.utf8))
            }
            if path.hasSuffix("/profile_items") {
                let body = #"[{"id":"\#(self.invitation)","property_id":"\#(self.property)","unit_id":null,"category":"internet","title":"Wi-Fi","body":"Network","sort_order":0,"archived_at":null}]"#
                return (self.response(request, status: 200), Data(body.utf8))
            }
            if path.hasSuffix("/profile_item_grants") {
                return (self.response(request, status: 200), Data("[]".utf8))
            }
            if path.hasSuffix("/set_unit_profile_grants") {
                return (self.response(request, status: 200), Data("1".utf8))
            }
            XCTFail("Unexpected request \(path)")
            return (self.response(request, status: 500), Data())
        }

        let tenancies = try await client.loadVisibilityTenancies(
            propertyId: property, unitId: nil, accessToken: "token"
        )
        let items = try await client.loadVisibilityItems(
            propertyId: property, unitId: nil, accessToken: "token"
        )
        let grants = try await client.loadGrants(
            propertyId: property, unitId: nil, tenancyId: tenancy, accessToken: "token"
        )
        let count = try await client.setUnitGrants(
            propertyId: property, unitId: nil, tenancyId: tenancy,
            mode: .recommended, accessToken: "token"
        )

        XCTAssertNil(tenancies.first?.unitId)
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(grants.isEmpty)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(Task7HTTPStub.requests.count, 4)
        for request in Task7HTTPStub.requests {
            let path = request.url?.path ?? ""
            if path.hasSuffix("/rpc/set_unit_profile_grants") || path.hasSuffix("/profile_item_grants") {
                continue
            }
            let query = try XCTUnwrap(Self.query(request))
            XCTAssertEqual(query["property_id"], "eq.\(property)")
            XCTAssertEqual(query["unit_id"], "is.null")
        }
        let grantRequest = try XCTUnwrap(Task7HTTPStub.requests.first {
            $0.url?.path.hasSuffix("/profile_item_grants") == true
        })
        XCTAssertEqual(try Self.query(grantRequest)["tenancy_id"], "eq.\(tenancy)")
        let rpc = try XCTUnwrap(Task7HTTPStub.requests.last)
        let body = try Self.jsonObject(rpc)
        XCTAssertEqual(body["p_tenancy_id"] as? String, tenancy)
        XCTAssertTrue(body.keys.contains("p_unit_id"))
        XCTAssertEqual(body["p_unit_id"] as? NSNull, NSNull())
    }

    func testPropertyScopedInvitationAcceptanceAllowsNullUnitWithoutFakingIt() throws {
        let data = Data(#"{"tenancy_id":"\#(tenancy)","membership_id":"member-a","unit_id":null,"unit_name":null,"property_id":"\#(property)","property_name":"Maple House","role":"tenant"}"#.utf8)
        let accepted = try JSONDecoder().decode(AcceptedInvitation.self, from: data)

        XCTAssertNil(accepted.unitId)
        XCTAssertNil(accepted.preferredContextKey.unitId)
        XCTAssertNoThrow(try InvitationScope.validate(acceptance: accepted, expectedToken: "raw-token"))
    }

    // MARK: Rental property namespace

    @MainActor
    func testPropertyScopedRentalLoadsAndUsesPropertyPhotoNamespaceWithoutFakeUnit() async throws {
        let service = RecordingRentalService()
        let model = MyRentalModel(tenancyId: tenancy, service: service, tokenProvider: { "token" })
        let photo = try makePhoto(namespace: property)
        service.rental = RentalDetails(
            tenancy: RentalTenancy(id: tenancy, role: "tenant", startsOn: nil, endsOn: nil),
            property: RentalProperty(
                id: property, name: "Maple House", addressLine1: "1 Main", addressLine2: nil,
                city: "Austin", state: "TX", postalCode: "78701", country: "US"
            ),
            unit: nil,
            items: [],
            photos: [photo]
        )

        await model.load()
        XCTAssertNil(model.rental?.unit)
        XCTAssertEqual(model.photoScope?.propertyID, property)
        XCTAssertNil(model.photoScope?.unitID)
        await model.loadPhotoIfNeeded(photo)
        XCTAssertEqual(service.downloadedScopes.map(\.propertyID), [property])
        XCTAssertEqual(service.downloadedScopes.compactMap(\.unitID), [])
        XCTAssertNotNil(model.photoData(for: photo))
    }

    func testRentalDecoderAcceptsExplicitNullUnit() throws {
        let data = Data(#"{"tenancy":{"id":"t","role":"tenant","starts_on":null,"ends_on":null},"property":{"id":"p","name":"Home","address_line1":null,"address_line2":null,"city":null,"state":null,"postal_code":null,"country":null},"unit":null,"photos":[],"items":[]}"#.utf8)
        let rental = try JSONDecoder().decode(RentalDetails.self, from: data)
        XCTAssertNil(rental.unit)
    }

    // MARK: Message scope

    @MainActor
    func testMessageFiltersPropertyUnitAndTenancyWithoutNilUnitMeansAll() async throws {
        let propertyRow = try makeConversation(
            tenancyID: tenancy, propertyID: property, unitID: nil, unitName: nil
        )
        let unitRow = try makeConversation(
            tenancyID: "55555555-5555-4555-8555-555555555556",
            propertyID: property, unitID: unitA, unitName: "Unit A"
        )
        let otherRow = try makeConversation(
            tenancyID: "55555555-5555-4555-8555-555555555557",
            propertyID: property, unitID: unitB, unitName: "Unit B"
        )
        let service = StaticMessageService(rows: [propertyRow, unitRow, otherRow])

        let propertyModel = MessageListModel(
            propertyID: property, unitID: nil, service: service, tokenProvider: { "token" }
        )
        await propertyModel.load()
        XCTAssertEqual(Set(propertyModel.scopedConversations.map(\.id)), Set([propertyRow.id, unitRow.id, otherRow.id]))

        let unitModel = MessageListModel(
            propertyID: property, unitID: unitA, service: service, tokenProvider: { "token" }
        )
        await unitModel.load()
        XCTAssertEqual(unitModel.scopedConversations.map(\.id), [unitRow.id])

        let deepLink = MessageListModel(
            propertyID: property, unitID: nil, tenancyID: tenancy,
            service: service, tokenProvider: { "token" }
        )
        await deepLink.load()
        XCTAssertEqual(deepLink.scopedConversations.map(\.id), [propertyRow.id])
        XCTAssertEqual(propertyRow.scopeDisplayName, "Maple House")
    }

    // MARK: Helpers

    private func makeClient() throws -> SupabaseAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Task7HTTPStub.self]
        let session = URLSession(configuration: configuration)
        let config = try PublicSupabaseConfig.read(environment: [
            "AIRCNC_SUPABASE_URL": "https://example.supabase.co",
            "AIRCNC_SUPABASE_ANON_KEY": "public-anon"
        ], infoDictionary: nil, loadBundleResource: false)
        return SupabaseAPIClient(config: config, session: session)
    }

    private func response(_ request: URLRequest, status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    private static func query(_ request: URLRequest) throws -> [String: String?] {
        let items = try XCTUnwrap(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems)
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value) })
    }

    private static func jsonObject(_ request: URLRequest) throws -> [String: Any] {
        let data: Data
        if let body = request.httpBody {
            data = body
        } else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var chunks = Data()
            let bufferSize = 4096
            var buffer = [UInt8](repeating: 0, count: bufferSize)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: bufferSize)
                if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeContentData) }
                if count == 0 { break }
                chunks.append(buffer, count: count)
            }
            data = chunks
        } else {
            throw URLError(.cannotDecodeContentData)
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func makePhoto(namespace: String) throws -> RentalPhoto {
        RentalPhoto(
            id: photo, caption: "Front", storagePath: "\(namespace.lowercased())/\(photo.lowercased()).jpg",
            sortOrder: 0, isCover: true, width: nil, height: nil
        )
    }

    private func makeConversation(
        tenancyID: String,
        propertyID: String,
        unitID: String?,
        unitName: String?
    ) throws -> MessageConversation {
        let unitJSON: String
        if let unitID, let unitName {
            unitJSON = #"{"id":"\#(unitID)","name":"\#(unitName)"}"#
        } else {
            unitJSON = "null"
        }
        let unitIDJSON = unitID.map { "\"\($0)\"" } ?? "null"
        let data = Data(#"{"tenancy":{"id":"\#(tenancyID)","property_id":"\#(propertyID)","unit_id":\#(unitIDJSON),"status":"active"},"property":{"id":"\#(propertyID)","name":"Maple House"},"unit":\#(unitJSON),"viewer_role":"tenant","member_id":null,"last_message":null,"unread_count":0,"last_read_seq":0,"last_delivered_seq":0}"#.utf8)
        return try JSONDecoder().decode(MessageConversation.self, from: data)
    }
}

private final class Task7HTTPStub: URLProtocol {
    static var requests: [URLRequest] = []
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func reset() {
        requests = []
        handler = nil
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append(request)
        do {
            guard let handler = Self.handler else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty { client?.urlProtocol(self, didLoad: data) }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@MainActor
private final class RecordingRentalService: MyRentalDataServicing {
    var rental: RentalDetails?
    var downloadedScopes: [(propertyID: String, unitID: String?)] = []

    func getMyRental(tenancyId: String?, accessToken: String) async throws -> RentalDetails {
        guard let rental else { throw RentalServiceError.server }
        return rental
    }

    func searchMyRentalItems(tenancyId: String, query: String, accessToken: String) async throws -> [RentalSearchResult] { [] }

    func downloadRentalPhoto(photo: RentalPhoto, propertyID: String, unitID: String?, accessToken: String) async throws -> Data {
        downloadedScopes.append((propertyID, unitID))
        return Data("photo".utf8)
    }

    func downloadRentalAttachment(attachmentId: String, accessToken: String) async throws -> RentalDownload {
        throw RentalServiceError.notShared
    }
}

private final class StaticMessageService: MessagesDataServicing {
    let rows: [MessageConversation]

    init(rows: [MessageConversation]) { self.rows = rows }

    func listConversations(accessToken: String) async throws -> [MessageConversation] { rows }
    func getMessages(tenancyId: String, beforeSeq: Int?, limit: Int, accessToken: String) async throws -> MessagePage {
        MessagePage(messages: [], hasMore: false, lastReadSeq: 0)
    }
    func sendMessage(tenancyId: String, clientMessageId: String, body: String, storagePath: String?, mimeType: String?, sizeBytes: Int?, accessToken: String) async throws -> SentMessage {
        fatalError()
    }
    func markMessagesRead(tenancyId: String, seq: Int, accessToken: String) async throws -> MessageReadReceipt { fatalError() }
    func markMessagesDelivered(tenancyId: String, seq: Int, accessToken: String) async throws -> MessageReadReceipt { fatalError() }
    func uploadMessageImage(tenancyId: String, userId: String, image: MessageImagePayload, accessToken: String) async throws -> String { fatalError() }
    func downloadMessageImage(attachmentId: String, accessToken: String) async throws -> MessageImageDownload { fatalError() }
}
