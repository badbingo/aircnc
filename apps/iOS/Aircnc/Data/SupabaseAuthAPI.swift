import Foundation

struct EmailOTPOptions: Equatable {
    let redirectTo: URL?
    let codeChallenge: String?
}

protocol AuthServicing {
    func requestEmailCode(email: String, options: EmailOTPOptions) async throws
    func verifyEmailCode(email: String, code: String) async throws -> AuthSession
    func exchangeAuthorizationCode(_ code: String, verifier: String) async throws -> AuthSession
    func fetchUser(accessToken: String) async throws -> AuthUser
    func refreshedSession(_ session: AuthSession) async throws -> AuthSession
    func signOut(_ session: AuthSession?) async throws
    func signInWithApple(idToken: String, nonce: String) async throws -> AuthSession
}

protocol AccountDataServicing {
    func loadProfile(userId: String, accessToken: String) async throws -> Profile
    func updateProfile(_ profile: Profile, accessToken: String) async throws -> Profile
    func loadMemberships(accessToken: String) async throws -> [Membership]
}

enum SupabaseEndpoint {
    static func url(base: URL, path: String, query: [URLQueryItem] = []) throws -> URL {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        let basePath = components?.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
        let suffix = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components?.path = "/" + ([basePath, suffix].filter { !$0.isEmpty }.joined(separator: "/"))
        components?.queryItems = query.isEmpty ? nil : query
        guard let url = components?.url else { throw AircncError(.configuration) }
        return url
    }
}

private struct SupabaseErrorEnvelope: Decodable {
    let code: String?
    let errorCode: String?
    let message: String?
    let errorDescription: String?

    enum CodingKeys: String, CodingKey {
        case code
        case errorCode = "error_code"
        case message
        case errorDescription = "error_description"
    }
}

private struct OTPRequest: Encodable {
    let email: String
    let createUser: Bool
    let emailRedirectTo: String?
    let codeChallenge: String?
    let codeChallengeMethod: String?

    enum CodingKeys: String, CodingKey {
        case email
        case createUser = "should_create_user"
        case emailRedirectTo = "email_redirect_to"
        case codeChallenge = "code_challenge"
        case codeChallengeMethod = "code_challenge_method"
    }
}

private struct OTPVerifyRequest: Encodable {
    let email: String
    let token: String
    let type = "email"
}

private struct RefreshRequest: Encodable {
    let refreshToken: String

    enum CodingKeys: String, CodingKey {
        case refreshToken = "refresh_token"
    }
}

private struct AuthorizationCodeRequest: Encodable {
    let authCode: String
    let codeVerifier: String

    enum CodingKeys: String, CodingKey {
        case authCode = "auth_code"
        case codeVerifier = "code_verifier"
    }
}

private struct AppleRequest: Encodable {
    let provider = "apple"
    let idToken: String
    let nonce: String

    enum CodingKeys: String, CodingKey {
        case provider
        case idToken = "id_token"
        case nonce
    }
}

private struct ProfileUpdate: Encodable {
    let displayName: String
    let preferredLanguage: String

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name"
        case preferredLanguage = "preferred_language"
    }
}

final class SupabaseAPIClient: AuthServicing, AccountDataServicing {
    let config: PublicSupabaseConfig
    let session: URLSession
    let messageMediaSession: URLSession
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(config: PublicSupabaseConfig, session: URLSession = .shared) {
        self.config = config
        self.session = session
        let mediaConfiguration = session.configuration
        mediaConfiguration.urlCache = nil
        mediaConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        mediaConfiguration.httpShouldSetCookies = false
        self.messageMediaSession = URLSession(configuration: mediaConfiguration)
    }

    func requestEmailCode(email: String, options: EmailOTPOptions) async throws {
        var query: [URLQueryItem] = []
        if let redirectTo = options.redirectTo?.absoluteString {
            // GoTrue reads redirect_to from the query string for /otp;
            // the JSON field alone is ignored by current server versions.
            query.append(URLQueryItem(name: "redirect_to", value: redirectTo))
        }
        _ = try await send(
            path: "auth/v1/otp",
            query: query,
            method: "POST",
            body: OTPRequest(
                email: email,
                createUser: true,
                emailRedirectTo: options.redirectTo?.absoluteString,
                codeChallenge: options.codeChallenge,
                codeChallengeMethod: options.codeChallenge == nil ? nil : "s256"
            ),
            accessToken: nil,
            expectedStatuses: Set(200...299)
        )
    }

    func verifyEmailCode(email: String, code: String) async throws -> AuthSession {
        let data = try await send(
            path: "auth/v1/verify",
            method: "POST",
            body: OTPVerifyRequest(email: email, token: code),
            accessToken: nil,
            expectedStatuses: Set(200...299)
        )
        return try decodeSession(data)
    }

    func exchangeAuthorizationCode(_ code: String, verifier: String) async throws -> AuthSession {
        let data = try await send(
            path: "auth/v1/token",
            query: [URLQueryItem(name: "grant_type", value: "pkce")],
            method: "POST",
            body: AuthorizationCodeRequest(authCode: code, codeVerifier: verifier),
            accessToken: nil,
            expectedStatuses: Set(200...299)
        )
        return try decodeSession(data)
    }

    func fetchUser(accessToken: String) async throws -> AuthUser {
        let data = try await send(
            path: "auth/v1/user",
            method: "GET",
            body: Optional<EmptyRequest>.none,
            accessToken: accessToken,
            expectedStatuses: Set(200...299)
        )
        do {
            return try decoder.decode(AuthUser.self, from: data)
        } catch {
            throw AircncError(.server, detail: "Invalid user response.")
        }
    }

    func refreshedSession(_ session: AuthSession) async throws -> AuthSession {
        guard !session.refreshToken.isEmpty else { throw AircncError(.missingSession) }
        let data = try await send(
            path: "auth/v1/token",
            query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
            method: "POST",
            body: RefreshRequest(refreshToken: session.refreshToken),
            accessToken: nil,
            expectedStatuses: Set(200...299)
        )
        return try decodeSession(data)
    }

    func signOut(_ session: AuthSession?) async throws {
        guard let session else { return }
        _ = try await send(
            path: "auth/v1/logout",
            method: "POST",
            body: Optional<EmptyRequest>.none,
            accessToken: session.accessToken,
            expectedStatuses: Set(200...299)
        )
    }

    func signInWithApple(idToken: String, nonce: String) async throws -> AuthSession {
        let data = try await send(
            path: "auth/v1/token",
            query: [URLQueryItem(name: "grant_type", value: "id_token")],
            method: "POST",
            body: AppleRequest(idToken: idToken, nonce: nonce),
            accessToken: nil,
            expectedStatuses: Set(200...299)
        )
        return try decodeSession(data)
    }

    func loadProfile(userId: String, accessToken: String) async throws -> Profile {
        let query = [
            URLQueryItem(name: "select", value: "id,display_name,preferred_language"),
            URLQueryItem(name: "id", value: "eq.\(userId)"),
            URLQueryItem(name: "limit", value: "1")
        ]
        let data = try await send(
            path: "rest/v1/profiles",
            query: query,
            method: "GET",
            body: Optional<EmptyRequest>.none,
            accessToken: accessToken,
            expectedStatuses: Set(200...299)
        )
        let profiles = try decoder.decode([Profile].self, from: data)
        guard let profile = profiles.first, profile.id == userId else {
            throw AircncError(.server, detail: "Profile response did not match the authenticated user.")
        }
        return profile
    }

    func updateProfile(_ profile: Profile, accessToken: String) async throws -> Profile {
        let query = [URLQueryItem(name: "id", value: "eq.\(profile.id)")]
        let data = try await send(
            path: "rest/v1/profiles",
            query: query,
            method: "PATCH",
            prefer: "return=representation",
            body: ProfileUpdate(displayName: profile.displayName, preferredLanguage: profile.preferredLanguage.rawValue),
            accessToken: accessToken,
            expectedStatuses: Set(200...299)
        )
        let updated = try decoder.decode([Profile].self, from: data)
        guard let result = updated.first(where: { $0.id == profile.id }) else {
            throw AircncError(.forbidden, detail: "Profile update affected no permitted row.")
        }
        return result
    }

    func loadMemberships(accessToken: String) async throws -> [Membership] {
        let currentColumns = "membership_id,property_id,property_name,unit_id,unit_name,tenancy_id,role,status,joined_at,usage_mode,active_tenancy_id,bedrooms,bathrooms,square_feet,unit_status,city,state,property_type,property_archived_at,unit_summaries"
        do {
            return try await fetchMemberships(columns: currentColumns, accessToken: accessToken)
        } catch let error as AircncError where Self.isMissingPortfolioColumn(error) {
            // Older projects remain usable before usage/unit-summary migrations
            // are deployed. Absent fields decode as nil/empty and stay compatible.
            return try await fetchMemberships(
                columns: "membership_id,property_id,property_name,unit_id,unit_name,tenancy_id,role,status,joined_at",
                accessToken: accessToken
            )
        }
    }

    private func fetchMemberships(columns: String, accessToken: String) async throws -> [Membership] {
        let query = [
            URLQueryItem(name: "select", value: columns),
            URLQueryItem(name: "order", value: "property_name.asc,unit_name.asc")
        ]
        let data = try await send(
            path: "rest/v1/memberships",
            query: query,
            method: "GET",
            body: Optional<EmptyRequest>.none,
            accessToken: accessToken,
            expectedStatuses: Set(200...299)
        )
        return try decoder.decode([Membership].self, from: data)
    }

    private static func isMissingPortfolioColumn(_ error: AircncError) -> Bool {
        let message = (error.detail ?? "").lowercased()
        return message.contains("42703")
            || (message.contains("column") && message.contains("does not exist"))
    }

    private func decodeSession(_ data: Data) throws -> AuthSession {
        do {
            let session = try decoder.decode(AuthSession.self, from: data)
            guard !session.accessToken.isEmpty, !session.user.id.isEmpty else {
                throw AircncError(.missingSession)
            }
            return session
        } catch let error as AircncError {
            throw error
        } catch {
            throw AircncError(.server, detail: "Invalid authentication response.")
        }
    }

    func sendRaw(
        path: String,
        method: String,
        rawBody: Data?,
        contentType: String?,
        accessToken: String,
        expectedStatuses: Set<Int>
    ) async throws -> Data {
        let url = try SupabaseEndpoint.url(base: config.url, path: path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        request.httpBody = rawBody
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch is CancellationError {
            throw AircncError(.cancelled)
        } catch {
            throw AircncErrorClassifier.transport(error)
        }
        let (data, response) = result
        guard let http = response as? HTTPURLResponse else { throw AircncError(.server) }
        guard expectedStatuses.contains(http.statusCode) else {
            let envelope = try? decoder.decode(SupabaseErrorEnvelope.self, from: data)
            throw AircncError(AuthErrorClassifier.classify(
                status: http.statusCode,
                code: envelope?.errorCode ?? envelope?.code,
                message: envelope?.message ?? envelope?.errorDescription
            ))
        }
        return data
    }

    func send<Body: Encodable>(
        path: String,
        query: [URLQueryItem] = [],
        method: String,
        prefer: String? = nil,
        body: Body?,
        accessToken: String?,
        expectedStatuses: Set<Int>
    ) async throws -> Data {
        let url = try SupabaseEndpoint.url(base: config.url, path: path, query: query)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let accessToken {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        if let prefer {
            request.setValue(prefer, forHTTPHeaderField: "Prefer")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                request.httpBody = try encoder.encode(body)
            } catch {
                throw AircncError(.server, detail: "Could not encode request.")
            }
        }

        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch is CancellationError {
            throw AircncError(.cancelled)
        } catch {
            throw AircncErrorClassifier.transport(error)
        }

        let (data, response) = result
        guard let http = response as? HTTPURLResponse else {
            throw AircncError(.server, detail: "Invalid server response.")
        }
        guard expectedStatuses.contains(http.statusCode) else {
            let envelope = try? decoder.decode(SupabaseErrorEnvelope.self, from: data)
            let kind = AuthErrorClassifier.classify(
                status: http.statusCode,
                code: envelope?.errorCode ?? envelope?.code,
                message: envelope?.message ?? envelope?.errorDescription
            )
            // Keep the server detail internal to the transport error. Feature
            // classifiers whitelist known RPC reason codes before any text is
            // shown; views never read this value directly.
            throw AircncError(kind, detail: envelope?.message ?? envelope?.errorDescription)
        }
        return data
    }
}

struct EmptyRequest: Encodable {}

enum AircncErrorClassifier {
    static func transport(_ error: Error) -> AircncError {
        if let aircnc = error as? AircncError { return aircnc }
        if error is CancellationError { return AircncError(.cancelled) }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorCancelled:
                return AircncError(.cancelled)
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
                 NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost,
                 NSURLErrorDNSLookupFailed, NSURLErrorInternationalRoamingOff:
                return AircncError(.network)
            default:
                return AircncError(.network)
            }
        }
        return AircncError(.server)
    }
}
