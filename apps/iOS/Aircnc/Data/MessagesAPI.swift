import Foundation

protocol MessagesDataServicing {
    func listConversations(accessToken: String) async throws -> [MessageConversation]
    func getMessages(
        tenancyId: String,
        beforeSeq: Int?,
        limit: Int,
        accessToken: String
    ) async throws -> MessagePage
    func sendMessage(
        tenancyId: String,
        clientMessageId: String,
        body: String,
        storagePath: String?,
        mimeType: String?,
        sizeBytes: Int?,
        accessToken: String
    ) async throws -> SentMessage
    func markMessagesRead(tenancyId: String, seq: Int, accessToken: String) async throws -> MessageReadReceipt
    func markMessagesDelivered(tenancyId: String, seq: Int, accessToken: String) async throws -> MessageReadReceipt
    func uploadMessageImage(
        tenancyId: String,
        userId: String,
        image: MessageImagePayload,
        accessToken: String
    ) async throws -> String
    func downloadMessageImage(attachmentId: String, accessToken: String) async throws -> MessageImageDownload
}

private struct MessageRPCRequest: Encodable {
    let tenancyId: String?
    let beforeSeq: Int?
    let limit: Int?
    let clientMessageId: String?
    let body: String?
    let storagePath: String?
    let mimeType: String?
    let sizeBytes: Int?
    let attachmentId: String?
    let seq: Int?

    enum CodingKeys: String, CodingKey {
        case tenancyId = "p_tenancy_id"
        case beforeSeq = "p_before_seq"
        case limit = "p_limit"
        case clientMessageId = "p_client_message_id"
        case body = "p_body"
        case storagePath = "p_storage_path"
        case mimeType = "p_mime_type"
        case sizeBytes = "p_size_bytes"
        case attachmentId = "p_attachment_id"
        case seq = "p_seq"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(tenancyId, forKey: .tenancyId)
        if beforeSeq != nil || limit != nil {
            // The first page must send an explicit JSON null for before_seq.
            try container.encode(beforeSeq, forKey: .beforeSeq)
        }
        try container.encodeIfPresent(limit, forKey: .limit)
        try container.encodeIfPresent(clientMessageId, forKey: .clientMessageId)
        try container.encodeIfPresent(body, forKey: .body)
        if storagePath != nil || mimeType != nil || sizeBytes != nil {
            try container.encode(storagePath, forKey: .storagePath)
            try container.encode(mimeType, forKey: .mimeType)
            try container.encode(sizeBytes, forKey: .sizeBytes)
        }
        try container.encodeIfPresent(attachmentId, forKey: .attachmentId)
        try container.encodeIfPresent(seq, forKey: .seq)
    }
}

extension SupabaseAPIClient: MessagesDataServicing {
    func listConversations(accessToken: String) async throws -> [MessageConversation] {
        let data = try await sendMessageRPC(
            name: "list_message_conversations",
            body: EmptyRequest(),
            accessToken: accessToken
        )
        return try MessagePayload.decodeArray(MessageConversation.self, from: data)
    }

    func getMessages(
        tenancyId: String,
        beforeSeq: Int?,
        limit: Int,
        accessToken: String
    ) async throws -> MessagePage {
        guard Self.isSafeIdentifier(tenancyId), (1...100).contains(limit) else {
            throw MessageServiceError.invalidResponse
        }
        let data = try await sendMessageRPC(
            name: "get_messages",
            body: MessageRPCRequest(
                tenancyId: tenancyId,
                beforeSeq: beforeSeq,
                limit: limit,
                clientMessageId: nil,
                body: nil,
                storagePath: nil,
                mimeType: nil,
                sizeBytes: nil,
                attachmentId: nil,
                seq: nil
            ),
            accessToken: accessToken
        )
        let page = try MessagePayload.decodeObject(MessagePage.self, from: data)
        guard page.messages.allSatisfy({ $0.tenancyId == tenancyId }) else {
            throw MessageServiceError.scope
        }
        return page
    }

    func sendMessage(
        tenancyId: String,
        clientMessageId: String,
        body: String,
        storagePath: String?,
        mimeType: String?,
        sizeBytes: Int?,
        accessToken: String
    ) async throws -> SentMessage {
        guard Self.isSafeIdentifier(tenancyId),
              UUID(uuidString: clientMessageId) != nil,
              body.count <= 4000,
              !body.isEmpty || storagePath != nil else {
            throw MessageServiceError.invalidResponse
        }
        if let storagePath {
            guard SupabaseAPIClient.isSafeStoragePath(storagePath),
                  ["image/jpeg", "image/png", "image/webp"].contains(mimeType ?? ""),
                  let sizeBytes, (1...MessageImagePayload.maximumBytes).contains(sizeBytes) else {
                throw MessageServiceError.invalidImage
            }
        }
        let data = try await sendMessageRPC(
            name: "send_message",
            body: MessageRPCRequest(
                tenancyId: tenancyId,
                beforeSeq: nil,
                limit: nil,
                clientMessageId: clientMessageId,
                body: body,
                storagePath: storagePath,
                mimeType: mimeType,
                sizeBytes: sizeBytes,
                attachmentId: nil,
                seq: nil
            ),
            accessToken: accessToken
        )
        let sent = try MessagePayload.decodeObject(SentMessage.self, from: data)
        if let returnedId = sent.clientMessageId, returnedId != clientMessageId {
            throw MessageServiceError.invalidResponse
        }
        return sent
    }

    func markMessagesRead(tenancyId: String, seq: Int, accessToken: String) async throws -> MessageReadReceipt {
        try await updateReadState(name: "mark_messages_read", tenancyId: tenancyId, seq: seq, accessToken: accessToken)
    }

    func markMessagesDelivered(tenancyId: String, seq: Int, accessToken: String) async throws -> MessageReadReceipt {
        try await updateReadState(name: "mark_messages_delivered", tenancyId: tenancyId, seq: seq, accessToken: accessToken)
    }

    private func updateReadState(
        name: String,
        tenancyId: String,
        seq: Int,
        accessToken: String
    ) async throws -> MessageReadReceipt {
        guard Self.isSafeIdentifier(tenancyId), seq >= 0 else {
            throw MessageServiceError.invalidResponse
        }
        let data = try await sendMessageRPC(
            name: name,
            body: MessageRPCRequest(
                tenancyId: tenancyId,
                beforeSeq: nil,
                limit: nil,
                clientMessageId: nil,
                body: nil,
                storagePath: nil,
                mimeType: nil,
                sizeBytes: nil,
                attachmentId: nil,
                seq: seq
            ),
            accessToken: accessToken
        )
        return try MessagePayload.decodeObject(MessageReadReceipt.self, from: data)
    }

    func uploadMessageImage(
        tenancyId: String,
        userId: String,
        image: MessageImagePayload,
        accessToken: String
    ) async throws -> String {
        guard Self.isSafeIdentifier(tenancyId), Self.isSafeIdentifier(userId) else {
            throw MessageServiceError.scope
        }
        let fileName = "\(UUID().uuidString.lowercased()).\(image.fileExtension)"
        let storagePath = "\(tenancyId)/\(userId)/\(fileName)"
        let url = try SupabaseEndpoint.url(
            base: config.url,
            path: "storage/v1/object/message-files/\(storagePath)"
        )
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(image.mimeType, forHTTPHeaderField: "Content-Type")
        request.setValue("false", forHTTPHeaderField: "x-upsert")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")

        do {
            let (_, response) = try await session.upload(for: request, from: image.data)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw MessageServiceError(Self.messageHTTPError(response))
            }
            return storagePath
        } catch let error as MessageServiceError {
            throw error
        } catch is CancellationError {
            throw MessageServiceError.server
        } catch {
            throw MessageServiceError(error)
        }
    }

    func downloadMessageImage(attachmentId: String, accessToken: String) async throws -> MessageImageDownload {
        guard Self.isSafeIdentifier(attachmentId) else { throw MessageServiceError.notAccessible }
        let accessData = try await sendMessageRPC(
            name: "get_message_attachment_access",
            body: MessageRPCRequest(
                tenancyId: nil,
                beforeSeq: nil,
                limit: nil,
                clientMessageId: nil,
                body: nil,
                storagePath: nil,
                mimeType: nil,
                sizeBytes: nil,
                attachmentId: attachmentId,
                seq: nil
            ),
            accessToken: accessToken
        )
        let rows = try MessagePayload.decodeArray(MessageAttachmentAccess.self, from: accessData)
        guard let access = rows.first else { throw MessageServiceError.notAccessible }
        guard !access.storagePath.isEmpty,
              SupabaseAPIClient.isSafeStoragePath(access.storagePath) else {
            throw MessageServiceError.invalidResponse
        }

        let encodedPath = access.storagePath
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { component in
                String(component).addingPercentEncoding(
                    withAllowedCharacters: Self.messagePathComponentAllowed
                ) ?? ""
            }
            .joined(separator: "/")
        let url = try SupabaseEndpoint.url(
            base: config.url,
            path: "storage/v1/object/authenticated/message-files/\(encodedPath)"
        )
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("no-store, no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")

        let temporaryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aircnc-message-\(UUID().uuidString)")
            .appendingPathExtension(Self.messageImageExtension(access.mimeType))
        do {
            let (sourceURL, response) = try await messageMediaSession.download(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw Self.messageHTTPError(response)
            }
            try FileManager.default.moveItem(at: sourceURL, to: temporaryURL)
            return MessageImageDownload(url: temporaryURL, mimeType: access.mimeType)
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw MessageServiceError(error)
        }
    }

    private static let messagePathComponentAllowed: CharacterSet = {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        return allowed
    }()

    static func isSafeIdentifier(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 128 &&
            value.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil &&
            value != "." && value != ".."
    }

    private static func messageImageExtension(_ mimeType: String?) -> String {
        switch mimeType?.lowercased() {
        case "image/png": "png"
        case "image/webp": "webp"
        default: "jpg"
        }
    }

    private static func messageHTTPError(_ response: URLResponse) -> MessageServiceError {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { return .unauthorized }
        if status == 403 || status == 404 { return .notAccessible }
        if status == 413 || status == 415 || status == 400 { return .invalidImage }
        if status == 429 { return .server }
        return .network
    }

    private func sendMessageRPC<Body: Encodable>(
        name: String,
        body: Body,
        accessToken: String
    ) async throws -> Data {
        do {
            return try await send(
                path: "rest/v1/rpc/\(name)",
                method: "POST",
                body: body,
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
        } catch let error as MessageServiceError {
            throw error
        } catch {
            throw MessageServiceError(error)
        }
    }
}
