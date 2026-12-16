import SwiftUI

@MainActor
final class AuthFlowModel: ObservableObject {
    enum Stage: Equatable {
        case email
        case code
    }

    @Published var email = ""
    @Published var code = ""
    @Published private(set) var stage: Stage = .email
    @Published private(set) var isBusy = false
    @Published var error: AUTHErrorPresentation?
    @Published private(set) var resendRemaining = 0
    @Published private(set) var appleInProgress = false

    private var auth: AuthServicing?
    private var emailLinks: EmailLinkCoordinator?
    private var apple: AppleSignInCoordinating
    private var onAuthenticated: (AuthSession) async -> Void
    private var countdownTask: Task<Void, Never>?

    init(
        auth: AuthServicing?,
        emailLinks: EmailLinkCoordinator?,
        apple: AppleSignInCoordinating? = nil,
        onAuthenticated: @escaping (AuthSession) async -> Void
    ) {
        self.auth = auth
        self.emailLinks = emailLinks
        self.apple = apple ?? AppleSignInCoordinator()
        self.onAuthenticated = onAuthenticated
    }

    deinit { countdownTask?.cancel() }

    func sendCode() async {
        let normalized = AuthInputValidator.normalizedEmail(email)
        guard AuthInputValidator.isValidEmail(normalized) else {
            error = .invalidEmail
            return
        }
        guard let auth, !isBusy else {
            error = .configuration
            return
        }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            let options = try emailLinks?.makeRequestOptions() ?? EmailOTPOptions(redirectTo: nil, codeChallenge: nil)
            try await auth.requestEmailCode(email: normalized, options: options)
            email = normalized
            stage = .code
            startResendCountdown()
        } catch {
            present(error)
        }
    }

    func verifyCode() async {
        guard AuthInputValidator.isValidCode(code) else {
            error = .invalidCode
            return
        }
        guard let auth, !isBusy else {
            error = .configuration
            return
        }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            let session = try await auth.verifyEmailCode(email: email, code: code)
            await onAuthenticated(session)
        } catch {
            present(error)
        }
    }

    func resendCode() async {
        guard resendRemaining == 0, !isBusy else { return }
        await sendCode()
    }

    func changeEmail() {
        stage = .email
        code = ""
        error = nil
        countdownTask?.cancel()
        resendRemaining = 0
    }

    func signInWithApple() async {
        guard !isBusy, !appleInProgress else { return }
        appleInProgress = true
        error = nil
        defer { appleInProgress = false }
        do {
            let credential = try await apple.signIn()
            guard let auth else { throw AircncError(.configuration) }
            let session = try await auth.signInWithApple(idToken: credential.idToken, nonce: credential.nonce)
            await onAuthenticated(session)
        } catch {
            let presentation = (error as? AircncError).map { AUTHErrorPresentation($0.kind) }
                ?? AUTHErrorPresentation(AircncErrorClassifier.transport(error).kind)
            if presentation != .cancelled { self.error = presentation }
        }
    }

    func consumePendingLinkError(_ presentation: AUTHErrorPresentation?) {
        guard let presentation else { return }
        error = presentation
    }

    private func startResendCountdown() {
        countdownTask?.cancel()
        resendRemaining = 30
        countdownTask = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, self.resendRemaining > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                self.resendRemaining -= 1
            }
        }
    }

    private func present(_ error: Error) {
        if let aircnc = error as? AircncError {
            self.error = AUTHErrorPresentation(aircnc.kind)
        } else {
            self.error = AUTHErrorPresentation(AircncErrorClassifier.transport(error).kind)
        }
    }
}

struct AuthFlowView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model: AuthFlowModel

    init() {
        // The environment object is installed before body evaluation; this
        // placeholder is replaced in `.onAppear` by configureIfNeeded.
        _model = StateObject(wrappedValue: AuthFlowModel(auth: nil, emailLinks: nil, onAuthenticated: { _ in }))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    HPBrand(compact: true)
                    Spacer()
                    HPLanguageToggle()
                }

                Button {
                    app.screen = .welcome
                } label: {
                    Label(app.text(.commonBack), systemImage: "chevron.left")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(Color.hpGreen)
                .accessibilityIdentifier("auth.back")

                VStack(alignment: .leading, spacing: 8) {
                    Label(app.text(.welcomeEyebrow), systemImage: "sparkle")
                        .font(.system(size: 9, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(Color.hpGreen)
                    Text(app.text(model.stage == .email ? .authTitle : .authCodeTitle))
                        .font(.system(size: app.language == .zhHans ? 28 : 32, weight: .semibold, design: .rounded))
                        .tracking(-0.8)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("auth.title")
                    Text(app.text(model.stage == .email ? .authSubtitle : .authCodeSubtitle)
                        .replacingOccurrences(of: "{email}", with: model.email))
                        .font(.caption)
                        .foregroundStyle(Color.hpMuted)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !app.session.isConfigured || app.launchConfigurationError {
                    HPStatePanel(
                        title: app.text(.authConfigurationTitle),
                        message: app.text(.authConfigurationBody),
                        icon: "lock.trianglebadge.exclamationmark.fill",
                        tone: .warning
                    )
                    .accessibilityIdentifier("auth.configuration")
                    Button(app.text(.commonBack)) { app.screen = .welcome }
                        .buttonStyle(HPSecondaryButtonStyle())
                } else {
                    formContent
                }

                Text(app.text(.authEmailLinkHint))
                    .font(.caption2)
                    .foregroundStyle(Color.hpSubtle)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("auth.email-link-hint")

                if ProcessInfo.processInfo.environment["AIRCNC_SHOW_DEV_HINT"] == "1" {
                    Text(app.text(.authDevHint))
                        .font(.caption2)
                        .foregroundStyle(Color.hpSubtle)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
        }
        .background(Color.hpCanvas)
        .onAppear { configureIfNeeded() }
        .onReceive(app.$pendingLinkError) { pending in
            guard let pending else { return }
            model.consumePendingLinkError(pending)
            app.pendingLinkError = nil
        }
    }

    @ViewBuilder
    private var formContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.stage == .email {
                VStack(alignment: .leading, spacing: 7) {
                    Text(app.text(.commonEmail)).font(.caption.weight(.semibold))
                    TextField(app.text(.authEmailPlaceholder), text: $model.email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.continue)
                        .padding(13)
                        .background(Color.hpPaper)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.hpLine))
                        .accessibilityIdentifier("auth.email")
                }

                if let error = model.error {
                    errorText(error)
                }

                Button {
                    Task { await model.sendCode() }
                } label: {
                    buttonLabel(model.isBusy ? .commonLoading : .authSendCode, showProgress: model.isBusy)
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .disabled(model.isBusy)
                .accessibilityIdentifier("auth.send-code")
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    Text(app.text(.authCodeLabel)).font(.caption.weight(.semibold))
                    TextField(app.text(.authCodePlaceholder), text: $model.code)
                        .textContentType(.oneTimeCode)
                        .keyboardType(.numberPad)
                        .submitLabel(.done)
                        .padding(13)
                        .background(Color.hpPaper)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.hpGreen.opacity(0.45)))
                        .accessibilityIdentifier("auth.code")
                        .onChange(of: model.code) { _, newValue in
                            let filtered = AuthInputValidator.normalizedCode(newValue)
                            if filtered != newValue { model.code = filtered }
                        }
                }

                if let error = model.error {
                    errorText(error)
                }

                Button {
                    Task { await model.verifyCode() }
                } label: {
                    buttonLabel(model.isBusy ? .commonLoading : .authVerify, showProgress: model.isBusy)
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .disabled(model.isBusy)
                .accessibilityIdentifier("auth.verify")

                HStack(spacing: 12) {
                    Button(app.text(.authChangeEmail)) { model.changeEmail() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.hpGreen)
                        .frame(minHeight: 40)
                        .accessibilityIdentifier("auth.change-email")
                    Spacer()
                    Button {
                        Task { await model.resendCode() }
                    } label: {
                        Text(model.resendRemaining > 0
                             ? app.text(.authResendIn).replacingOccurrences(of: "{seconds}", with: "\(model.resendRemaining)")
                             : app.text(.authResend))
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(model.resendRemaining > 0 ? Color.hpSubtle : Color.hpGreen)
                    .disabled(model.resendRemaining > 0 || model.isBusy)
                    .frame(minHeight: 40)
                    .accessibilityIdentifier("auth.resend")
                }
            }

            HStack(spacing: 10) {
                Rectangle().fill(Color.hpLine).frame(height: 1)
                Text(app.text(.authOr)).font(.caption2).foregroundStyle(Color.hpSubtle)
                Rectangle().fill(Color.hpLine).frame(height: 1)
            }

            Button {
                Task { await model.signInWithApple() }
            } label: {
                HStack(spacing: 8) {
                    if model.appleInProgress {
                        ProgressView().tint(Color.hpInk)
                    } else {
                        Image(systemName: "apple.logo")
                    }
                    Text(app.text(.authApple))
                }
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .disabled(model.appleInProgress || model.isBusy)
            .accessibilityIdentifier("auth.apple")
        }
        .hpCard(padding: 18)
    }

    private func buttonLabel(_ key: CopyKey, showProgress: Bool) -> some View {
        HStack(spacing: 9) {
            if showProgress { ProgressView().tint(.white) }
            Text(app.text(key))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.82)
    }

    private func errorText(_ error: AUTHErrorPresentation) -> some View {
        Text(app.text(copyKey(for: error)))
            .font(.caption)
            .foregroundStyle(Color.hpRed)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("auth.error")
    }

    private func copyKey(for error: AUTHErrorPresentation) -> CopyKey {
        switch error {
        case .invalidEmail: .authErrorEmail
        case .invalidCode: .authErrorCode
        case .rateLimited: .authErrorRateLimit
        case .network: .authErrorNetwork
        case .configuration: .authConfigurationBody
        case .invalidCredentials: .authErrorInvalid
        case .forbidden: .authErrorForbidden
        case .server, .unavailable: .authErrorServer
        case .cancelled: .authErrorInvalid
        }
    }

    private func configureIfNeeded() {
        // StateObject preserves the model across language-driven body updates.
        // We can identify the unconfigured placeholder by its nil auth only if
        // the real session has auth; use a one-time associated configuration.
        guard !configured else { return }
        configured = true
        let session = app.session
        model.configure(auth: session.auth, emailLinks: session.emailLinks, apple: session.apple) { newSession in
            await session.activate(newSession)
            app.didCompleteAuthentication()
        }
        model.consumePendingLinkError(app.pendingLinkError)
        app.pendingLinkError = nil
    }

    @State private var configured = false
}

extension AuthFlowModel {
    func configure(
        auth: AuthServicing?,
        emailLinks: EmailLinkCoordinator?,
        apple: AppleSignInCoordinating? = nil,
        onAuthenticated: @escaping (AuthSession) async -> Void
    ) {
        guard self.auth == nil else { return }
        self.auth = auth
        self.emailLinks = emailLinks
        if let apple { self.apple = apple }
        self.onAuthenticated = onAuthenticated
    }
}
