import Foundation

struct MessageTenancy: Codable, Equatable {
    let id: String
    let propertyId: String
    let unitId: String?
    let status: String

    enum CodingKeys: String, CodingKey {
        case id
        case propertyId = "property_id"
        case unitId = "unit_id"
        case status
    }

    init(id: String, propertyId: String, unitId: String?, status: String) {
        self.id = id
        self.propertyId = propertyId
        self.unitId = unitId?.nilIfEmpty
        self.status = status
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        propertyId = try container.decode(String.self, forKey: .propertyId)
        unitId = try container.decodeIfPresent(String.self, forKey: .unitId)?.nilIfEmpty
        status = try container.decode(String.self, forKey: .status)
    }

    var isActive: Bool { status == "active" }
}

struct MessageProperty: Codable, Equatable {
    let id: String
    let name: String
}

struct MessageUnit: Codable, Equatable {
    let id: String
    let name: String
}

struct MessageLastMessage: Codable, Equatable {
    let id: String
    let body: String
    let senderId: String
    let kind: String
    let eventCode: String?
    let createdAt: String
    let hasImage: Bool

    enum CodingKeys: String, CodingKey {
        case id, body, kind
        case senderId = "sender_id"
        case eventCode = "event_code"
        case createdAt = "created_at"
        case hasImage = "has_image"
    }

    var isSystem: Bool { kind == "system" }
}

struct MessageConversation: Codable, Equatable, Identifiable {
    let tenancy: MessageTenancy
    let property: MessageProperty
    let unit: MessageUnit?
    let viewerRole: String
    let memberId: String?
    let lastMessage: MessageLastMessage?
    let unreadCount: Int
    let lastReadSeq: Int
    let lastDeliveredSeq: Int

    enum CodingKeys: String, CodingKey {
        case tenancy, property, unit
        case viewerRole = "viewer_role"
        case memberId = "member_id"
        case lastMessage = "last_message"
        case unreadCount = "unread_count"
        case lastReadSeq = "last_read_seq"
        case lastDeliveredSeq = "last_delivered_seq"
    }

    var id: String { tenancy.id }

    func markingRead(seq: Int) -> MessageConversation {
        MessageConversation(
            tenancy: tenancy,
            property: property,
            unit: unit,
            viewerRole: viewerRole,
            memberId: memberId,
            lastMessage: lastMessage,
            unreadCount: 0,
            lastReadSeq: max(lastReadSeq, seq),
            lastDeliveredSeq: lastDeliveredSeq
        )
    }

    var isActive: Bool { tenancy.isActive }
    var isLandlord: Bool { viewerRole == "landlord" }

    var scopeDisplayName: String { unit?.name.nilIfEmpty ?? property.name }

    func belongs(toPropertyID propertyID: String?, unitID: String?) -> Bool {
        if let propertyID = propertyID?.nilIfEmpty,
           tenancy.propertyId != propertyID || property.id != propertyID {
            return false
        }
        if let unitID = unitID?.nilIfEmpty {
            return tenancy.unitId == unitID && unit?.id == unitID
        }
        return true
    }
}

struct MessageImageAttachment: Codable, Equatable, Identifiable {
    let id: String
    let mimeType: String
    let sizeBytes: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
    }
}

struct MessageReceiptSummary: Codable, Equatable {
    let recipientCount: Int
    let deliveredCount: Int
    let readCount: Int

    enum CodingKeys: String, CodingKey {
        case recipientCount = "recipient_count"
        case deliveredCount = "delivered_count"
        case readCount = "read_count"
    }

    init(recipientCount: Int, deliveredCount: Int, readCount: Int) {
        self.recipientCount = recipientCount
        self.deliveredCount = deliveredCount
        self.readCount = readCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        recipientCount = try container.decodeIfPresent(Int.self, forKey: .recipientCount) ?? 0
        deliveredCount = try container.decodeIfPresent(Int.self, forKey: .deliveredCount) ?? 0
        readCount = try container.decodeIfPresent(Int.self, forKey: .readCount) ?? 0
    }
}

struct ChatMessage: Codable, Equatable, Identifiable {
    let id: String
    let seq: Int
    let tenancyId: String
    let senderId: String
    let senderName: String?
    let body: String
    let kind: String
    let eventCode: String?
    let createdAt: String
    let attachment: MessageImageAttachment?
    let receipt: MessageReceiptSummary?

    enum CodingKeys: String, CodingKey {
        case id, seq, body, kind, attachment, receipt
        case tenancyId = "tenancy_id"
        case senderId = "sender_id"
        case senderName = "sender_name"
        case eventCode = "event_code"
        case createdAt = "created_at"
    }

    init(
        id: String,
        seq: Int,
        tenancyId: String,
        senderId: String,
        senderName: String?,
        body: String,
        kind: String,
        eventCode: String?,
        createdAt: String,
        attachment: MessageImageAttachment?,
        receipt: MessageReceiptSummary? = nil
    ) {
        self.id = id
        self.seq = seq
        self.tenancyId = tenancyId
        self.senderId = senderId
        self.senderName = senderName
        self.body = body
        self.kind = kind
        self.eventCode = eventCode
        self.createdAt = createdAt
        self.attachment = attachment
        self.receipt = receipt
    }

    var isSystem: Bool { kind == "system" }
    var hasImage: Bool { attachment != nil }
}

struct MessagePage: Codable, Equatable {
    let messages: [ChatMessage]
    let hasMore: Bool
    let lastReadSeq: Int

    enum CodingKeys: String, CodingKey {
        case messages
        case hasMore = "has_more"
        case lastReadSeq = "last_read_seq"
    }

    init(messages: [ChatMessage], hasMore: Bool, lastReadSeq: Int) {
        self.messages = messages
        self.hasMore = hasMore
        self.lastReadSeq = lastReadSeq
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        messages = try container.decodeIfPresent([ChatMessage].self, forKey: .messages) ?? []
        hasMore = try container.decodeIfPresent(Bool.self, forKey: .hasMore) ?? false
        lastReadSeq = try container.decodeIfPresent(Int.self, forKey: .lastReadSeq) ?? 0
    }
}

struct SentMessage: Codable, Equatable {
    let id: String
    let seq: Int
    let createdAt: String
    let clientMessageId: String?
    let duplicate: Bool
    let attachment: MessageImageAttachment?

    enum CodingKeys: String, CodingKey {
        case id, seq, duplicate, attachment
        case createdAt = "created_at"
        case clientMessageId = "client_message_id"
    }

    init(
        id: String,
        seq: Int,
        createdAt: String,
        clientMessageId: String?,
        duplicate: Bool,
        attachment: MessageImageAttachment? = nil
    ) {
        self.id = id
        self.seq = seq
        self.createdAt = createdAt
        self.clientMessageId = clientMessageId
        self.duplicate = duplicate
        self.attachment = attachment
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        seq = try container.decodeIfPresent(Int.self, forKey: .seq) ?? 0
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        clientMessageId = try container.decodeIfPresent(String.self, forKey: .clientMessageId)
        duplicate = try container.decodeIfPresent(Bool.self, forKey: .duplicate) ?? false
        attachment = try container.decodeIfPresent(MessageImageAttachment.self, forKey: .attachment)
    }
}

struct MessageReadReceipt: Codable, Equatable {
    let lastReadSeq: Int
    let lastDeliveredSeq: Int

    enum CodingKeys: String, CodingKey {
        case lastReadSeq = "last_read_seq"
        case lastDeliveredSeq = "last_delivered_seq"
    }

    init(lastReadSeq: Int, lastDeliveredSeq: Int = 0) {
        self.lastReadSeq = lastReadSeq
        self.lastDeliveredSeq = lastDeliveredSeq
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lastReadSeq = try container.decodeIfPresent(Int.self, forKey: .lastReadSeq) ?? 0
        lastDeliveredSeq = try container.decodeIfPresent(Int.self, forKey: .lastDeliveredSeq) ?? 0
    }
}

struct MessageAttachmentAccess: Codable, Equatable {
    let storagePath: String
    let mimeType: String?
    let sizeBytes: Int?

    enum CodingKeys: String, CodingKey {
        case storagePath = "storage_path"
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
    }
}

struct MessageImageDownload: Equatable {
    let url: URL
    let mimeType: String?
}

enum MessageServiceError: Error, Equatable {
    case configuration
    case network
    case unauthorized
    case forbidden
    case server
    case scope
    case invalidResponse
    case invalidImage
    case notAccessible
    case readOnly

    init(_ error: Error) {
        if let message = error as? MessageServiceError {
            self = message
            return
        }
        if let rental = error as? RentalServiceError {
            switch rental {
            case .configuration: self = .configuration
            case .network: self = .network
            case .unauthorized: self = .unauthorized
            case .forbidden: self = .forbidden
            case .notShared: self = .notAccessible
            case .invalidQuery, .invalidResponse: self = .invalidResponse
            case .scope: self = .scope
            case .server: self = .server
            }
            return
        }
        guard let aircnc = error as? AircncError else {
            self = .server
            return
        }
        switch aircnc.kind {
        case .configuration: self = .configuration
        case .network: self = .network
        case .forbidden: self = .forbidden
        case .invalidCredentials, .missingSession: self = .unauthorized
        case .cancelled: self = .server
        default: self = .server
        }
    }
}

enum MessagePayload {
    /// PostgREST normally returns an RPC array directly. Some deployments wrap
    /// a SETOF JSON result as `[[row, ...]]`; accept both without flattening
    /// unrelated object graphs.
    static func decodeArray<Value: Decodable>(_ type: Value.Type = Value.self, from data: Data) throws -> [Value] {
        let decoder = JSONDecoder()
        let trimmed = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "null" || trimmed.isEmpty { return [] }
        if let rows = try? decoder.decode([Value].self, from: data) { return rows }
        if let wrapped = try? decoder.decode([[Value]].self, from: data) {
            return wrapped.flatMap { $0 }
        }
        if let row = try? decoder.decode(Value.self, from: data) { return [row] }
        throw MessageServiceError.invalidResponse
    }

    static func decodeObject<Value: Decodable>(_ type: Value.Type = Value.self, from data: Data) throws -> Value {
        let decoder = JSONDecoder()
        if let value = try? decoder.decode(Value.self, from: data) { return value }
        if let rows = try? decoder.decode([Value].self, from: data), let first = rows.first {
            return first
        }
        if let wrapped = try? decoder.decode([[Value]].self, from: data), let first = wrapped.first?.first {
            return first
        }
        throw MessageServiceError.invalidResponse
    }
}

enum MessageCopy {
    static func systemKey(eventCode: String?) -> CopyKey {
        eventCode == "tenancy.ended" ? .messagesSystemTenancyEnded : .messagesSystemMemberRemoved
    }

    static func lastMessageKey(_ message: MessageLastMessage?) -> CopyKey? {
        guard let message else { return .messagesEmptyThreadTitle }
        if message.isSystem { return systemKey(eventCode: message.eventCode) }
        if !message.body.isEmpty { return nil }
        return message.hasImage ? .messagesImage : .messagesEmptyThreadTitle
    }
}

struct MessageImagePayload: Equatable {
    let data: Data
    let mimeType: String

    static let maximumBytes = 10 * 1024 * 1024

    init?(data: Data) {
        guard (1...Self.maximumBytes).contains(data.count) else { return nil }
        guard let mime = Self.detectMIME(data) else { return nil }
        self.data = data
        self.mimeType = mime
    }

    var fileExtension: String {
        switch mimeType {
        case "image/png": "png"
        case "image/webp": "webp"
        default: "jpg"
        }
    }

    private static func detectMIME(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(16))
        if bytes.count >= 3, bytes[0] == 0xff, bytes[1] == 0xd8, bytes[2] == 0xff {
            return "image/jpeg"
        }
        if bytes.count >= 8,
           bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4e, bytes[3] == 0x47,
           bytes[4] == 0x0d, bytes[5] == 0x0a, bytes[6] == 0x1a, bytes[7] == 0x0a {
            return "image/png"
        }
        if bytes.count >= 12,
           String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF",
           String(bytes: bytes[8..<12], encoding: .ascii) == "WEBP" {
            return "image/webp"
        }
        return nil
    }
}
