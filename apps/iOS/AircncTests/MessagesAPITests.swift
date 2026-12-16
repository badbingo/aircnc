import XCTest
@testable import Aircnc

final class MessagesAPITests: XCTestCase {
    override func setUp() {
        super.setUp()
        MessageHTTPStub.reset()
    }

    override func tearDown() {
        MessageHTTPStub.reset()
        super.tearDown()
    }

    func testEmptyAttachmentAccessRowsDenyBeforeAnyStorageRequest() async throws {
        MessageHTTPStub.handler = { request in
            XCTAssertEqual(request.url?.path, "/rest/v1/rpc/get_message_attachment_access")
            return (200, Data("[]".utf8))
        }
        let client = try makeClient()
        do {
            _ = try await client.downloadMessageImage(attachmentId: "attachment-1", accessToken: "jwt")
            XCTFail("Empty access rows must deny attachment download")
        } catch let error as MessageServiceError {
            XCTAssertEqual(error, .notAccessible)
        }
        XCTAssertEqual(MessageHTTPStub.requests.count, 1)
        XCTAssertEqual(MessageHTTPStub.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer jwt")
        let body = try requestJSON(MessageHTTPStub.requests.first)
        XCTAssertEqual(body["p_attachment_id"] as? String, "attachment-1")
    }

    func testRPCPaginationSendAndReadBodiesKeepContract() async throws {
        let sentID = "11111111-1111-4111-8111-111111111111"
        MessageHTTPStub.handler = { request in
            switch request.url?.lastPathComponent {
            case "get_messages":
                return (200, Data("""
                {"messages":[],"has_more":false,"last_read_seq":8}
                """.utf8))
            case "send_message":
                return (200, Data("""
                {"id":"message-9","seq":9,"created_at":"2026-12-07T10:00:00Z","client_message_id":"\(sentID)","duplicate":false}
                """.utf8))
            case "mark_messages_read":
                return (200, Data("{\"last_read_seq\":9,\"last_delivered_seq\":9}".utf8))
            default:
                XCTFail("Unexpected path \(request.url?.path ?? "")")
                return (500, Data())
            }
        }
        let client = try makeClient()
        let page = try await client.getMessages(tenancyId: "tenancy-a", beforeSeq: nil, limit: 40, accessToken: "jwt")
        XCTAssertEqual(page.lastReadSeq, 8)
        _ = try await client.sendMessage(
            tenancyId: "tenancy-a", clientMessageId: sentID, body: "你好 hello",
            storagePath: nil, mimeType: nil, sizeBytes: nil, accessToken: "jwt"
        )
        let receipt = try await client.markMessagesRead(tenancyId: "tenancy-a", seq: 9, accessToken: "jwt")
        XCTAssertEqual(receipt.lastReadSeq, 9)

        let getRequest = try XCTUnwrap(MessageHTTPStub.requests.first { $0.url?.lastPathComponent == "get_messages" })
        let getBody = try requestJSON(getRequest)
        XCTAssertEqual(getBody["p_tenancy_id"] as? String, "tenancy-a")
        XCTAssertEqual(getBody["p_limit"] as? Int, 40)
        XCTAssertTrue(getBody["p_before_seq"] is NSNull)

        let sendRequest = try XCTUnwrap(MessageHTTPStub.requests.first { $0.url?.lastPathComponent == "send_message" })
        let sendBody = try requestJSON(sendRequest)
        XCTAssertEqual(sendBody["p_client_message_id"] as? String, sentID)
        XCTAssertEqual(sendBody["p_body"] as? String, "你好 hello")
        XCTAssertEqual(sendBody["p_tenancy_id"] as? String, "tenancy-a")

        let readRequest = try XCTUnwrap(MessageHTTPStub.requests.first { $0.url?.lastPathComponent == "mark_messages_read" })
        XCTAssertEqual(try requestJSON(readRequest)["p_seq"] as? Int, 9)
    }

    func testImageUploadAndDownloadUseJWTAndAuthenticatedStorageRoute() async throws {
        let png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3])
        MessageHTTPStub.handler = { request in
            if request.url?.path.hasPrefix("/storage/v1/object/message-files/") == true {
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "image/png")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer jwt")
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-upsert"), "false")
                return (200, Data("{}".utf8))
            }
            if request.url?.path == "/rest/v1/rpc/get_message_attachment_access" {
                return (200, Data("""
                [{"storage_path":"tenancy-a/user-a/image.png","mime_type":"image/png","size_bytes":11}]
                """.utf8))
            }
            if request.url?.path == "/storage/v1/object/authenticated/message-files/tenancy-a/user-a/image.png" {
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer jwt")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-store, no-cache")
                return (200, png)
            }
            XCTFail("Unexpected request \(request.httpMethod ?? "") \(request.url?.path ?? "")")
            return (404, Data())
        }
        let client = try makeClient()
        let image = try XCTUnwrap(MessageImagePayload(data: png))
        let path = try await client.uploadMessageImage(
            tenancyId: "tenancy-a", userId: "user-a", image: image, accessToken: "jwt"
        )
        XCTAssertTrue(path.hasPrefix("tenancy-a/user-a/"))
        XCTAssertTrue(path.hasSuffix(".png"))

        let download = try await client.downloadMessageImage(attachmentId: "attachment-1", accessToken: "jwt")
        XCTAssertEqual(try Data(contentsOf: download.url), png)
        try FileManager.default.removeItem(at: download.url)
        let storageGet = try XCTUnwrap(MessageHTTPStub.requests.last { $0.httpMethod == "GET" && $0.url?.path.hasPrefix("/storage/") == true })
        XCTAssertFalse(storageGet.url?.path.contains("/sign/") == true)
        XCTAssertFalse(storageGet.url?.path.contains("/public/") == true)
    }

    private func makeClient() throws -> SupabaseAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MessageHTTPStub.self]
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

private final class MessageHTTPStub: URLProtocol {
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
                url: captured.url!,
                statusCode: status,
                httpVersion: nil,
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
