import SwiftUI

struct InvitationLandingView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model: InvitationLandingModel

    let onGoHome: () -> Void

    init(
        initialToken: String?,
        service: InvitationDataServicing,
        auth: AuthServicing? = nil,
        onVerified: ((AuthSession) async -> Void)? = nil,
        authenticatedTokenProvider: @escaping () async throws -> String,
        onAccepted: @escaping (AcceptedInvitation) async -> Void,
        onGoHome: @escaping () -> Void
    ) {
        self.onGoHome = onGoHome
        _model = StateObject(wrappedValue: InvitationLandingModel(
            initialToken: initialToken,
            service: service,
            auth: auth,
            onVerified: onVerified,
            authenticatedTokenProvider: authenticatedTokenProvider,
            onAccepted: onAccepted
        ))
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
                    app.screen = app.session.phase == .authenticated ? .home : .welcome
                } label: {
                    Label(app.text(.commonBack), systemImage: "chevron.left")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(Color.hpGreen)
                .accessibilityIdentifier("invitation.back")

                header
                content
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color.hpCanvas)
        .tint(Color.hpGreen)
        .accessibilityIdentifier("invitation.landing")
        .task(id: app.pendingInvitationToken) {
            model.synchronize(token: app.pendingInvitationToken)
            guard model.canPreview else { return }
            await model.previewInvitation()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(app.text(.invitationLandingEyebrow), systemImage: "key.fill")
                .font(.system(size: 9, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(Color.hpGreen)
            Text(app.text(.invitationLandingTitle))
                .font(.system(size: app.language == .zhHans ? 28 : 32, weight: .semibold, design: .rounded))
                .tracking(-0.6)
                .fixedSize(horizontal: false, vertical: true)
            Text(app.text(.invitationLandingBody))
                .font(.caption)
                .foregroundStyle(Color.hpMuted)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.stage {
        case .idle, .loading:
            codeCard(showPreviewButton: true)
            if model.stage == .loading {
                ProgressView(app.text(.commonLoading))
                    .tint(Color.hpGreen)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("invitation.preview-loading")
            }
        case let .preview(preview):
            previewCard(preview)
        case .accepting:
            ProgressView(app.text(.invitationAccepting))
                .tint(Color.hpGreen)
                .frame(maxWidth: .infinity, minHeight: 100)
                .accessibilityIdentifier("invitation.accepting")
        case .accepted:
            acceptedCard
        case let .terminal(status):
            terminalCard(status)
        case let .error(error):
            codeCard(showPreviewButton: false)
            errorPanel(error)
            if error == .emailMismatch {
                if model.verificationStage == .hidden {
                    Button {
                        model.beginEmailVerification(prefilledEmail: app.session.userEmail)
                    } label: {
                        Label(app.text(.invitationVerifyAnotherEmail), systemImage: "envelope.badge.shield.half.filled")
                            .font(.caption.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(HPSecondaryButtonStyle())
                    .accessibilityIdentifier("invitation.verify-invited-email")
                } else {
                    emailVerificationCard
                }
            }
        }
    }

    private func codeCard(showPreviewButton: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(app.text(.invitationCodeEntry)).font(.headline)
            TextField(app.text(.invitationCodePlaceholder), text: $model.code)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.none)
                .padding(13)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.hpLine))
                .accessibilityIdentifier("invitation.code-field")
            if showPreviewButton {
                Button {
                    Task { await model.previewInvitation() }
                } label: {
                    Text(app.text(.invitationPreviewAction))
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .disabled(!model.canPreview)
                .accessibilityIdentifier("invitation.preview-button")
            }
        }
        .hpCard(padding: 18)
    }

    private func previewCard(_ preview: InvitationPreview) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                Text(app.text(.invitationInvitedTo))
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(Color.hpGreen)
                Text(preview.locationSummary.isEmpty ? app.text(.invitationLandingTitle) : preview.locationSummary)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("invitation.preview-location")
                if let hint = preview.invitedEmailHint {
                    Label(hint, systemImage: "envelope.fill")
                        .font(.caption)
                        .foregroundStyle(Color.hpMuted)
                        .accessibilityIdentifier("invitation.preview-email-hint")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(15)
            .background(Color.hpGreenSoft.opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: 13))

            if let offer = preview.offer {
                RentalOfferConfirmationCard(
                    offer: offer,
                    language: app.language,
                    confirmed: $model.confirmedTerms
                )
            }

            if let error = model.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.hpRed)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("invitation.offer-error")
            }

            if app.session.phase == .authenticated {
                Button {
                    Task { await model.accept() }
                } label: {
                    Text(preview.offer == nil ? app.text(.invitationAccept) : RentalOfferCopy.text(app.language, zh: "接受并建立租赁关系", en: "Accept and connect tenancy"))
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .disabled(!model.canAccept)
                .opacity(model.canAccept ? 1 : 0.5)
                .accessibilityIdentifier("invitation.accept-button")

                if preview.offer != nil {
                    Button(role: .destructive) {
                        Task { await model.decline(language: app.language) }
                    } label: {
                        Text(RentalOfferCopy.text(app.language, zh: "拒绝此要约", en: "Decline offer"))
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .disabled(model.isDeclining)
                    .accessibilityIdentifier("invitation.decline-offer-button")
                }

                if let email = app.session.userEmail {
                    Text(email)
                        .font(.caption2)
                        .foregroundStyle(Color.hpMuted)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(app.text(.invitationWrongAccountHelp))
                        .font(.caption2)
                        .foregroundStyle(Color.hpMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Button {
                    app.openAuthentication()
                } label: {
                    Text(app.text(.invitationContinueSignIn))
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .accessibilityIdentifier("invitation.sign-in-button")
            }

            if model.verificationStage != .hidden {
                emailVerificationCard
            } else {
                Button {
                    model.beginEmailVerification(prefilledEmail: app.session.userEmail)
                } label: {
                    Label(app.text(.invitationEmailCodeTitle), systemImage: "envelope.badge.shield.half.filled")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .foregroundStyle(Color.hpGreen)
                .accessibilityIdentifier("invitation.use-code")
            }

            Button {
                model.resetForAnotherCode()
            } label: {
                Text(app.text(.invitationCodeEntry))
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 38)
            }
            .foregroundStyle(Color.hpGreen)
            .accessibilityIdentifier("invitation.another-code")
        }
        .hpCard(padding: 18)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("invitation.preview-card")
    }

    private var emailVerificationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(app.text(.invitationEmailCodeTitle))
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.hpGreen)
            if model.verificationStage == .email {
                verificationEmailFields
            } else {
                verificationCodeFields
            }
            if let error = model.verificationError {
                Text(app.text(verificationCopyKey(for: error)))
                    .font(.caption2)
                    .foregroundStyle(Color.hpRed)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("invitation.verification-error")
            }
            Button { model.cancelEmailVerification() } label: {
                Text(app.text(.commonCancel)).font(.caption2)
            }
        }
        .padding(13)
        .background(Color.hpGreenSoft.opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("invitation.email-verification")
    }

    private var verificationEmailFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(app.text(.commonEmail), text: $model.verificationEmail)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.emailAddress)
                .padding(12)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.hpLine))
                .accessibilityIdentifier("invitation.verify-email")
            Button {
                Task { await model.sendVerificationCode() }
            } label: {
                Text(app.text(model.isVerifying ? .invitationSendingEmail : .invitationSendCodeToContinue))
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .disabled(model.isVerifying)
            .accessibilityIdentifier("invitation.send-code")
        }
    }

    private var verificationCodeFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(app.text(.invitationEmailCodeBody, replacing: ["email": model.verificationEmail]))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
            TextField(app.text(.authCodePlaceholder), text: $model.verificationCode)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .padding(12)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.hpLine))
                .accessibilityIdentifier("invitation.verify-code")
            Button {
                Task { await model.verifyEmailCode() }
            } label: {
                Text(app.text(model.isVerifying ? .invitationVerifying : .invitationVerifyAndAccept))
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .disabled(model.isVerifying)
            .accessibilityIdentifier("invitation.verify-and-accept")
            Button {
                Task { await model.sendVerificationCode() }
            } label: {
                Text(app.text(.invitationSendAgain))
                    .font(.caption2.weight(.semibold))
            }
            .disabled(model.isVerifying)
        }
    }

    private func verificationCopyKey(for error: AUTHErrorPresentation) -> CopyKey {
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

    private var acceptedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 42))
                .foregroundStyle(Color.hpGreen)
            Text(app.text(.invitationAcceptedTitle)).font(.title2.bold())
            Text(app.text(.invitationAcceptedBody))
                .font(.caption)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
            if let accepted = model.accepted {
                Text(accepted.unitName?.nilIfEmpty ?? accepted.propertyName)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("invitation.accepted-unit")
            }
            Button { onGoHome() } label: { Text(app.text(.invitationGoHome)) }
                .buttonStyle(HPPrimaryButtonStyle())
                .accessibilityIdentifier("invitation.go-home")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hpCard(padding: 20)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("invitation.accepted-card")
    }

    private func terminalCard(_ status: InvitationStatus) -> some View {
        let content = terminalCopy(status)
        return VStack(alignment: .leading, spacing: 12) {
            HPStatePanel(
                title: app.text(content.title),
                message: app.text(content.body),
                icon: status == .notFound ? "questionmark.folder.fill" : "clock.badge.exclamationmark.fill",
                tone: .warning
            )
            .accessibilityIdentifier("invitation.terminal.\(status.rawValue)")
            if status == .accepted {
                Button { onGoHome() } label: {
                    Text(app.text(.invitationAcceptedViewHome))
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .accessibilityIdentifier("invitation.view-home")
            }
            Button {
                model.resetForAnotherCode()
            } label: {
                Text(app.text(.invitationCodeEntry))
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .accessibilityIdentifier("invitation.enter-another-code")
        }
    }

    private func errorPanel(_ error: InvitationError) -> some View {
        let message: CopyKey
        let title: CopyKey
        switch error {
        case .emailMismatch:
            title = .invitationMismatchTitle
            message = .invitationMismatchBody
        case .unauthorized:
            title = .invitationLandingTitle
            message = .invitationContinueSignIn
        case .invalidCode:
            title = .invitationNotFoundTitle
            message = .invitationNotFoundBody
        case .network:
            title = .galleryErrorTitle
            message = .authErrorNetwork
        default:
            title = .galleryErrorTitle
            message = .invitationActionError
        }
        return HPStatePanel(
            title: app.text(title),
            message: app.text(message),
            icon: "exclamationmark.triangle.fill",
            tone: .danger
        )
        .accessibilityIdentifier("invitation.error")
    }

    private func terminalCopy(_ status: InvitationStatus) -> (title: CopyKey, body: CopyKey) {
        switch status {
        case .expired: (.invitationExpiredTitle, .invitationExpiredBody)
        case .revoked: (.invitationRevokedTitle, .invitationRevokedBody)
        case .accepted: (.invitationUsedTitle, .invitationUsedBody)
        default: (.invitationNotFoundTitle, .invitationNotFoundBody)
        }
    }
}

private struct RentalOfferConfirmationCard: View {
    let offer: RentalOfferPreview
    let language: AppLanguage
    @Binding var confirmed: Bool

    private var zh: Bool { language == .zhHans }
    private var terms: RentalOfferTerms { offer.terms }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(zh ? "出租要约" : "Rental offer")
                .font(.headline)
                .foregroundStyle(Color.hpGreen)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(terms.monthlyRent.map { String(format: "%.2f", $0) } ?? "—")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                Text(terms.currency ?? "USD").font(.caption.weight(.semibold))
                Text(zh ? "/ 月" : "/ month").font(.caption).foregroundStyle(Color.hpMuted)
            }
            offerRow(zh ? "押金" : "Deposit", terms.deposit.map { String(format: "%.2f", $0) })
            offerRow(zh ? "租期开始" : "Starts", terms.startsOn)
            offerRow(zh ? "租期结束" : "Ends", terms.endsOn)
            if let note = terms.paymentNote?.nilIfEmpty {
                offerRow(zh ? "付款说明" : "Payment notes", note)
            }
            if let additional = terms.additionalTerms?.nilIfEmpty {
                offerRow(zh ? "补充约定" : "Additional terms", additional)
            }
            if let rules = offer.rules {
                Divider()
                Text(zh ? "房屋规则 · 版本 \(rules.version ?? 0)" : "House rules · v\(rules.version ?? 0)")
                    .font(.subheadline.weight(.bold))
                Text(rules.title ?? "").font(.caption.weight(.semibold))
                Text(rules.body ?? "")
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("invitation.rules-body")
            }
            Button {
                confirmed.toggle()
            } label: {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: confirmed ? "checkmark.square.fill" : "square")
                        .foregroundStyle(confirmed ? Color.hpGreen : Color.hpMuted)
                    Text(zh ? "我已阅读并同意以上租赁要点和房屋规则，确认建立租赁关系。" : "I have read and agree to these rental terms and house rules, and confirm the tenancy.")
                        .font(.caption.weight(.semibold))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("invitation.confirm-terms")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.hpLine))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("invitation.offer-card")
    }

    @ViewBuilder
    private func offerRow(_ label: String, _ value: String?) -> some View {
        if let value = value?.nilIfEmpty {
            HStack(alignment: .top, spacing: 10) {
                Text(label).font(.caption).foregroundStyle(Color.hpMuted).frame(width: 76, alignment: .leading)
                Text(value).font(.caption.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
