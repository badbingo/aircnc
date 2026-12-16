import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

struct AppleSignInCredential: Equatable {
    let idToken: String
    let nonce: String
    let displayName: String?
}

@MainActor
protocol AppleSignInCoordinating {
    func signIn() async throws -> AppleSignInCredential
}

/// Presentation and nonce generation are testable through the protocol above.
/// A successful return here only proves the local Apple sheet produced tokens;
/// Supabase provider configuration and the App ID capability still need a
/// real-device/end-to-end acceptance run.
final class AppleSignInCoordinator: NSObject, AppleSignInCoordinating {
    private var continuation: CheckedContinuation<AppleSignInCredential, Error>?
    private var currentNonce: String?

    func signIn() async throws -> AppleSignInCredential {
        guard continuation == nil else { throw AircncError(.unavailable) }
        let nonce = Self.randomNonce()
        currentNonce = nonce
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = Self.sha256(nonce)

        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            controller.performRequests()
        }
    }

    private static func randomNonce(length: Int = 32) -> String {
        let characters = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._")
        var bytes = [UInt8](repeating: 0, count: length)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            return UUID().uuidString.replacingOccurrences(of: "-", with: "")
        }
        return String(bytes.map { characters[Int($0) % characters.count] })
    }

    private static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func finish(_ result: Result<AppleSignInCredential, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        currentNonce = nil
        continuation.resume(with: result)
    }
}

extension AppleSignInCoordinator: ASAuthorizationControllerDelegate {
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken,
              let idToken = String(data: tokenData, encoding: .utf8),
              !idToken.isEmpty,
              let nonce = currentNonce else {
            finish(.failure(AircncError(.unavailable, detail: "Apple identity token was unavailable.")))
            return
        }
        let displayName: String?
        if let name = credential.fullName {
            let formatted = PersonNameComponentsFormatter.localizedString(from: name, style: .default)
            displayName = formatted.isEmpty ? nil : formatted
        } else {
            displayName = nil
        }
        finish(.success(AppleSignInCredential(idToken: idToken, nonce: nonce, displayName: displayName)))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        if let appleError = error as? ASAuthorizationError, appleError.code == .canceled {
            finish(.failure(AircncError(.cancelled)))
        } else {
            finish(.failure(AircncErrorClassifier.transport(error)))
        }
    }
}

extension AppleSignInCoordinator: ASAuthorizationControllerPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        return scene?.windows.first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}
