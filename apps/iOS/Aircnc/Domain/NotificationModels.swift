import Foundation

enum NotificationCategory: String, Codable, CaseIterable, Identifiable {
    case message
    case maintenance
    case invitation
    case system

    var id: String { rawValue }

    var titleKey: CopyKey {
        switch self {
        case .message: .notificationTitleMessage
        case .maintenance: .notificationTitleMaintenance
        case .invitation: .notificationTitleInvitation
        case .system: .notificationTitleSystem
        }
    }

    var preferenceKey: CopyKey {
        switch self {
        case .message: .notificationPreferencesCategoryMessage
        case .maintenance: .notificationPreferencesCategoryMaintenance
        case .invitation: .notificationPreferencesCategoryInvitation
        case .system: .notificationPreferencesCategorySystem
        }
    }

    var icon: String {
        switch self {
        case .message: "message.fill"
        case .maintenance: "wrench.and.screwdriver.fill"
        case .invitation: "envelope.open.fill"
        case .system: "bell.fill"
        }
    }
}

enum NotificationChannel: String, Codable, CaseIterable, Identifiable {
    case push
    case email

    var id: String { rawValue }

    var titleKey: CopyKey {
        switch self {
        case .push: .notificationPreferencesChannelPush
        case .email: .notificationPreferencesChannelEmail
        }
    }
}

/// The client keeps JSON parameters only for a narrowly validated reference.
/// They are never rendered generically, logged, or interpreted as HTML/links.
enum NotificationJSONValue: Codable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: NotificationJSONValue])
    case array([NotificationJSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode([String: NotificationJSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([NotificationJSONValue].self) {
            self = .array(value)
        } else {
            self = .null
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }
}

struct AppNotification: Codable, Equatable, Identifiable {
    let id: String
    let category: String
    let kind: String
    let titleKey: String
    let bodyKey: String
    let bodyParams: [String: NotificationJSONValue]
    let resourceType: String
    let resourceID: String?
    let propertyID: String?
    let tenancyID: String?
    let unitID: String?
    let readAt: Date?
    let createdAt: Date
    let canOpen: Bool

    enum CodingKeys: String, CodingKey {
        case id, category, kind, titleKey = "title_key", bodyKey = "body_key"
        case bodyParams = "body_params", resourceType = "resource_type"
        case resourceID = "resource_id", propertyID = "property_id"
        case tenancyID = "tenancy_id", unitID = "unit_id"
        case readAt = "read_at", createdAt = "created_at", canOpen = "can_open"
    }

    init(
        id: String,
        category: String,
        kind: String,
        titleKey: String,
        bodyKey: String,
        bodyParams: [String: NotificationJSONValue] = [:],
        resourceType: String,
        resourceID: String? = nil,
        propertyID: String? = nil,
        tenancyID: String? = nil,
        unitID: String? = nil,
        readAt: Date? = nil,
        createdAt: Date,
        canOpen: Bool = false
    ) {
        self.id = id
        self.category = category
        self.kind = kind
        self.titleKey = titleKey
        self.bodyKey = bodyKey
        self.bodyParams = bodyParams
        self.resourceType = resourceType
        self.resourceID = resourceID
        self.propertyID = propertyID
        self.tenancyID = tenancyID
        self.unitID = unitID
        self.readAt = readAt
        self.createdAt = createdAt
        self.canOpen = canOpen
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        category = try container.decode(String.self, forKey: .category)
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? ""
        titleKey = try container.decodeIfPresent(String.self, forKey: .titleKey) ?? ""
        bodyKey = try container.decodeIfPresent(String.self, forKey: .bodyKey) ?? ""
        bodyParams = try container.decodeIfPresent([String: NotificationJSONValue].self, forKey: .bodyParams) ?? [:]
        resourceType = try container.decodeIfPresent(String.self, forKey: .resourceType) ?? ""
        resourceID = try container.decodeIfPresent(String.self, forKey: .resourceID)
        propertyID = try container.decodeIfPresent(String.self, forKey: .propertyID)
        tenancyID = try container.decodeIfPresent(String.self, forKey: .tenancyID)
        unitID = try container.decodeIfPresent(String.self, forKey: .unitID)
        readAt = try NotificationDate.decodeIfPresent(container: container, forKey: .readAt)
        createdAt = try NotificationDate.decodeRequired(container: container, forKey: .createdAt)
        canOpen = try container.decodeIfPresent(Bool.self, forKey: .canOpen) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(category, forKey: .category)
        try container.encode(kind, forKey: .kind)
        try container.encode(titleKey, forKey: .titleKey)
        try container.encode(bodyKey, forKey: .bodyKey)
        try container.encode(bodyParams, forKey: .bodyParams)
        try container.encode(resourceType, forKey: .resourceType)
        try container.encodeIfPresent(resourceID, forKey: .resourceID)
        try container.encodeIfPresent(propertyID, forKey: .propertyID)
        try container.encodeIfPresent(tenancyID, forKey: .tenancyID)
        try container.encodeIfPresent(unitID, forKey: .unitID)
        try container.encodeIfPresent(readAt.map(NotificationDate.string), forKey: .readAt)
        try container.encode(NotificationDate.string(createdAt), forKey: .createdAt)
        try container.encode(canOpen, forKey: .canOpen)
    }

    var categoryValue: NotificationCategory {
        NotificationCategory(rawValue: category) ?? .system
    }

    var isUnread: Bool { readAt == nil }

    /// Only the server-generated MR reference format is accepted. Arbitrary
    /// body_params values never reach a Text view.
    var safeMaintenanceReference: String? {
        guard let value = bodyParams["reference"]?.stringValue else { return nil }
        let range = value.range(of: #"^MR-[0-9]{1,12}$"#, options: .regularExpression)
        return range == nil ? nil : value
    }
}

struct NotificationUnreadCount: Codable, Equatable {
    let count: Int

    enum CodingKeys: String, CodingKey {
        case count = "unread_count"
    }

    init(count: Int) {
        self.count = count
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try? container.decode(Int.self, forKey: .count) {
            count = value
        } else if let raw = try? container.decode(String.self, forKey: .count),
                  let value = Int(raw) {
            count = value
        } else if let value = try? container.decode(Int64.self, forKey: .count) {
            count = Int(value)
        } else {
            throw NotificationServiceError.invalidResponse
        }
    }
}

struct NotificationPreference: Codable, Equatable, Identifiable {
    let category: NotificationCategory
    let channel: NotificationChannel
    var enabled: Bool

    var id: String { "\(category.rawValue).\(channel.rawValue)" }
}

enum NotificationServiceError: Error, Equatable {
    case configuration
    case network
    case unauthorized
    case forbidden
    case notAccessible
    case rateLimited
    case invalidResponse
    case invalidInput
    case server
    case cancelled

    init(_ error: Error) {
        if let notification = error as? NotificationServiceError {
            self = notification
            return
        }
        guard let aircnc = error as? AircncError else {
            self = .server
            return
        }
        switch aircnc.kind {
        case .configuration: self = .configuration
        case .network, .unavailable: self = .network
        case .invalidCredentials, .missingSession: self = .unauthorized
        case .forbidden: self = .forbidden
        case .rateLimited: self = .rateLimited
        case .cancelled: self = .cancelled
        case .invalidEmail, .invalidCode, .server: self = .server
        }
    }
}

enum NotificationDate {
    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plain = ISO8601DateFormatter()

    static func parse(_ value: String) -> Date? {
        fractional.date(from: value) ?? plain.date(from: value)
    }

    static func string(_ date: Date) -> String {
        fractional.string(from: date)
    }

    static func decodeRequired<Key: CodingKey>(
        container: KeyedDecodingContainer<Key>,
        forKey key: Key
    ) throws -> Date {
        let raw = try container.decode(String.self, forKey: key)
        guard let date = parse(raw) else { throw NotificationServiceError.invalidResponse }
        return date
    }

    static func decodeIfPresent<Key: CodingKey>(
        container: KeyedDecodingContainer<Key>,
        forKey key: Key
    ) throws -> Date? {
        guard let raw = try container.decodeIfPresent(String.self, forKey: key) else { return nil }
        if raw.isEmpty { return nil }
        guard let date = parse(raw) else { throw NotificationServiceError.invalidResponse }
        return date
    }
}

enum NotificationPayload {
    static func rows<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> [Value] {
        let decoder = JSONDecoder()
        let trimmed = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "null" { return [] }
        if let rows = try? decoder.decode([Value].self, from: data) { return rows }
        if let wrapped = try? decoder.decode([[Value]].self, from: data) {
            return wrapped.flatMap { $0 }
        }
        if let row = try? decoder.decode(Value.self, from: data) { return [row] }
        throw NotificationServiceError.invalidResponse
    }

    static func first<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value? {
        try rows(type, from: data).first
    }
}
