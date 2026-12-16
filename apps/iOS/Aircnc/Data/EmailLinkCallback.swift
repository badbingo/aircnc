import CryptoKit
import Foundation
import Security

struct PKCEChallenge: Equatable {
    let verifier: String
    let challenge: String
}

enum PKCEGenerator {
    static func makeChallenge() throws -> PKCEChallenge {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw AircncError(.unavailable) }
        let verifier = Data(bytes).base64URLEncodedString()
        let digest = SHA256.hash(data: Data(verifier.utf8))
        let challenge = Data(digest).base64URLEncodedString()
        return PKCEChallenge(verifier: verifier, challenge: challenge)
    }
}

extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

protocol PKCEVerifierStoring {
    func save(_ verifier: String) throws
    func load() throws -> String?
    func clear() throws
}

final class KeychainPKCEStore: PKCEVerifierStoring {
    private let service: String
    private let account = "supabase-email-pkce-verifier"

    init(service: String = Bundle.main.bundleIdentifier ?? "com.jnostudio.aircnc") {
        self.service = service
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    func save(_ verifier: String) throws {
        guard let data = verifier.data(using: .utf8) else { throw AircncError(.server) }
        var base = query
        let attributes = [kSecValueData as String: data]
        let status = SecItemUpdate(base as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return }
        if status != errSecItemNotFound { throw AircncError(.server) }
        base[kSecValueData as String] = data
        base[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(base as CFDictionary, nil) == errSecSuccess else {
            throw AircncError(.server)
        }
    }

    func load() throws -> String? {
        var base = query
        base[kSecReturnData as String] = true
        base[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(base as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let verifier = String(data: data, encoding: .utf8) else {
            throw AircncError(.server)
        }
        return verifier
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw AircncError(.server)
        }
    }
}

struct EmailLinkTokens: Equatable {
    let accessToken: String
    let refreshToken: String
    let tokenType: String
    let expiresAt: Date?
}

enum EmailLinkRoute: Equatable {
    case ignored
    case invalid
    case authorizationCode(String)
    case implicitSession(EmailLinkTokens)
    case failure(AuthErrorKind)
}

enum EmailLinkCallbackParser {
    static let customScheme = "aircnc"
    static let callbackPath = "/auth/callback"

    static func parse(_ url: URL) -> EmailLinkRoute {
        guard isCallback(url) else { return .ignored }
        let query = queryItems(from: url.query)
        let fragment = queryItems(from: url.fragment)
        let parameters = query.merging(fragment) { current, _ in current }

        if let error = parameters["error"] ?? parameters["error_code"] {
            let kind = AuthErrorClassifier.classify(
                status: nil,
                code: error,
                message: parameters["error_description"]
            )
            return .failure(kind == .server ? .invalidCredentials : kind)
        }
        if let code = parameters["code"], !code.isEmpty {
            return .authorizationCode(code)
        }
        if let token = parameters["access_token"], !token.isEmpty {
            let expiresAt: Date?
            if let raw = parameters["expires_at"], let seconds = TimeInterval(raw) {
                expiresAt = Date(timeIntervalSince1970: seconds)
            } else if let raw = parameters["expires_in"], let seconds = TimeInterval(raw) {
                expiresAt = Date().addingTimeInterval(seconds)
            } else {
                expiresAt = nil
            }
            return .implicitSession(
                EmailLinkTokens(
                    accessToken: token,
                    refreshToken: parameters["refresh_token"] ?? "",
                    tokenType: parameters["token_type"] ?? "bearer",
                    expiresAt: expiresAt
                )
            )
        }
        return .invalid
    }

    static func isCallback(_ url: URL) -> Bool {
        if url.scheme?.lowercased() == customScheme {
            // aircnc://auth/callback and aircnc:/auth/callback are both accepted.
            let host = url.host?.lowercased()
            let path = url.path
            return (host == "auth" && (path.isEmpty || path == "/callback"))
                || path == callbackPath
        }
        // The associated universal-link path uses the production web domain.
        // Actual delivery still requires the entitlement and a valid AASA file.
        if url.scheme == "https", ["aircnc.cc", "www.aircnc.cc"].contains(url.host?.lowercased()) {
            // The hosted Supabase template may redirect to the site root with
            // tokens in the fragment, or to an explicit callback route.
            if url.path == callbackPath { return true }
            let invitationEntry = url.path == "/invite" || url.path == "/invite.html"
            let root = url.path.isEmpty || url.path == "/"
            return (root || invitationEntry) && hasAuthenticationPayload(url)
        }
        return false
    }

    private static func hasAuthenticationPayload(_ url: URL) -> Bool {
        let items = queryItems(from: url.query).merging(
            queryItems(from: url.fragment)
        ) { current, _ in current }
        return items["access_token"] != nil || items["code"] != nil || items["error"] != nil
    }

    private static func queryItems(from string: String?) -> [String: String] {
        guard let string, !string.isEmpty else { return [:] }
        var result: [String: String] = [:]
        for item in string.split(separator: "&") {
            let pieces = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = pieces.first else { continue }
            let rawValue = pieces.count > 1 ? String(pieces[1]) : ""
            let value = rawValue
                .replacingOccurrences(of: "+", with: " ")
                .removingPercentEncoding ?? rawValue
            result[String(name)] = value
        }
        return result
    }
}

@MainActor
final class EmailLinkCoordinator {
    private let auth: AuthServicing
    private let verifierStore: PKCEVerifierStoring

    init(auth: AuthServicing, verifierStore: PKCEVerifierStoring) {
        self.auth = auth
        self.verifierStore = verifierStore
    }

    var redirectURL: URL? {
        URL(string: "aircnc://auth/callback")
    }

    func makeRequestOptions() throws -> EmailOTPOptions {
        let challenge = try PKCEGenerator.makeChallenge()
        try verifierStore.save(challenge.verifier)
        return EmailOTPOptions(redirectTo: redirectURL, codeChallenge: challenge.challenge)
    }

    func handle(_ url: URL) async throws -> AuthSession? {
        switch EmailLinkCallbackParser.parse(url) {
        case .ignored:
            return nil
        case .invalid:
            throw AircncError(.invalidCredentials)
        case let .failure(kind):
            throw AircncError(kind)
        case let .authorizationCode(code):
            guard let verifier = try verifierStore.load(), !verifier.isEmpty else {
                throw AircncError(.missingSession, detail: "The email link does not match this sign-in attempt.")
            }
            let session = try await auth.exchangeAuthorizationCode(code, verifier: verifier)
            try? verifierStore.clear()
            return session
        case let .implicitSession(tokens):
            // Never trust identity fields from the URL fragment. Resolve the user
            // from the access token through the Auth server before loading data.
            let user = try await auth.fetchUser(accessToken: tokens.accessToken)
            try? verifierStore.clear()
            return AuthSession(
                accessToken: tokens.accessToken,
                refreshToken: tokens.refreshToken,
                tokenType: tokens.tokenType,
                expiresAt: tokens.expiresAt,
                user: user
            )
        }
    }
}
