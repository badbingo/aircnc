import Foundation

struct UnitInvitation: Codable, Equatable, Identifiable {
    let id: String
    let propertyId: String
    let unitId: String?
    let tenancyId: String?
    let email: String
    let role: String
    let status: String
    let expiresAt: String?
    let acceptedAt: String?
    let revokedAt: String?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case propertyId = "property_id"
        case unitId = "unit_id"
        case tenancyId = "tenancy_id"
        case email, role, status
        case expiresAt = "expires_at"
        case acceptedAt = "accepted_at"
        case revokedAt = "revoked_at"
        case createdAt = "created_at"
    }

    init(
        id: String,
        propertyId: String,
        unitId: String?,
        tenancyId: String?,
        email: String,
        role: String,
        status: String,
        expiresAt: String?,
        acceptedAt: String?,
        revokedAt: String?,
        createdAt: String?
    ) {
        self.id = id
        self.propertyId = propertyId
        self.unitId = unitId?.nilIfEmpty
        self.tenancyId = tenancyId
        self.email = email
        self.role = role
        self.status = status
        self.expiresAt = expiresAt
        self.acceptedAt = acceptedAt
        self.revokedAt = revokedAt
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        propertyId = try container.decode(String.self, forKey: .propertyId)
        unitId = try container.decodeIfPresent(String.self, forKey: .unitId)?.nilIfEmpty
        tenancyId = try container.decodeIfPresent(String.self, forKey: .tenancyId)
        email = try container.decode(String.self, forKey: .email)
        role = try container.decode(String.self, forKey: .role)
        status = try container.decode(String.self, forKey: .status)
        expiresAt = try container.decodeIfPresent(String.self, forKey: .expiresAt)
        acceptedAt = try container.decodeIfPresent(String.self, forKey: .acceptedAt)
        revokedAt = try container.decodeIfPresent(String.self, forKey: .revokedAt)
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt)
    }

    var normalizedStatus: InvitationStatus {
        InvitationStatus(rawValue: status) ?? .notFound
    }

    func displayStatus(now: Date = Date()) -> InvitationStatus {
        if status == "pending", let expiresAt = Self.date(expiresAt), expiresAt <= now {
            return .expired
        }
        return normalizedStatus
    }

    var isPending: Bool { status == "pending" }

    static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        return ISO8601DateFormatter().date(from: value)
    }
}

struct CreatedUnitInvitation: Codable, Equatable {
    let id: String
    let propertyId: String
    let unitId: String?
    let tenancyId: String?
    let email: String
    let role: String
    let status: String
    let expiresAt: String?
    let createdAt: String?
    let token: String

    enum CodingKeys: String, CodingKey {
        case id
        case propertyId = "property_id"
        case unitId = "unit_id"
        case tenancyId = "tenancy_id"
        case email, role, status
        case expiresAt = "expires_at"
        case createdAt = "created_at"
        case token
    }

    init(
        id: String,
        propertyId: String,
        unitId: String?,
        tenancyId: String?,
        email: String,
        role: String,
        status: String,
        expiresAt: String?,
        createdAt: String?,
        token: String
    ) {
        self.id = id
        self.propertyId = propertyId
        self.unitId = unitId?.nilIfEmpty
        self.tenancyId = tenancyId
        self.email = email
        self.role = role
        self.status = status
        self.expiresAt = expiresAt
        self.createdAt = createdAt
        self.token = token
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        propertyId = try container.decode(String.self, forKey: .propertyId)
        unitId = try container.decodeIfPresent(String.self, forKey: .unitId)?.nilIfEmpty
        tenancyId = try container.decodeIfPresent(String.self, forKey: .tenancyId)
        email = try container.decode(String.self, forKey: .email)
        role = try container.decode(String.self, forKey: .role)
        status = try container.decode(String.self, forKey: .status)
        expiresAt = try container.decodeIfPresent(String.self, forKey: .expiresAt)
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt)
        token = try container.decode(String.self, forKey: .token)
    }

    var invitation: UnitInvitation {
        UnitInvitation(
            id: id,
            propertyId: propertyId,
            unitId: unitId,
            tenancyId: tenancyId,
            email: email,
            role: role,
            status: status,
            expiresAt: expiresAt,
            acceptedAt: nil,
            revokedAt: nil,
            createdAt: createdAt
        )
    }
}

enum InvitationStatus: String, Codable {
    case pending
    case accepted
    case revoked
    case expired
    case notFound = "not_found"
}

enum RentalOfferCopy {
    static func text(_ language: AppLanguage, zh: String, en: String) -> String {
        language == .zhHans ? zh : en
    }
}

struct RentalOfferTerms: Codable, Equatable {
    let monthlyRent: Double?
    let currency: String?
    let deposit: Double?
    let startsOn: String?
    let endsOn: String?
    let paymentNote: String?
    let additionalTerms: String?

    enum CodingKeys: String, CodingKey {
        case monthlyRent = "monthly_rent"
        case currency, deposit
        case startsOn = "starts_on"
        case endsOn = "ends_on"
        case paymentNote = "payment_note"
        case additionalTerms = "additional_terms"
    }
}

struct RentalOfferRules: Codable, Equatable {
    let ruleVersionID: String?
    let version: Int?
    let title: String?
    let body: String?
    let changeSummary: String?
    let effectiveAt: String?

    enum CodingKeys: String, CodingKey {
        case ruleVersionID = "rule_version_id"
        case version, title, body
        case changeSummary = "change_summary"
        case effectiveAt = "effective_at"
    }
}

struct RentalOfferPreview: Codable, Equatable {
    let id: String
    let status: String
    let version: Int?
    let terms: RentalOfferTerms
    let termsHash: String
    let rules: RentalOfferRules?
    let rulesHash: String?
    let requiresRuleConfirmation: Bool
    let expiresAt: String?

    enum CodingKeys: String, CodingKey {
        case id, status, version, terms, rules
        case termsHash = "terms_hash"
        case rulesHash = "rules_hash"
        case requiresRuleConfirmation = "requires_rule_confirmation"
        case expiresAt = "expires_at"
    }
}

struct InvitationPreview: Codable, Equatable {
    let status: String
    let unitName: String?
    let propertyName: String?
    let propertyCity: String?
    let invitedEmailHint: String?
    let expiresAt: String?
    let propertyID: String?
    let unitID: String?
    let role: String?
    let offer: RentalOfferPreview?

    enum CodingKeys: String, CodingKey {
        case status
        case unitName = "unit_name"
        case propertyName = "property_name"
        case propertyCity = "property_city"
        case invitedEmailHint = "invited_email_hint"
        case expiresAt = "expires_at"
        case propertyID = "property_id"
        case unitID = "unit_id"
        case role, offer
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = try c.decode(String.self, forKey: .status)
        unitName = try c.decodeIfPresent(String.self, forKey: .unitName)
        propertyName = try c.decodeIfPresent(String.self, forKey: .propertyName)
        propertyCity = try c.decodeIfPresent(String.self, forKey: .propertyCity)
        invitedEmailHint = try c.decodeIfPresent(String.self, forKey: .invitedEmailHint)
        expiresAt = try c.decodeIfPresent(String.self, forKey: .expiresAt)
        propertyID = try c.decodeIfPresent(String.self, forKey: .propertyID)
        unitID = try c.decodeIfPresent(String.self, forKey: .unitID)
        role = try c.decodeIfPresent(String.self, forKey: .role)
        offer = try c.decodeIfPresent(RentalOfferPreview.self, forKey: .offer)
    }

    init(status: String, unitName: String?, propertyName: String?, propertyCity: String?,
         invitedEmailHint: String?, expiresAt: String?, propertyID: String? = nil,
         unitID: String? = nil, role: String? = nil, offer: RentalOfferPreview? = nil) {
        self.status = status
        self.unitName = unitName
        self.propertyName = propertyName
        self.propertyCity = propertyCity
        self.invitedEmailHint = invitedEmailHint
        self.expiresAt = expiresAt
        self.propertyID = propertyID
        self.unitID = unitID
        self.role = role
        self.offer = offer
    }

    var normalizedStatus: InvitationStatus { InvitationStatus(rawValue: status) ?? .notFound }
    var locationSummary: String {
        [propertyName, unitName, propertyCity]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
            .joined(separator: " · ")
    }
}

struct AcceptedInvitation: Codable, Equatable {
    let tenancyId: String
    let membershipId: String
    let unitId: String?
    let unitName: String?
    let propertyId: String
    let propertyName: String
    let role: String

    enum CodingKeys: String, CodingKey {
        case tenancyId = "tenancy_id"
        case membershipId = "membership_id"
        case unitId = "unit_id"
        case unitName = "unit_name"
        case propertyId = "property_id"
        case propertyName = "property_name"
        case role
    }

    var preferredContextKey: MembershipContextKey {
        MembershipContextKey(
            appRole: role == UserRole.landlord.rawValue ? .landlord : .tenant,
            propertyId: propertyId,
            unitId: unitId?.nilIfEmpty,
            tenancyId: tenancyId
        )
    }
}

struct TenancyRecord: Codable, Equatable, Identifiable {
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
}

struct TenantMemberRecord: Codable, Equatable, Identifiable {
    let id: String
    let tenancyId: String
    let userId: String?
    let role: String
    let status: String
    let joinedAt: String?
    let removedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case tenancyId = "tenancy_id"
        case userId = "user_id"
        case role, status
        case joinedAt = "joined_at"
        case removedAt = "removed_at"
    }

    var isActive: Bool { status == "active" }
}

struct InvitationTenant: Equatable, Identifiable {
    let member: TenantMemberRecord
    let tenancy: TenancyRecord

    var id: String { member.id }
    var role: String { member.role }
    var tenancyId: String { tenancy.id }
}

enum InvitationRole: String, CaseIterable, Identifiable {
    case tenant
    case coTenant = "co_tenant"

    var id: String { rawValue }
}

enum InvitationExpiry: Int, CaseIterable, Identifiable {
    case sevenDays = 604_800
    case thirtyDays = 2_592_000

    var id: Int { rawValue }
}

enum InvitationError: Error, Equatable {
    case invalidEmail
    case invalidCode
    case notFound
    case expired
    case revoked
    case used
    case emailMismatch
    case tenancyNotActive
    case membershipRevoked
    case forbidden
    case unauthorized
    case network
    case server
    case scope
    case unitRequired
    case invalidState
    case confirmationRequired
    case termsChanged
    case rulesChanged
    case offerNotPending
    case activeTenancyExists
    case rulesRequired
    case invalidTerms

    init(_ error: Error) {
        if let invitation = error as? InvitationError {
            self = invitation
            return
        }
        if let workbench = error as? PropertyWorkbenchError {
            switch workbench {
            case .scope: self = .scope
            case .forbidden: self = .forbidden
            case .network: self = .network
            case .configuration: self = .server
            default: self = .server
            }
            return
        }
        guard let aircnc = error as? AircncError else {
            self = .server
            return
        }
        // RPC failures lose their server message in the generic transport
        // wrapper. InvitationAPIClient classifies those before that can happen.
        switch aircnc.kind {
        case .network: self = .network
        case .forbidden: self = .forbidden
        case .invalidCredentials, .missingSession: self = .unauthorized
        default: self = .server
        }
    }

    var previewStatus: InvitationStatus? {
        switch self {
        case .notFound: .notFound
        case .expired: .expired
        case .revoked: .revoked
        case .used: .accepted
        case .emailMismatch, .tenancyNotActive, .membershipRevoked,
             .forbidden, .unauthorized, .network, .server, .scope, .unitRequired,
             .invalidEmail, .invalidCode, .invalidState, .confirmationRequired,
             .termsChanged, .rulesChanged, .offerNotPending, .activeTenancyExists,
             .rulesRequired, .invalidTerms:
            nil
        }
    }
}

enum InvitationToken {
    static let webBaseURL = URL(string: "https://aircnc.cc/")!

    static func normalized(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed) else { return trimmed }
        if let fragment = components.fragment,
           let query = fragment.split(separator: "?", maxSplits: 1).last,
           let token = value("token", in: String(query)) {
            return token
        }
        if let token = components.queryItems?.first(where: { $0.name == "token" || $0.name == "invite_token" })?.value {
            return token
        }
        if let fragment = components.fragment {
            let fragmentItems = URLComponents(string: "https://fragment.invalid/?\(fragment)")?.queryItems
            if let token = fragmentItems?.first(where: { $0.name == "invite_token" })?.value {
                return token
            }
        }
        return trimmed
    }

    static func isValid(_ token: String) -> Bool {
        let value = normalized(token)
        guard (20...512).contains(value.count) else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        return value.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    static func webLink(token: String) -> URL {
        var components = URLComponents(url: webBaseURL, resolvingAgainstBaseURL: false)!
        components.path = "/invite"
        // Keep the one-time token out of request paths and query logs. The web
        // entry translates this fragment into the invitation route.
        components.fragment = "token=\(normalized(token))"
        return components.url!
    }

    private static func value(_ name: String, in fragment: String) -> String? {
        for pair in fragment.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0] == name else { continue }
            return String(parts[1]).removingPercentEncoding
        }
        return nil
    }
}

enum InvitationScope {
    static func normalizedPropertyID(_ propertyId: String) -> String? {
        propertyId.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    static func normalizedUnitID(_ unitId: String?) -> String? {
        unitId?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    static func matches(
        propertyId expectedPropertyID: String,
        unitId expectedUnitID: String?,
        actualPropertyID: String,
        actualUnitID: String?
    ) -> Bool {
        guard let expectedPropertyID = normalizedPropertyID(expectedPropertyID),
              let actualPropertyID = normalizedPropertyID(actualPropertyID) else { return false }
        return actualPropertyID == expectedPropertyID
            && normalizedUnitID(actualUnitID) == normalizedUnitID(expectedUnitID)
    }

    static func validate(
        invitation: UnitInvitation,
        propertyId: String,
        unitId: String?
    ) throws {
        guard matches(
            propertyId: propertyId,
            unitId: unitId,
            actualPropertyID: invitation.propertyId,
            actualUnitID: invitation.unitId
        ) else { throw InvitationError.scope }
    }

    static func validate(
        tenancy: TenancyRecord,
        propertyId: String,
        unitId: String?
    ) throws {
        guard matches(
            propertyId: propertyId,
            unitId: unitId,
            actualPropertyID: tenancy.propertyId,
            actualUnitID: tenancy.unitId
        ) else { throw InvitationError.scope }
    }

    static func validate(
        member: TenantMemberRecord,
        tenancy: TenancyRecord,
        propertyId: String,
        unitId: String?
    ) throws {
        guard matches(
            propertyId: propertyId,
            unitId: unitId,
            actualPropertyID: tenancy.propertyId,
            actualUnitID: tenancy.unitId
        ), member.tenancyId == tenancy.id else {
            throw InvitationError.scope
        }
    }

    static func validate(acceptance: AcceptedInvitation, expectedToken: String) throws {
        guard !expectedToken.isEmpty,
              normalizedPropertyID(acceptance.propertyId) != nil,
              !acceptance.tenancyId.isEmpty,
              !acceptance.membershipId.isEmpty else {
            throw InvitationError.scope
        }
        // A non-null unit must be real; multi-unit presence is enforced by the
        // RPC/database after validating the invitation token and membership.
        if let unitID = acceptance.unitId, normalizedUnitID(unitID) == nil {
            throw InvitationError.scope
        }
    }
}
