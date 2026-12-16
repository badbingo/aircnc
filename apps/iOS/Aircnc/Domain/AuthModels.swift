import Foundation

struct AuthUser: Codable, Equatable, Identifiable {
    let id: String
    let email: String?
}

struct AuthSession: Codable, Equatable {
    let accessToken: String
    let refreshToken: String
    let tokenType: String
    let expiresAt: Date?
    let user: AuthUser

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case tokenType = "token_type"
        case expiresAt = "expires_at"
        case user
    }

    init(accessToken: String, refreshToken: String, tokenType: String = "bearer", expiresAt: Date? = nil, user: AuthUser) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = tokenType
        self.expiresAt = expiresAt
        self.user = user
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        refreshToken = try container.decodeIfPresent(String.self, forKey: .refreshToken) ?? ""
        tokenType = try container.decodeIfPresent(String.self, forKey: .tokenType) ?? "bearer"
        if let seconds = try container.decodeIfPresent(Double.self, forKey: .expiresAt) {
            expiresAt = Date(timeIntervalSince1970: seconds)
        } else {
            expiresAt = try container.decodeIfPresent(Date.self, forKey: .expiresAt)
        }
        user = try container.decode(AuthUser.self, forKey: .user)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(accessToken, forKey: .accessToken)
        try container.encode(refreshToken, forKey: .refreshToken)
        try container.encode(tokenType, forKey: .tokenType)
        try container.encodeIfPresent(expiresAt?.timeIntervalSince1970, forKey: .expiresAt)
        try container.encode(user, forKey: .user)
    }

    func isExpired(now: Date = Date(), leeway: TimeInterval = 60) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt.timeIntervalSince(now) <= leeway
    }
}

struct Profile: Codable, Equatable {
    let id: String
    var displayName: String
    var preferredLanguage: AppLanguage

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case preferredLanguage = "preferred_language"
    }
}

struct Membership: Codable, Equatable, Identifiable {
    let membershipId: String
    let propertyId: String
    let propertyName: String
    let unitId: String
    let unitName: String
    let tenancyId: String?
    let role: String
    let status: String
    let joinedAt: String?
    var usageMode: String?
    var activeTenancyId: String?
    var bedrooms: Double?
    var bathrooms: Double?
    var squareFeet: Int?
    var unitStatus: String?
    var city: String?
    var state: String?
    var propertyType: String?
    var unitSummaries: [MembershipUnitSummary]

    /// The landlord view currently exposes property_id as membership_id, so it is
    /// not unique per unit. A context always includes role, property, unit and
    /// tenancy to prevent selecting or caching across the wrong relationship.
    var contextKey: MembershipContextKey {
        MembershipContextKey(
            appRole: appRole,
            propertyId: propertyId,
            unitId: unitId.nilIfEmpty,
            tenancyId: tenancyId
        )
    }

    /// Nil/blank unit means a property-scoped membership, not a blank unit.
    var normalizedUnitId: String? { unitId.nilIfEmpty }

    var scopeDisplayName: String {
        unitName.nilIfEmpty ?? propertyName
    }

    var id: MembershipContextKey { contextKey }

    var appRole: UserRole {
        role == UserRole.landlord.rawValue ? .landlord : .tenant
    }

    /// Tenant memberships are active only when both the member row and tenancy
    /// relationship are active. Landlord rows legitimately have no tenancy ID.
    var hasActiveTenancy: Bool {
        appRole == .tenant && status == "active" && tenancyId?.isEmpty == false
    }

    var resourceScope: String {
        [appRole.rawValue, propertyId, unitId.nilIfEmpty ?? "-", tenancyId ?? "-"].joined(separator: ":")
    }

    enum CodingKeys: String, CodingKey {
        case membershipId = "membership_id"
        case propertyId = "property_id"
        case propertyName = "property_name"
        case unitId = "unit_id"
        case unitName = "unit_name"
        case tenancyId = "tenancy_id"
        case role
        case status
        case joinedAt = "joined_at"
        case usageMode = "usage_mode"
        case activeTenancyId = "active_tenancy_id"
        case bedrooms, bathrooms
        case squareFeet = "square_feet"
        case unitStatus = "unit_status"
        case city, state
        case propertyType = "property_type"
        case unitSummaries = "unit_summaries"
    }

    init(membershipId: String, propertyId: String, propertyName: String, unitId: String, unitName: String, tenancyId: String?, role: String, status: String, joinedAt: String?, usageMode: String? = nil, activeTenancyId: String? = nil, bedrooms: Double? = nil, bathrooms: Double? = nil, squareFeet: Int? = nil, unitStatus: String? = nil, city: String? = nil, state: String? = nil, propertyType: String? = nil, unitSummaries: [MembershipUnitSummary] = []) {
        self.membershipId = membershipId
        self.propertyId = propertyId
        self.propertyName = propertyName
        self.unitId = unitId
        self.unitName = unitName
        self.tenancyId = tenancyId
        self.role = role
        self.status = status
        self.joinedAt = joinedAt
        self.usageMode = usageMode
        self.activeTenancyId = activeTenancyId
        self.bedrooms = bedrooms
        self.bathrooms = bathrooms
        self.squareFeet = squareFeet
        self.unitStatus = unitStatus
        self.city = city
        self.state = state
        self.propertyType = propertyType
        self.unitSummaries = unitSummaries
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        membershipId = try container.decode(String.self, forKey: .membershipId)
        propertyId = try container.decode(String.self, forKey: .propertyId)
        propertyName = try container.decode(String.self, forKey: .propertyName)
        // Property-level landlord memberships return SQL NULL for both fields.
        unitId = try container.decodeIfPresent(String.self, forKey: .unitId) ?? ""
        unitName = try container.decodeIfPresent(String.self, forKey: .unitName) ?? ""
        tenancyId = try container.decodeIfPresent(String.self, forKey: .tenancyId)
        role = try container.decode(String.self, forKey: .role)
        status = try container.decode(String.self, forKey: .status)
        joinedAt = try container.decodeIfPresent(String.self, forKey: .joinedAt)
        usageMode = try container.decodeIfPresent(String.self, forKey: .usageMode)
        activeTenancyId = try container.decodeIfPresent(String.self, forKey: .activeTenancyId)
        bedrooms = try container.decodeIfPresent(Double.self, forKey: .bedrooms)
        bathrooms = try container.decodeIfPresent(Double.self, forKey: .bathrooms)
        squareFeet = try container.decodeIfPresent(Int.self, forKey: .squareFeet)
        unitStatus = try container.decodeIfPresent(String.self, forKey: .unitStatus)
        city = try container.decodeIfPresent(String.self, forKey: .city)
        state = try container.decodeIfPresent(String.self, forKey: .state)
        propertyType = try container.decodeIfPresent(String.self, forKey: .propertyType)
        unitSummaries = try container.decodeIfPresent([MembershipUnitSummary].self, forKey: .unitSummaries) ?? []
    }
}

struct MembershipUnitSummary: Codable, Equatable, Identifiable {
    let id: String
    let name: String
    let usageMode: String?
    let activeTenancyId: String?
    let bedrooms: Double?
    let bathrooms: Double?
    let squareFeet: Int?
    let status: String?

    enum CodingKeys: String, CodingKey {
        case id, name, bedrooms, bathrooms, status
        case usageMode = "usage_mode"
        case activeTenancyId = "active_tenancy_id"
        case squareFeet = "square_feet"
    }

    init(id: String, name: String, usageMode: String? = nil, activeTenancyId: String? = nil, bedrooms: Double? = nil, bathrooms: Double? = nil, squareFeet: Int? = nil, status: String? = nil) {
        self.id = id
        self.name = name
        self.usageMode = usageMode
        self.activeTenancyId = activeTenancyId
        self.bedrooms = bedrooms
        self.bathrooms = bathrooms
        self.squareFeet = squareFeet
        self.status = status
    }
}

struct MembershipContextKey: Hashable, Codable {
    let appRole: UserRole
    let propertyId: String
    let unitId: String?
    let tenancyId: String?
}

enum AuthErrorKind: Equatable {
    case configuration
    case invalidEmail
    case invalidCode
    case invalidCredentials
    case forbidden
    case rateLimited
    case network
    case server
    case unavailable
    case cancelled
    case missingSession
}

extension AircncError {
    var isAuthenticationFailure: Bool {
        kind == .invalidCredentials || kind == .missingSession
    }
}

struct AircncError: LocalizedError, Equatable {
    let kind: AuthErrorKind
    let detail: String?

    init(_ kind: AuthErrorKind, detail: String? = nil) {
        self.kind = kind
        self.detail = detail
    }

    var errorDescription: String? {
        detail
    }
}

enum AuthErrorClassifier {
    static func classify(status: Int?, code: String?, message: String?, transport: Error? = nil) -> AuthErrorKind {
        let normalizedCode = code?.lowercased() ?? ""
        let normalizedMessage = message?.lowercased() ?? ""
        if status == 429 || normalizedCode.contains("rate") || normalizedMessage.contains("too many") {
            return .rateLimited
        }
        if status == 401 || normalizedCode.contains("otp")
            || normalizedCode.contains("invalid_grant") || normalizedCode.contains("expired")
            || normalizedMessage.contains("invalid login") || normalizedMessage.contains("invalid otp")
            || normalizedMessage.contains("token is expired") || normalizedMessage.contains("jwt expired") {
            return .invalidCredentials
        }
        if status == 403 || normalizedCode == "insufficient_privilege"
            || normalizedCode == "42501" || normalizedMessage.contains("permission denied")
            || normalizedMessage.contains("row-level security") {
            return .forbidden
        }
        // A missing private Storage bucket is also server configuration, not
        // invalid credentials or a failed photo validation.
        if normalizedCode.contains("no_such_bucket")
            || normalizedMessage.contains("bucket not found")
            || normalizedMessage.contains("bucket does not exist") {
            return .configuration
        }
        // PostgREST uses HTTP 400 for schema errors. These must never become
        // invalid credentials or permission errors: an outdated deployment is
        // a server-side availability/configuration problem.
        let schemaCodes: Set<String> = ["42703", "42P01", "PGRST205", "PGRST204"]
        let missingDatabaseObject = normalizedMessage.contains("does not exist")
            && (normalizedMessage.contains("column ") || normalizedMessage.contains("relation ")
                || normalizedMessage.contains("function ") || normalizedMessage.contains("table "))
        if schemaCodes.contains(normalizedCode) || missingDatabaseObject
            || normalizedMessage.contains("could not find the table")
            || normalizedMessage.contains("schema cache") {
            return .configuration
        }
        if status == 400 || normalizedCode.contains("otp")
            || normalizedCode.contains("invalid") || normalizedCode.contains("expired")
            || normalizedMessage.contains("invalid") || normalizedMessage.contains("expired") {
            return .invalidCredentials
        }
        if let transport {
            let nsError = transport as NSError
            if nsError.domain == NSURLErrorDomain {
                return .network
            }
        }
        if normalizedMessage.contains("fetch") || normalizedMessage.contains("network")
            || normalizedMessage.contains("load failed") {
            return .network
        }
        return .server
    }
}

struct PublicSupabaseConfig: Equatable {
    let url: URL
    let anonKey: String

    static func read(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary,
        resource: [String: Any]? = nil,
        loadBundleResource: Bool = true
    ) throws -> PublicSupabaseConfig {
        let resource = resource ?? (loadBundleResource ? PublicSupabaseConfig.resourceValues() : nil)
        let rawURL = environment["AIRCNC_SUPABASE_URL"]
            ?? environment["SUPABASE_URL"]
            ?? resource?["AircncSupabaseURL"] as? String
            ?? infoDictionary?["AircncSupabaseURL"] as? String
        let rawKey = environment["AIRCNC_SUPABASE_ANON_KEY"]
            ?? environment["SUPABASE_ANON_KEY"]
            ?? environment["SUPABASE_PUBLISHABLE_KEY"]
            ?? resource?["AircncSupabaseAnonKey"] as? String
            ?? infoDictionary?["AircncSupabaseAnonKey"] as? String
        guard let rawURL = rawURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              let rawKey = rawKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawURL.isEmpty, !rawKey.isEmpty,
              rawKey != "replace-with-local-anon-key",
              let url = URL(string: rawURL), url.scheme == "http" || url.scheme == "https" else {
            throw AircncError(.configuration)
        }
        return PublicSupabaseConfig(url: url, anonKey: rawKey)
    }

    private static func resourceValues() -> [String: Any]? {
        guard let url = Bundle.main.url(forResource: "AircncPublicConfiguration", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        return values
    }
}
