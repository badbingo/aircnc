import Foundation

extension ProfileCategory {
    static let shareableCategories: Set<ProfileCategory> = [
        .checkIn, .checkOut, .parkingAccess, .utilities, .internet,
        .appliances, .instructions, .warranty, .maintenance, .other
    ]

    static let recommendedCategories: Set<ProfileCategory> = [
        .checkIn, .checkOut, .parkingAccess, .utilities, .internet,
        .appliances, .instructions, .maintenance
    ]

    var isShareable: Bool { Self.shareableCategories.contains(self) }
    var isRecommended: Bool { Self.recommendedCategories.contains(self) }
}

struct VisibilityTenancy: Codable, Equatable, Identifiable {
    let id: String
    let propertyId: String
    let unitId: String?
    let status: String
    let startsOn: String?
    let endsOn: String?

    enum CodingKeys: String, CodingKey {
        case id
        case propertyId = "property_id"
        case unitId = "unit_id"
        case status
        case startsOn = "starts_on"
        case endsOn = "ends_on"
    }

    init(id: String, propertyId: String, unitId: String?, status: String, startsOn: String?, endsOn: String?) {
        self.id = id
        self.propertyId = propertyId
        self.unitId = unitId?.nilIfEmpty
        self.status = status
        self.startsOn = startsOn
        self.endsOn = endsOn
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        propertyId = try container.decode(String.self, forKey: .propertyId)
        unitId = try container.decodeIfPresent(String.self, forKey: .unitId)?.nilIfEmpty
        status = try container.decode(String.self, forKey: .status)
        startsOn = try container.decodeIfPresent(String.self, forKey: .startsOn)
        endsOn = try container.decodeIfPresent(String.self, forKey: .endsOn)
    }

    var isActive: Bool { status == "active" }

    var startDate: Date? {
        guard let startsOn else { return nil }
        let dateOnly = DateFormatter()
        dateOnly.locale = Locale(identifier: "en_US_POSIX")
        dateOnly.timeZone = TimeZone(secondsFromGMT: 0)
        dateOnly.dateFormat = "yyyy-MM-dd"
        if let date = dateOnly.date(from: startsOn) { return date }
        return UnitInvitation.date(startsOn)
    }
}

struct VisibilityMember: Codable, Equatable, Identifiable {
    let id: String
    let tenancyId: String
    let role: String
    let joinedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case tenancyId = "tenancy_id"
        case role
        case joinedAt = "joined_at"
    }
}

struct VisibilityItem: Codable, Equatable, Identifiable {
    let id: String
    var propertyId: String?
    var unitId: String?
    let category: String
    let title: String
    let body: String
    let sortOrder: Int
    let archivedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case propertyId = "property_id"
        case unitId = "unit_id"
        case category, title, body
        case sortOrder = "sort_order"
        case archivedAt = "archived_at"
    }

    init(
        id: String,
        propertyId: String? = nil,
        unitId: String? = nil,
        category: String,
        title: String,
        body: String,
        sortOrder: Int,
        archivedAt: String?
    ) {
        self.id = id
        self.propertyId = propertyId
        self.unitId = unitId?.nilIfEmpty
        self.category = category
        self.title = title
        self.body = body
        self.sortOrder = sortOrder
        self.archivedAt = archivedAt
    }

    var exactCategory: ProfileCategory? { ProfileCategory(rawValue: category) }
    var isShareable: Bool { exactCategory?.isShareable == true }
}

struct ProfileItemGrant: Codable, Equatable, Identifiable {
    let id: String
    let profileItemId: String
    let tenancyId: String
    let memberId: String?
    let revokedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case profileItemId = "profile_item_id"
        case tenancyId = "tenancy_id"
        case memberId = "member_id"
        case revokedAt = "revoked_at"
    }

    var isActive: Bool { revokedAt == nil }
    var audienceKey: String { memberId ?? ProfileItemGrant.tenancyAudienceKey }
    static let tenancyAudienceKey = "__all_members__"
}

enum ProfileGrantMode: String, Codable {
    case all, none, recommended
}

enum RentalServiceError: Error, Equatable {
    case configuration
    case network
    case unauthorized
    case forbidden
    case server
    case scope
    case invalidResponse
    case invalidQuery
    case notShared

    init(_ error: Error) {
        if let rental = error as? RentalServiceError {
            self = rental
            return
        }
        if let property = error as? PropertyWorkbenchError {
            switch property {
            case .scope: self = .scope
            case .forbidden: self = .forbidden
            case .network: self = .network
            case .configuration: self = .configuration
            default: self = .server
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

struct RentalPayload {
    static func decodeObject<Value: Decodable>(_ type: Value.Type = Value.self, from data: Data) throws -> Value {
        let decoder = JSONDecoder()
        if let value = try? decoder.decode(Value.self, from: data) {
            return value
        }
        let rows = try decoder.decode([Value].self, from: data)
        guard let first = rows.first else { throw RentalServiceError.invalidResponse }
        return first
    }

    static func decodeArray<Value: Decodable>(_ type: Value.Type = Value.self, from data: Data) throws -> [Value] {
        let decoder = JSONDecoder()
        if let rows = try? decoder.decode([Value].self, from: data) {
            return rows
        }
        return [try decoder.decode(Value.self, from: data)]
    }
}
