import XCTest
@testable import Aircnc

@MainActor
final class ProfileVisibilityAndRentalTests: XCTestCase {
    func testGrantDecodesSingleObjectOrArray() throws {
        let object = Data("""
        {"id":"g1","profile_item_id":"i1","tenancy_id":"t1","member_id":null,"revoked_at":null}
        """.utf8)
        let array = Data("""
        [{"id":"g1","profile_item_id":"i1","tenancy_id":"t1","member_id":"m1","revoked_at":null}]
        """.utf8)
        let fromObject = try RentalPayload.decodeObject(ProfileItemGrant.self, from: object)
        let fromArray = try RentalPayload.decodeObject(ProfileItemGrant.self, from: array)
        XCTAssertNil(fromObject.memberId)
        XCTAssertEqual(fromArray.memberId, "m1")
        XCTAssertEqual(try RentalPayload.decodeArray(ProfileItemGrant.self, from: object), [fromObject])
    }

    func testShareableAndRecommendedSetsMatchContract() {
        let expectedShareable: Set<ProfileCategory> = [
            .checkIn, .checkOut, .parkingAccess, .utilities, .internet,
            .appliances, .instructions, .warranty, .maintenance, .other
        ]
        XCTAssertEqual(ProfileCategory.shareableCategories, expectedShareable)
        XCTAssertEqual(ProfileCategory.recommendedCategories, [
            .checkIn, .checkOut, .parkingAccess, .utilities, .internet,
            .appliances, .instructions, .maintenance
        ])
        XCTAssertFalse(ProfileCategory.financial.isShareable)
        XCTAssertFalse(ProfileCategory.privateNote.isShareable)
        XCTAssertTrue(ProfileCategory.warranty.isShareable)
        XCTAssertFalse(ProfileCategory.warranty.isRecommended)
    }

    func testRentalObjectDecodingFiltersPrivateItemsAndFormatsAddress() throws {
        let data = Data(Self.rentalJSON.utf8)
        let rental = try RentalPayload.decodeObject(RentalDetails.self, from: data)
        XCTAssertEqual(rental.tenancy.id, "tenancy-a")
        XCTAssertEqual(rental.items.count, 3)
        XCTAssertEqual(rental.safeItems.map(\.id), ["item-internet", "item-instructions"])
        XCTAssertEqual(rental.property.addressSummary, "100 Main St, Unit 2 · Austin, TX 78701 · US")
        XCTAssertEqual(rental.safeItems.first?.attachments.first?.originalName, "wifi.pdf")
    }

    func testTenancyAndMemberScopeInheritanceAndSensitiveGuard() async throws {
        let service = MockVisibilityService()
        let model = ProfileVisibilityModel(
            propertyId: "property-a",
            unitId: "unit-a",
            initialTenancyId: "tenancy-a",
            service: service,
            tokenProvider: { "token" }
        )
        await model.load()
        XCTAssertTrue(model.hasActiveTenancy)
        XCTAssertEqual(model.activeTenancies.count, 1)
        XCTAssertTrue(model.isVisible(Self.itemInternet))
        XCTAssertFalse(model.isVisible(Self.itemCheckIn))
        XCTAssertEqual(model.items.count, 4)

        model.selectedMemberId = "member-a"
        model.memberChanged()
        XCTAssertTrue(model.isVisible(Self.itemInternet))
        XCTAssertTrue(model.hasInheritedTenancyGrant(Self.itemInternet))

        await model.setGrant(Self.itemInternet, enabled: false)
        XCTAssertEqual(service.setItemCalls, 0)
        XCTAssertEqual(model.notice, .visibilityInheritedGrant)
        XCTAssertNil(model.error)

        await model.setGrant(Self.itemFinancial, enabled: true)
        await model.setGrant(Self.itemPrivate, enabled: true)
        XCTAssertEqual(service.setItemCalls, 0)
        XCTAssertEqual(model.error, .scope)

        model.selectedMemberId = ""
        await model.setGrant(Self.itemInternet, enabled: false)
        XCTAssertEqual(service.setItemCalls, 1)
        XCTAssertEqual(service.lastMemberId, nil)
        XCTAssertFalse(model.isVisible(Self.itemInternet))
        XCTAssertEqual(model.notice, .visibilitySaved)
    }

    func testMemberSpecificGrantUsesMemberIDAndBulkRequiresTenancyScope() async throws {
        let service = MockVisibilityService()
        let model = ProfileVisibilityModel(
            propertyId: "property-a",
            unitId: "unit-a",
            service: service,
            tokenProvider: { "token" }
        )
        await model.load()
        model.selectedMemberId = "member-b"
        model.memberChanged()
        await model.setGrant(Self.itemCheckIn, enabled: true)
        XCTAssertEqual(service.setItemCalls, 1)
        XCTAssertEqual(service.lastMemberId, "member-b")
        XCTAssertTrue(model.isVisible(Self.itemCheckIn))

        await model.bulkSet(.recommended)
        XCTAssertEqual(service.bulkCalls, 0)

        model.selectedMemberId = ""
        await model.bulkSet(.recommended)
        XCTAssertEqual(service.bulkCalls, 1)
        XCTAssertEqual(service.lastMode, .recommended)
        XCTAssertEqual(model.notice, .visibilityBulkSaved)
    }

    func testNoActiveTenancyShowsInvitationState() async {
        let service = MockVisibilityService()
        service.tenancies = []
        let model = ProfileVisibilityModel(propertyId: "property-a", unitId: "unit-a", service: service, tokenProvider: { "token" })
        await model.load()
        XCTAssertFalse(model.hasActiveTenancy)
        XCTAssertNil(model.error)
        XCTAssertEqual(service.grantLoadCalls, 0)
    }

    func testRentalGroupsSearchClearAndAttachmentDenied() async throws {
        let service = MockRentalService()
        let model = MyRentalModel(tenancyId: "tenancy-a", service: service, tokenProvider: { "token" })
        await model.load()
        XCTAssertEqual(model.sharedCount, 2)
        XCTAssertEqual(model.groups.map(\.category), [.internet, .instructions])
        XCTAssertEqual(model.groups.first?.items.count, 1)

        model.query = "wifi"
        await model.search()
        XCTAssertEqual(model.visibleItems.map(\.id), ["item-internet"])
        XCTAssertEqual(model.appliedQuery, "wifi")
        XCTAssertFalse(model.showsNoSearchResults)

        service.searchResults = []
        model.query = "nothing"
        await model.search()
        XCTAssertTrue(model.showsNoSearchResults)
        model.clearSearch()
        XCTAssertNil(model.searchIds)
        XCTAssertEqual(model.visibleItems.count, 2)

        let attachment = try XCTUnwrap(model.safeItems.first?.attachments.first)
        service.downloadError = .notShared
        let downloaded = await model.download(attachment)
        XCTAssertNil(downloaded)
        XCTAssertTrue(model.downloadFailed)
        XCTAssertEqual(service.downloadCalls, 1)

        let foreign = RentalAttachment(
            id: "attachment-private", originalName: "secret.pdf", mimeType: "application/pdf",
            sizeBytes: 10, createdAt: nil
        )
        let blocked = await model.download(foreign)
        XCTAssertNil(blocked)
        XCTAssertEqual(service.downloadCalls, 1)
    }

    func testSilentRefreshPreservesSubmittedSearchAndFailureKeepsContent() async throws {
        let service = ControlledRentalService()
        let model = MyRentalModel(tenancyId: "tenancy-a", service: service, tokenProvider: { "token" })
        await model.load()
        model.query = "wifi"
        await model.search()
        let original = try XCTUnwrap(model.rental)
        let originalIDs = model.searchIds
        let originalSearchCalls = service.searchCalls

        var refreshedItems = original.items
        refreshedItems.append(RentalItem(
            id: "item-checkin", category: "check_in", title: "Check-in", body: "Code",
            sortOrder: 3, createdAt: nil, updatedAt: nil, attachments: []
        ))
        let refreshed = RentalDetails(
            tenancy: original.tenancy, property: original.property, unit: original.unit,
            items: refreshedItems
        )
        service.rentalHandler = { _ in refreshed }
        await model.refreshPreservingSearch()

        XCTAssertEqual(service.rentalCalls, 2)
        XCTAssertEqual(service.searchCalls, originalSearchCalls + 1)
        XCTAssertEqual(model.query, "wifi")
        XCTAssertEqual(model.appliedQuery, "wifi")
        XCTAssertEqual(model.searchIds, originalIDs)
        XCTAssertEqual(model.sharedCount, 3)
        XCTAssertFalse(model.isLoading)
        XCTAssertFalse(model.isSearching)
        XCTAssertNil(model.error)

        service.rentalHandler = { _ in throw RentalServiceError.network }
        await model.refreshPreservingSearch()
        XCTAssertEqual(model.rental, refreshed)
        XCTAssertEqual(model.query, "wifi")
        XCTAssertEqual(model.appliedQuery, "wifi")
        XCTAssertEqual(model.searchIds, originalIDs)
        XCTAssertEqual(model.visibleItems.map(\.id), ["item-internet"])
        XCTAssertEqual(model.error, .network)
        XCTAssertFalse(model.isLoading)
    }

    func testStaleRentalResponseCannotOverwriteNewerRefresh() async throws {
        let service = ControlledRentalService()
        let model = MyRentalModel(tenancyId: "tenancy-a", service: service, tokenProvider: { "token" })
        await model.load()
        let original = try XCTUnwrap(model.rental)
        let extra = RentalItem(
            id: "item-checkin", category: "check_in", title: "Check-in", body: "Code",
            sortOrder: 3, createdAt: nil, updatedAt: nil, attachments: []
        )
        let newest = RentalDetails(
            tenancy: original.tenancy, property: original.property, unit: original.unit,
            items: original.items + [extra]
        )
        let staleStarted = expectation(description: "stale rental request started")
        service.rentalHandler = { call in
            if call == 2 {
                staleStarted.fulfill()
                await withCheckedContinuation { continuation in
                    service.rentalGate = continuation
                }
                return original
            }
            return newest
        }

        let staleTask = Task { await model.refreshPreservingSearch() }
        await fulfillment(of: [staleStarted], timeout: 2)
        XCTAssertFalse(model.isLoading, "Refreshing existing content must not show the full-page loading state")

        let latestTask = Task { await model.refreshPreservingSearch() }
        await latestTask.value
        XCTAssertEqual(model.sharedCount, 3)

        service.rentalGate?.resume()
        service.rentalGate = nil
        await staleTask.value
        XCTAssertEqual(model.sharedCount, 3)
        XCTAssertFalse(model.isLoading)
    }

    func testStaleSearchResponseCannotOverwriteNewerQuery() async throws {
        let service = ControlledRentalService()
        let model = MyRentalModel(tenancyId: "tenancy-a", service: service, tokenProvider: { "token" })
        await model.load()
        let oldStarted = expectation(description: "old search started")
        let internetResult = RentalSearchResult(
            id: "item-internet", category: "internet", title: "Wi-Fi", body: "Network",
            sortOrder: 1, matchedField: "title", updatedAt: nil
        )
        let instructionsResult = RentalSearchResult(
            id: "item-instructions", category: "instructions", title: "Oven", body: "Dial",
            sortOrder: 2, matchedField: "title", updatedAt: nil
        )
        service.searchHandler = { query in
            if query == "old" {
                oldStarted.fulfill()
                await withCheckedContinuation { continuation in
                    service.searchGate = continuation
                }
                return [internetResult]
            }
            return [instructionsResult]
        }

        model.query = "old"
        let oldTask = Task { await model.search() }
        await fulfillment(of: [oldStarted], timeout: 2)

        model.query = "new"
        let newTask = Task { await model.search() }
        await newTask.value
        XCTAssertEqual(model.appliedQuery, "new")
        XCTAssertEqual(model.searchIds, Set(["item-instructions"]))

        service.searchGate?.resume()
        service.searchGate = nil
        await oldTask.value
        XCTAssertEqual(model.appliedQuery, "new")
        XCTAssertEqual(model.searchIds, Set(["item-instructions"]))
        XCTAssertFalse(model.isSearching)
    }

    func testStoragePathRejectsTraversalAndAbsolutePaths() {
        XCTAssertTrue(SupabaseAPIClient.isSafeStoragePath("unit/item/file.pdf"))
        XCTAssertFalse(SupabaseAPIClient.isSafeStoragePath("/unit/item/file.pdf"))
        XCTAssertFalse(SupabaseAPIClient.isSafeStoragePath("unit/../item/file.pdf"))
        XCTAssertFalse(SupabaseAPIClient.isSafeStoragePath("unit\\item\\file.pdf"))
    }

    fileprivate static let itemInternet = VisibilityItem(
        id: "item-internet", category: "internet", title: "Wi-Fi", body: "Network",
        sortOrder: 1, archivedAt: nil
    )
    fileprivate static let itemCheckIn = VisibilityItem(
        id: "item-checkin", category: "check_in", title: "Check in", body: "Code",
        sortOrder: 2, archivedAt: nil
    )
    fileprivate static let itemFinancial = VisibilityItem(
        id: "item-financial", category: "financial", title: "Mortgage", body: "Private",
        sortOrder: 3, archivedAt: nil
    )
    fileprivate static let itemPrivate = VisibilityItem(
        id: "item-private", category: "private_note", title: "Note", body: "Private",
        sortOrder: 4, archivedAt: nil
    )

    private static let rentalJSON = """
    {
      "tenancy":{"id":"tenancy-a","role":"tenant","starts_on":"2026-01-01","ends_on":null},
      "property":{"id":"property-a","name":"Rental Home","address_line1":"100 Main St","address_line2":"Unit 2","city":"Austin","state":"TX","postal_code":"78701","country":"US"},
      "unit":{"id":"unit-a","name":"Unit 2","bedrooms":2,"bathrooms":1.5,"square_feet":900},
      "items":[
        {"id":"item-internet","category":"internet","title":"Wi-Fi","body":"Network","sort_order":1,"created_at":null,"updated_at":null,"attachments":[{"id":"att-1","original_name":"wifi.pdf","mime_type":"application/pdf","size_bytes":1200,"created_at":null}]},
        {"id":"item-instructions","category":"instructions","title":"Oven","body":"Turn dial","sort_order":2,"created_at":null,"updated_at":null,"attachments":[]},
        {"id":"item-private","category":"private_note","title":"Secret","body":"Do not render","sort_order":3,"created_at":null,"updated_at":null,"attachments":[]}
      ]
    }
    """
}

final class RentalAttachmentAccessAPITests: XCTestCase {
    func testEmptyAttachmentAccessArrayIsDenied() async throws {
        AttachmentCaptureURLProtocol.responseData = Data("[]".utf8)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AttachmentCaptureURLProtocol.self]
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
        do {
            _ = try await client.getAttachmentAccess(attachmentId: "attachment-1", accessToken: "token")
            XCTFail("Empty access rows must deny download")
        } catch let error as RentalServiceError {
            XCTAssertEqual(error, .notShared)
        }
        let request = try XCTUnwrap(AttachmentCaptureURLProtocol.request)
        XCTAssertEqual(request.url?.path, "/rest/v1/rpc/get_attachment_access")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
        let body = try XCTUnwrap(AttachmentCaptureURLProtocol.requestBody)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["p_attachment_id"] as? String, "attachment-1")
    }
}

private final class AttachmentCaptureURLProtocol: URLProtocol {
    static var request: URLRequest?
    static var requestBody: Data?
    static var responseData = Data()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.request = request
        if let body = request.httpBody {
            Self.requestBody = body
        } else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data()
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
                let count = stream.read(buffer, maxLength: 4096)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            Self.requestBody = data
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.responseData)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
private final class MockVisibilityService: ProfileVisibilityDataServicing {
    var tenancies = [VisibilityTenancy(
        id: "tenancy-a", propertyId: "property-a", unitId: "unit-a", status: "active", startsOn: "2026-01-01", endsOn: nil
    )]
    var members = [
        VisibilityMember(id: "member-a", tenancyId: "tenancy-a", role: "tenant", joinedAt: nil),
        VisibilityMember(id: "member-b", tenancyId: "tenancy-a", role: "co_tenant", joinedAt: nil)
    ]
    var items = [
        ProfileVisibilityAndRentalTests.itemInternet,
        ProfileVisibilityAndRentalTests.itemCheckIn,
        ProfileVisibilityAndRentalTests.itemFinancial,
        ProfileVisibilityAndRentalTests.itemPrivate
    ]
    var grants = [ProfileItemGrant(
        id: "grant-internet", profileItemId: "item-internet", tenancyId: "tenancy-a",
        memberId: nil, revokedAt: nil
    )]
    var setItemCalls = 0
    var bulkCalls = 0
    var grantLoadCalls = 0
    var lastMemberId: String?
    var lastMode: ProfileGrantMode?

    func loadVisibilityTenancies(propertyId: String, unitId: String?, accessToken: String) async throws -> [VisibilityTenancy] { tenancies }
    func loadActiveMembers(tenancyId: String, accessToken: String) async throws -> [VisibilityMember] {
        members.filter { $0.tenancyId == tenancyId }
    }
    func loadVisibilityItems(propertyId: String, unitId: String?, accessToken: String) async throws -> [VisibilityItem] { items }
    func loadGrants(propertyId: String, unitId: String?, tenancyId: String, accessToken: String) async throws -> [ProfileItemGrant] {
        grantLoadCalls += 1
        return grants.filter { $0.tenancyId == tenancyId }
    }
    func setItemGrant(item: VisibilityItem, tenancyId: String, enabled: Bool, memberId: String?, accessToken: String) async throws -> ProfileItemGrant {
        setItemCalls += 1
        lastMemberId = memberId
        let id = memberId.map { "grant-\(item.id)-\($0)" } ?? "grant-\(item.id)"
        let grant = ProfileItemGrant(
            id: id, profileItemId: item.id, tenancyId: tenancyId, memberId: memberId,
            revokedAt: enabled ? nil : "2026-12-07T00:00:00Z"
        )
        if let index = grants.firstIndex(where: { $0.profileItemId == item.id && $0.memberId == memberId }) {
            grants[index] = grant
        } else {
            grants.append(grant)
        }
        return grant
    }
    func setUnitGrants(propertyId: String, unitId: String?, tenancyId: String, mode: ProfileGrantMode, accessToken: String) async throws -> Int {
        bulkCalls += 1
        lastMode = mode
        return 2
    }
}

@MainActor
private final class ControlledRentalService: MyRentalDataServicing {
    private let base = MockRentalService()
    var rentalCalls = 0
    var searchCalls = 0
    var rentalHandler: ((Int) async throws -> RentalDetails)?
    var searchHandler: ((String) async throws -> [RentalSearchResult])?
    var rentalGate: CheckedContinuation<Void, Never>?
    var searchGate: CheckedContinuation<Void, Never>?

    func getMyRental(tenancyId: String?, accessToken: String) async throws -> RentalDetails {
        rentalCalls += 1
        if let rentalHandler { return try await rentalHandler(rentalCalls) }
        return try await base.getMyRental(tenancyId: tenancyId, accessToken: accessToken)
    }

    func searchMyRentalItems(tenancyId: String, query: String, accessToken: String) async throws -> [RentalSearchResult] {
        searchCalls += 1
        if let searchHandler { return try await searchHandler(query) }
        return try await base.searchMyRentalItems(tenancyId: tenancyId, query: query, accessToken: accessToken)
    }

    func downloadRentalPhoto(photo: RentalPhoto, propertyID: String, unitID: String?, accessToken: String) async throws -> Data {
        try await base.downloadRentalPhoto(photo: photo, propertyID: propertyID, unitID: unitID, accessToken: accessToken)
    }

    func downloadRentalAttachment(attachmentId: String, accessToken: String) async throws -> RentalDownload {
        try await base.downloadRentalAttachment(attachmentId: attachmentId, accessToken: accessToken)
    }
}

@MainActor
private final class MockRentalService: MyRentalDataServicing {
    var rental = try! JSONDecoder().decode(RentalDetails.self, from: Data("""
    {"tenancy":{"id":"tenancy-a","role":"tenant","starts_on":null,"ends_on":null},"property":{"id":"property-a","name":"Rental Home","address_line1":"100 Main","address_line2":null,"city":"Austin","state":"TX","postal_code":"78701","country":"US"},"unit":{"id":"unit-a","name":"Unit 2","bedrooms":2,"bathrooms":1,"square_feet":900},"items":[{"id":"item-internet","category":"internet","title":"Wi-Fi","body":"Network","sort_order":1,"created_at":null,"updated_at":null,"attachments":[{"id":"att-1","original_name":"wifi.pdf","mime_type":"application/pdf","size_bytes":1200,"created_at":null}]},{"id":"item-instructions","category":"instructions","title":"Oven","body":"Dial","sort_order":2,"created_at":null,"updated_at":null,"attachments":[]}]}
    """.utf8))
    var searchResults: [RentalSearchResult]?
    var downloadError: RentalServiceError?
    var downloadCalls = 0

    func getMyRental(tenancyId: String?, accessToken: String) async throws -> RentalDetails { rental }
    func searchMyRentalItems(tenancyId: String, query: String, accessToken: String) async throws -> [RentalSearchResult] {
        if let searchResults { return searchResults }
        return [RentalSearchResult(
            id: "item-internet", category: "internet", title: "Wi-Fi", body: "Network",
            sortOrder: 1, matchedField: "title", updatedAt: nil
        )]
    }
    func downloadRentalPhoto(photo: RentalPhoto, propertyID: String, unitID: String?, accessToken: String) async throws -> Data {
        Data()
    }

    func downloadRentalAttachment(attachmentId: String, accessToken: String) async throws -> RentalDownload {
        downloadCalls += 1
        if let downloadError { throw downloadError }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("pdf".utf8).write(to: url)
        return RentalDownload(url: url, originalName: "wifi.pdf", mimeType: "application/pdf")
    }
}
