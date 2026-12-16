import XCTest
@testable import Aircnc

final class PropertyDeletionAPITests: XCTestCase {
    override func setUp() {
        super.setUp()
        PropertyDeleteHTTPStub.reset()
    }

    override func tearDown() {
        PropertyDeleteHTTPStub.reset()
        super.tearDown()
    }

    func testDeletePropertyRPCUsesExpectedParameterAndDecodesObject() async throws {
        let id = "11111111-1111-4111-8111-111111111111"
        PropertyDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"deleted":true,"property_id":"11111111-1111-4111-8111-111111111111"}"#.utf8))
        }
        let client = try makeClient()

        let result = try await client.deleteProperty(id: id, accessToken: "token")

        XCTAssertTrue(result.deleted)
        let request = try XCTUnwrap(PropertyDeleteHTTPStub.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/rest/v1/rpc/delete_property_safely")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
        let body = try decodedBody(request)
        XCTAssertEqual(body["p_property_id"] as? String, id)
    }

    func testDeleteUnitRPCSendsExpectedPropertyScope() async throws {
        let unit = "11111111-1111-4111-8111-111111111111"
        let property = "22222222-2222-4222-8222-222222222222"
        PropertyDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"[{"deleted":false,"reason":"last_unit"}]"#.utf8))
        }
        let client = try makeClient()

        let result = try await client.deleteUnit(id: unit, propertyId: property, accessToken: "token")

        XCTAssertFalse(result.deleted)
        XCTAssertEqual(result.reason, "last_unit")
        let request = try XCTUnwrap(PropertyDeleteHTTPStub.requests.first)
        XCTAssertEqual(request.url?.path, "/rest/v1/rpc/delete_unit_safely")
        let body = try decodedBody(request)
        XCTAssertEqual(body["p_unit_id"] as? String, unit)
        XCTAssertEqual(body["p_expected_property_id"] as? String, property)
    }

    func testSuccessfulDeleteMustReturnExactTargetIdentity() async throws {
        let property = "11111111-1111-4111-8111-111111111111"
        let other = "22222222-2222-4222-8222-222222222222"
        PropertyDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"deleted":true,"property_id":"22222222-2222-4222-8222-222222222222"}"#.utf8))
        }
        let client = try makeClient()
        do {
            _ = try await client.deleteProperty(id: property, accessToken: "token")
            XCTFail("Mismatched success identity must not be accepted")
        } catch let error as PropertyWorkbenchError {
            XCTAssertEqual(error, .invalidResponse)
        }

        PropertyDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"deleted":true}"#.utf8))
        }
        do {
            _ = try await client.deleteUnit(id: property, propertyId: other, accessToken: "token")
            XCTFail("Missing deleted unit identity must not be accepted")
        } catch let error as PropertyWorkbenchError {
            XCTAssertEqual(error, .invalidResponse)
        }
    }

    func testInvalidIdentifiersAreRejectedBeforeNetwork() async throws {
        let client = try makeClient()
        do {
            _ = try await client.deleteProperty(id: "not-a-uuid", accessToken: "token")
            XCTFail("Invalid property UUID must be rejected")
        } catch let error as PropertyWorkbenchError {
            XCTAssertEqual(error, .scope)
        }
        do {
            _ = try await client.deleteUnit(id: "11111111-1111-4111-8111-111111111111", propertyId: "bad", accessToken: "token")
            XCTFail("Invalid property scope must be rejected")
        } catch let error as PropertyWorkbenchError {
            XCTAssertEqual(error, .scope)
        }
        XCTAssertTrue(PropertyDeleteHTTPStub.requests.isEmpty)
    }

    func testDeleteItemRequiresExactlyOneScopedRepresentation() async throws {
        let property = "22222222-2222-4222-8222-222222222222"
        let unit = "33333333-3333-4333-8333-333333333333"
        let item = ProfileItemRecord(id: "44444444-4444-4444-8444-444444444444", propertyId: property, unitId: unit, category: "other", title: "Internet", body: "", sortOrder: 0, archivedAt: nil, createdAt: nil, updatedAt: nil)
        PropertyDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("[]".utf8))
        }
        let client = try makeClient()

        do {
            try await client.deleteItem(item, accessToken: "token")
            XCTFail("Empty DELETE response must not report success")
        } catch let error as PropertyWorkbenchError {
            XCTAssertEqual(error, .scope)
        }
        let request = try XCTUnwrap(PropertyDeleteHTTPStub.requests.first)
        XCTAssertEqual(request.httpMethod, "DELETE")
        XCTAssertEqual(request.url?.path, "/rest/v1/profile_items")
        let query = Dictionary(uniqueKeysWithValues: try XCTUnwrap(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems).map { ($0.name, $0.value) })
        XCTAssertEqual(query["id"], "eq.\(item.id)")
        XCTAssertEqual(query["property_id"], "eq.\(property)")
        XCTAssertEqual(query["unit_id"], "eq.\(unit)")
    }

    func testDeleteAttachmentRejectsMismatchedScopeBeforeRequest() async throws {
        let attachment = AttachmentRecord(id: "44444444-4444-4444-8444-444444444444", profileItemId: "item", propertyId: "property", unitId: "unit", storagePath: "unit/file.pdf", originalName: "file.pdf", mimeType: "application/pdf", sizeBytes: 10, readyAt: nil, archivedAt: nil, createdAt: nil)
        let client = try makeClient()
        do {
            try await client.deleteAttachment(attachment, accessToken: "token")
            XCTFail("Non-UUID or mismatched scope must be rejected")
        } catch let error as PropertyWorkbenchError {
            XCTAssertEqual(error, .scope)
        }
        XCTAssertTrue(PropertyDeleteHTTPStub.requests.isEmpty)
    }

    func testExistingPrivateLedgerUsesScopedPatchInsteadOfFullUpsert() async throws {
        let property = "22222222-2222-4222-8222-222222222222"
        let row = #"[{"id":"private-row","property_id":"\#(property)","insurance_provider":"Mutual"}]"#
        PropertyDeleteHTTPStub.handler = { request in
            let body = Data(row.utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let client = try makeClient()
        var draft = PrivatePropertyDraft()
        draft.insuranceProvider = "Mutual"

        _ = try await client.savePrivateDetails(draft, propertyID: property, accessToken: "token")

        let requests = PropertyDeleteHTTPStub.requests
        XCTAssertEqual(requests.map(\.httpMethod), ["GET", "PATCH"])
        let patch = try XCTUnwrap(requests.last)
        let query = Dictionary(uniqueKeysWithValues: try XCTUnwrap(URLComponents(url: patch.url!, resolvingAgainstBaseURL: false)?.queryItems).map { ($0.name, $0.value) })
        XCTAssertEqual(query["property_id"], "eq.\(property)")
        XCTAssertNil(query["id"], "The one-to-one ledger is updated by its property scope")
        let body = try decodedBody(patch)
        XCTAssertEqual(body["insurance_provider"] as? String, "Mutual")
        XCTAssertNil(body["id"], "The write payload must not replace the row identity")
    }

    func testClearedPrivateLedgerOptionalsAreExplicitNullsWhileAnotherValueRemains() async throws {
        let property = "22222222-2222-4222-8222-222222222222"
        let row = #"[{"id":"private-row","property_id":"\#(property)","purchased_on":"2018-03-02","purchase_year":2018,"ownership_type":"trust","ownership_entity":"Old family trust","parcel_apn":"OLD-APN","insurance_provider":"Old insurer","insurance_policy_number":"OLD-POLICY","insurance_coverage_amount":500000,"insurance_renews_on":"2027-01-01","annual_property_tax":9000,"hoa_name":"Old HOA","hoa_amount":300,"hoa_frequency":"monthly","mortgage_lender":"Old lender","mortgage_monthly_amount":2500}]"#
        PropertyDeleteHTTPStub.handler = { request in
            let body = request.httpMethod == "GET"
                ? Data(row.utf8)
                : Data(#"[{"id":"private-row","property_id":"\#(property)","private_note":"Keep the access instructions."}]"#.utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let client = try makeClient()
        // Simulate loading the populated record, then clearing every optional
        // scalar/text field except one valid note so the non-empty constraint
        // still permits this save.
        let records = try JSONDecoder().decode([PropertyPrivateDetailsRecord].self, from: Data(row.utf8))
        var draft = PrivatePropertyDraft(record: records[0])
        draft.purchaseYear = "2019"
        draft.purchasedOn = ""
        draft.ownershipType = nil
        draft.ownershipEntity = ""
        draft.parcelAPN = ""
        draft.insuranceProvider = ""
        draft.insurancePolicyNumber = ""
        draft.insuranceCoverageAmount = ""
        draft.insuranceRenewsOn = ""
        draft.annualPropertyTax = ""
        draft.hoaName = ""
        draft.hoaAmount = ""
        draft.hoaFrequency = nil
        draft.mortgageLender = ""
        draft.mortgageMonthlyAmount = ""
        draft.privateNote = "Keep the access instructions."

        _ = try await client.savePrivateDetails(draft, propertyID: property, accessToken: "token")

        let requests = PropertyDeleteHTTPStub.requests
        XCTAssertEqual(requests.map(\.httpMethod), ["GET", "PATCH"])
        let body = try decodedBody(requests[1])
        for key in [
            "ownership_type", "insurance_coverage_amount", "insurance_renews_on",
            "annual_property_tax", "hoa_amount", "hoa_frequency", "mortgage_monthly_amount"
        ] {
            XCTAssertTrue(body.keys.contains(key), "\(key) must be present so PATCH clears the old value")
            XCTAssertEqual(body[key] as? NSNull, NSNull(), "\(key) must encode null")
        }
        for key in ["ownership_entity", "parcel_apn", "insurance_provider", "insurance_policy_number", "hoa_name", "mortgage_lender"] {
            XCTAssertEqual(body[key] as? String, "", "\(key) must clear its previous text")
        }
        XCTAssertEqual(body["private_note"] as? String, "Keep the access instructions.")
        XCTAssertEqual(body["purchase_year"] as? Int, 2019)
        XCTAssertEqual(body["purchased_on"] as? NSNull, NSNull(), "Changing an exact date to year-only must clear the old date")
    }

    func testPrivateLedgerLoadFailurePreventsAnyPartialWrite() async throws {
        let property = "22222222-2222-4222-8222-222222222222"
        PropertyDeleteHTTPStub.handler = { request in
            let data = request.httpMethod == "GET" ? Data(#"{"message":"read failed"}"#.utf8) : Data("[]".utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: request.httpMethod == "GET" ? 500 : 200, httpVersion: nil, headerFields: nil)!, data)
        }
        let client = try makeClient()
        var draft = PrivatePropertyDraft()
        draft.annualPropertyTax = "1200"

        do {
            _ = try await client.savePrivateDetails(draft, propertyID: property, accessToken: "token")
            XCTFail("A failed existence read must not proceed to write")
        } catch {
            XCTAssertEqual(PropertyDeleteHTTPStub.requests.map(\.httpMethod), ["GET"])
        }
    }

    func testPropertyLevelItemWritesNullAndScopedReadsUseIsNull() async throws {
        let property = "22222222-2222-4222-8222-222222222222"
        let itemID = "44444444-4444-4444-8444-444444444444"
        PropertyDeleteHTTPStub.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if request.httpMethod == "POST" {
                let row = #"[{"id":"\#(itemID)","property_id":"\#(property)","unit_id":null,"category":"other","title":"Roof warranty","body":"","sort_order":0,"archived_at":null,"created_at":null,"updated_at":null}]"#
                return (response, Data(row.utf8))
            }
            return (response, Data("[]".utf8))
        }
        let client = try makeClient()
        var draft = ProfileItemDraft()
        draft.title = "Roof warranty"

        let created = try await client.createItem(propertyId: property, unitId: nil, draft: draft, accessToken: "token")
        XCTAssertNil(created.unitId)
        let writeRequest = try XCTUnwrap(PropertyDeleteHTTPStub.requests.first)
        let body = try decodedBody(writeRequest)
        XCTAssertEqual(body["property_id"] as? String, property)
        XCTAssertTrue(body["unit_id"] is NSNull)

        _ = try await client.loadItems(propertyId: property, unitId: "  ", accessToken: "token")
        _ = try await client.loadAttachments(propertyId: property, unitId: nil, accessToken: "token")
        _ = try await client.loadAudit(propertyId: property, unitId: nil, accessToken: "token")

        for request in PropertyDeleteHTTPStub.requests.dropFirst() {
            let query = Dictionary(uniqueKeysWithValues: try XCTUnwrap(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems).map { ($0.name, $0.value) })
            XCTAssertEqual(query["property_id"], "eq.\(property)")
            XCTAssertEqual(query["unit_id"], "is.null")
        }
    }

    private func decodedBody(_ request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBody ?? request.httpBodyStream.flatMap { stream in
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
            return data
        })
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func makeClient() throws -> SupabaseAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PropertyDeleteHTTPStub.self]
        let session = URLSession(configuration: configuration)
        let config = try PublicSupabaseConfig.read(environment: [
            "AIRCNC_SUPABASE_URL": "https://example.supabase.co",
            "AIRCNC_SUPABASE_ANON_KEY": "public-anon"
        ], infoDictionary: nil, loadBundleResource: false)
        return SupabaseAPIClient(config: config, session: session)
    }
}

private final class PropertyDeleteHTTPStub: URLProtocol {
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
