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

    var id: String { membershipId }

    var appRole: UserRole {
        role == UserRole.landlord.rawValue ? .landlord : .tenant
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
    }
}

enum AuthErrorKind: Equatable {
    case configuration
    case invalidEmail
    case invalidCode
    case invalidCredentials
    case rateLimited
    case network
    case server
    case unavailable
    case cancelled
    case missingSession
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
        if status == 400 || status == 401 || status == 403 || normalizedCode.contains("otp")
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
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary
    ) throws -> PublicSupabaseConfig {
        let rawURL = environment["AIRCNC_SUPABASE_URL"]
            ?? environment["SUPABASE_URL"]
            ?? infoDictionary?["AircncSupabaseURL"] as? String
        let rawKey = environment["AIRCNC_SUPABASE_ANON_KEY"]
            ?? environment["SUPABASE_ANON_KEY"]
            ?? environment["SUPABASE_PUBLISHABLE_KEY"]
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
}
