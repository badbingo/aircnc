import Foundation

protocol NotificationDataServicing {
    func inbox(limit: Int, before: Date?, beforeID: String?, accessToken: String) async throws -> [AppNotification]
    func unreadCount(accessToken: String) async throws -> Int
    func markRead(notificationID: String, accessToken: String) async throws
    func markAllRead(accessToken: String) async throws
    func open(notificationID: String, accessToken: String) async throws -> AppNotification?
    func preferences(accessToken: String) async throws -> [NotificationPreference]
    func setPreference(
        category: NotificationCategory,
        channel: NotificationChannel,
        enabled: Bool,
        accessToken: String
    ) async throws -> NotificationPreference
    func registerPushDevice(token: String, bundleID: String?, accessToken: String) async throws
    func unregisterPushDevice(token: String, accessToken: String) async throws
}

private struct NotificationInboxRequest: Encodable {
    let limit: Int
    let before: Date?
    let beforeID: String?

    enum CodingKeys: String, CodingKey {
        case limit = "p_limit"
        case before = "p_before"
        case beforeID = "p_before_id"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(limit, forKey: .limit)
        try container.encode(before.map(NotificationDate.string), forKey: .before)
        try container.encodeIfPresent(beforeID, forKey: .beforeID)
    }
}

private struct NotificationIDRequest: Encodable {
    let notificationID: String

    enum CodingKeys: String, CodingKey {
        case notificationID = "p_notification_id"
    }
}

private struct NotificationPreferenceRequest: Encodable {
    let category: String
    let channel: String
    let enabled: Bool

    enum CodingKeys: String, CodingKey {
        case category = "p_category"
        case channel = "p_channel"
        case enabled = "p_enabled"
    }
}

private struct PushDeviceRequest: Encodable {
    let token: String
    let platform: String
    let bundleID: String?

    enum CodingKeys: String, CodingKey {
        case token = "p_token"
        case platform = "p_platform"
        case bundleID = "p_bundle_id"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(token, forKey: .token)
        try container.encode(platform, forKey: .platform)
        try container.encodeIfPresent(bundleID, forKey: .bundleID)
    }
}

private struct UnregisterPushDeviceRequest: Encodable {
    let token: String

    enum CodingKeys: String, CodingKey {
        case token = "p_token"
    }
}

private struct NotificationPreferenceRow: Decodable {
    let category: NotificationCategory
    let channel: NotificationChannel
    let enabled: Bool
}

extension SupabaseAPIClient: NotificationDataServicing {
    func inbox(limit: Int, before: Date?, beforeID: String?, accessToken: String) async throws -> [AppNotification] {
        guard (1...100).contains(limit) else { throw NotificationServiceError.invalidInput }
        return try await notificationRPC("get_notification_inbox", body: NotificationInboxRequest(
            limit: limit, before: before, beforeID: beforeID
        ), accessToken: accessToken) { data in
            try NotificationPayload.rows(AppNotification.self, from: data)
        }
    }

    func unreadCount(accessToken: String) async throws -> Int {
        try await notificationRPC("get_notification_unread_count", body: EmptyRequest(), accessToken: accessToken) { data in
            guard let row = try NotificationPayload.first(NotificationUnreadCount.self, from: data) else {
                throw NotificationServiceError.invalidResponse
            }
            return max(0, row.count)
        }
    }

    func markRead(notificationID: String, accessToken: String) async throws {
        try requireUUID(notificationID)
        _ = try await notificationRPC("mark_notification_read", body: NotificationIDRequest(
            notificationID: notificationID
        ), accessToken: accessToken) { data in try Self.decodeVoid(data) }
    }

    func markAllRead(accessToken: String) async throws {
        _ = try await notificationRPC("mark_all_notifications_read", body: EmptyRequest(), accessToken: accessToken) { data in
            try Self.decodeVoid(data)
        }
    }

    func open(notificationID: String, accessToken: String) async throws -> AppNotification? {
        try requireUUID(notificationID)
        return try await notificationRPC("open_notification", body: NotificationIDRequest(
            notificationID: notificationID
        ), accessToken: accessToken) { data in
            try NotificationPayload.first(AppNotification.self, from: data)
        }
    }

    func preferences(accessToken: String) async throws -> [NotificationPreference] {
        try await notificationRPC("get_notification_preferences", body: EmptyRequest(), accessToken: accessToken) { data in
            let rows = try NotificationPayload.rows(NotificationPreferenceRow.self, from: data)
            return rows.map { NotificationPreference(category: $0.category, channel: $0.channel, enabled: $0.enabled) }
        }
    }

    func setPreference(
        category: NotificationCategory,
        channel: NotificationChannel,
        enabled: Bool,
        accessToken: String
    ) async throws -> NotificationPreference {
        try await notificationRPC("set_notification_preference", body: NotificationPreferenceRequest(
            category: category.rawValue, channel: channel.rawValue, enabled: enabled
        ), accessToken: accessToken) { data in
            guard let row = try NotificationPayload.first(NotificationPreferenceRow.self, from: data) else {
                throw NotificationServiceError.invalidResponse
            }
            return NotificationPreference(category: row.category, channel: row.channel, enabled: row.enabled)
        }
    }

    func registerPushDevice(token: String, bundleID: String?, accessToken: String) async throws {
        try validateDeviceToken(token)
        _ = try await notificationRPC("register_push_device", body: PushDeviceRequest(
            token: token, platform: "ios", bundleID: bundleID
        ), accessToken: accessToken) { data in try Self.decodeVoid(data) }
    }

    func unregisterPushDevice(token: String, accessToken: String) async throws {
        try validateDeviceToken(token)
        _ = try await notificationRPC("unregister_push_device", body: UnregisterPushDeviceRequest(
            token: token
        ), accessToken: accessToken) { data in try Self.decodeVoid(data) }
    }

    private static func decodeVoid(_ data: Data) throws {
        let trimmed = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty || trimmed == "null" || trimmed == "[]" else {
            throw NotificationServiceError.invalidResponse
        }
    }

    private func requireUUID(_ value: String) throws {
        guard UUID(uuidString: value) != nil else { throw NotificationServiceError.invalidInput }
    }

    private func validateDeviceToken(_ token: String) throws {
        guard (32...256).contains(token.count),
              token.range(of: #"^[A-Fa-f0-9]+$"#, options: .regularExpression) != nil else {
            throw NotificationServiceError.invalidInput
        }
    }

    private func notificationRPC<Body: Encodable, Value>(
        _ name: String,
        body: Body,
        accessToken: String,
        decode: (Data) throws -> Value
    ) async throws -> Value {
        do {
            let data = try await send(
                path: "rest/v1/rpc/\(name)",
                method: "POST",
                body: body,
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
            return try decode(data)
        } catch let error as NotificationServiceError {
            throw error
        } catch {
            throw NotificationServiceError(error)
        }
    }
}

private extension String {
    var trimmedEmpty: Bool {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
