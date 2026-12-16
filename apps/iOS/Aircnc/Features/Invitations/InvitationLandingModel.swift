import Foundation
import Combine

enum InvitationLandingStage: Equatable {
    case idle
    case loading
    case preview(InvitationPreview)
    case accepting
    case accepted(AcceptedInvitation)
    case terminal(InvitationStatus)
    case error(InvitationError)
}

@MainActor
final class InvitationLandingModel: ObservableObject {
    enum VerificationStage: Equatable {
        case hidden
        case email
        case code
    }

    @Published var code: String
    @Published var verificationEmail = ""
    @Published var verificationCode = ""
    @Published private(set) var verificationStage: VerificationStage = .hidden
    @Published private(set) var isVerifying = false
    @Published private(set) var verificationError: AUTHErrorPresentation?
    @Published private(set) var stage: InvitationLandingStage = .idle
    @Published private(set) var accepted: AcceptedInvitation?
    @Published var confirmedTerms = false
    @Published private(set) var isDeclining = false

    private let service: InvitationDataServicing
    private let auth: AuthServicing?
    private let onVerified: ((AuthSession) async -> Void)?
    private let authenticatedTokenProvider: () async throws -> String
    private let onAccepted: (AcceptedInvitation) async -> Void
    private var requestGeneration = UUID()

    init(
        initialToken: String?,
        service: InvitationDataServicing,
        auth: AuthServicing? = nil,
        onVerified: ((AuthSession) async -> Void)? = nil,
        authenticatedTokenProvider: @escaping () async throws -> String,
        onAccepted: @escaping (AcceptedInvitation) async -> Void
    ) {
        code = initialToken ?? ""
        self.service = service
        self.auth = auth
        self.onVerified = onVerified
        self.authenticatedTokenProvider = authenticatedTokenProvider
        self.onAccepted = onAccepted
    }

    var normalizedToken: String { InvitationToken.normalized(code) }
    var canPreview: Bool { InvitationToken.isValid(normalizedToken) }
    var preview: InvitationPreview? {
        if case let .preview(preview) = stage { return preview }
        return nil
    }
    var canAccept: Bool { preview?.offer == nil || confirmedTerms }

    func previewInvitation() async {
        let token = normalizedToken
        guard InvitationToken.isValid(token) else {
            stage = .error(.invalidCode)
            return
        }
        requestGeneration = UUID()
        let generation = requestGeneration
        stage = .loading
        do {
            let preview = try await service.previewRentalOffer(token: token, accessToken: nil)
            guard generation == requestGeneration else { return }
            confirmedTerms = false
            switch preview.normalizedStatus {
            case .pending:
                stage = .preview(preview)
            case .accepted:
                stage = .terminal(.accepted)
            case .revoked, .expired, .notFound:
                stage = .terminal(preview.normalizedStatus)
            }
        } catch {
            guard generation == requestGeneration else { return }
            let classified = InvitationErrorClassifier.classify(error)
            if let status = classified.previewStatus {
                stage = .terminal(status)
            } else {
                stage = .error(classified)
            }
        }
    }

    func accept() async {
        let token = normalizedToken
        guard InvitationToken.isValid(token) else {
            stage = .error(.invalidCode)
            return
        }
        let currentPreview = preview
        if currentPreview?.offer != nil && !confirmedTerms {
            if let currentPreview { stage = .preview(currentPreview) }
            return
        }
        requestGeneration = UUID()
        let generation = requestGeneration
        stage = .accepting
        do {
            let accessToken = try await authenticatedTokenProvider()
            guard generation == requestGeneration else { return }
            let result: AcceptedInvitation
            if let offer = currentPreview?.offer {
                result = try await service.acceptRentalOffer(
                    token: token, offer: offer, confirmed: confirmedTerms, accessToken: accessToken
                )
            } else {
                result = try await service.acceptUnitInvitation(token: token, accessToken: accessToken)
            }
            guard generation == requestGeneration else { return }
            accepted = result
            stage = .accepted(result)
            await onAccepted(result)
            guard generation == requestGeneration else { return }
        } catch {
            guard generation == requestGeneration else { return }
            let classified = InvitationErrorClassifier.classify(error)
            switch classified {
            case .notFound, .expired, .revoked, .used:
                stage = .terminal(classified.previewStatus ?? .notFound)
            case .emailMismatch:
                stage = .error(.emailMismatch)
            case .unauthorized:
                stage = .error(.unauthorized)
            default:
                stage = .error(classified)
            }
        }
    }

    func decline(language: AppLanguage) async {
        let token = normalizedToken
        guard let offer = preview?.offer, !isDeclining else { return }
        isDeclining = true
        errorMessage = nil
        defer { isDeclining = false }
        do {
            let accessToken = try await authenticatedTokenProvider()
            try await service.declineRentalOffer(token: token, accessToken: accessToken)
            stage = .terminal(.revoked)
        } catch {
            errorMessage = Self.offerErrorMessage(InvitationErrorClassifier.classify(error), language: language)
        }
    }

    @Published var errorMessage: String?

    static func offerErrorMessage(_ error: InvitationError, language: AppLanguage) -> String {
        switch error {
        case .confirmationRequired:
            return RentalOfferCopy.text(language, zh: "请先勾选确认租赁要点和房屋规则。", en: "Please confirm the rental terms and house rules first.")
        case .termsChanged, .rulesChanged:
            return RentalOfferCopy.text(language, zh: "要约内容已变化，请重新预览后再确认。", en: "The offer changed. Please preview it again before accepting.")
        case .offerNotPending:
            return RentalOfferCopy.text(language, zh: "该要约已失效或已处理。", en: "This offer is no longer pending.")
        case .activeTenancyExists:
            return RentalOfferCopy.text(language, zh: "该 Unit 已有有效租约，不能重复建立。请先核对当前租约。", en: "This Unit already has an active tenancy. Review it before creating another.")
        case .rulesRequired:
            return RentalOfferCopy.text(language, zh: "请先填写并发布房屋规则，再发送出租要约。", en: "Add house rules before sending a rental offer.")
        case .invalidTerms:
            return RentalOfferCopy.text(language, zh: "请检查租金、押金和起止日期。", en: "Check the rent, deposit, and dates.")
        default:
            return RentalOfferCopy.text(language, zh: "操作未完成，请稍后重试。", en: "The action could not be completed. Try again.")
        }
    }

    func beginEmailVerification(prefilledEmail: String?) {
        verificationEmail = prefilledEmail ?? ""
        verificationCode = ""
        verificationError = nil
        verificationStage = .email
    }

    func cancelEmailVerification() {
        verificationStage = .hidden
        verificationCode = ""
        verificationError = nil
    }

    func sendVerificationCode() async {
        let email = AuthInputValidator.normalizedEmail(verificationEmail)
        guard AuthInputValidator.isValidEmail(email) else {
            verificationError = .invalidEmail
            return
        }
        guard let auth, !isVerifying else {
            verificationError = .configuration
            return
        }
        let generation = requestGeneration
        isVerifying = true
        verificationError = nil
        defer { if generation == requestGeneration { isVerifying = false } }
        do {
            // No redirect or PKCE verifier is needed: the user reads the
            // six-digit code and continues in this same invitation view.
            try await auth.requestEmailCode(
                email: email,
                options: EmailOTPOptions(redirectTo: nil, codeChallenge: nil)
            )
            guard generation == requestGeneration else { return }
            verificationEmail = email
            verificationStage = .code
        } catch {
            guard generation == requestGeneration else { return }
            verificationError = Self.authPresentation(error)
        }
    }

    func verifyEmailCode() async {
        guard AuthInputValidator.isValidCode(verificationCode) else {
            verificationError = .invalidCode
            return
        }
        guard let auth, !isVerifying else {
            verificationError = .configuration
            return
        }
        let generation = requestGeneration
        isVerifying = true
        verificationError = nil
        defer { if generation == requestGeneration { isVerifying = false } }
        do {
            let session = try await auth.verifyEmailCode(email: verificationEmail, code: verificationCode)
            guard generation == requestGeneration else { return }
            verificationStage = .hidden
            verificationCode = ""
            await onVerified?(session)
            guard generation == requestGeneration else { return }
            await accept()
        } catch {
            guard generation == requestGeneration else { return }
            verificationError = Self.authPresentation(error)
        }
    }

    private static func authPresentation(_ error: Error) -> AUTHErrorPresentation {
        if let aircnc = error as? AircncError {
            return AUTHErrorPresentation(aircnc.kind)
        }
        return AUTHErrorPresentation(AircncErrorClassifier.transport(error).kind)
    }

    func synchronize(token: String?) {
        let nextCode = token ?? ""
        guard nextCode != code else { return }
        code = nextCode
        resetForAnotherCode()
    }

    func resetForAnotherCode() {
        requestGeneration = UUID()
        stage = .idle
        accepted = nil
        isVerifying = false
        verificationStage = .hidden
        verificationCode = ""
        verificationError = nil
    }
}
