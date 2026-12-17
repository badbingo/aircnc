import SwiftUI

struct TenantAccessView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: TenantAccessModel
    @State private var email = ""
    @State private var role: InvitationRole = .tenant
    @State private var expiry: InvitationExpiry = .sevenDays
    @State private var pendingRevoke: UnitInvitation?
    @State private var pendingMemberRemoval: InvitationTenant?
    @State private var pendingEndTenancy: TenancyRecord?
    @State private var closeGuard = UnsavedFormCloseGuard()
    @State private var savedComposer = InvitationComposerSnapshot()
    @FocusState private var focusedField: String?

    private struct InvitationComposerSnapshot: Equatable {
        var email = ""
        var role: InvitationRole = .tenant
        var expiry: InvitationExpiry = .sevenDays
        var tenancyID = ""
        var offerMode = false
        var rent = ""
        var currency = "USD"
        var deposit = ""
        var hasStartDate = false
        var startsOn = Date()
        var hasEndDate = false
        var endsOn = Date()
        var paymentNote = ""
        var additionalTerms = ""
        var ruleTitle = ""
        var ruleBody = ""
    }

    private var composerSnapshot: InvitationComposerSnapshot {
        InvitationComposerSnapshot(
            email: email, role: role, expiry: expiry, tenancyID: model.selectedTenancyId,
            offerMode: model.offerMode, rent: model.monthlyRent, currency: model.currency,
            deposit: model.deposit, hasStartDate: model.hasStartDate, startsOn: model.startsOn,
            hasEndDate: model.hasEndDate, endsOn: model.endsOn, paymentNote: model.paymentNote,
            additionalTerms: model.additionalTerms, ruleTitle: model.ruleTitle, ruleBody: model.ruleBody
        )
    }

    private var hasUnsavedInvitation: Bool { composerSnapshot != savedComposer }

    let unitName: String?
    let propertyName: String

    init(
        propertyId: String,
        unitId: String? = nil,
        unitName: String? = nil,
        propertyName: String = "",
        service: InvitationDataServicing,
        auth: AuthServicing? = nil,
        tokenProvider: @escaping () async throws -> String,
        onLifecycleChange: (() -> Void)? = nil
    ) {
        self.unitName = unitName?.nilIfEmpty
        self.propertyName = propertyName
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-uiTestAuth"),
           let index = arguments.firstIndex(of: "-uiInvitationEmail"),
           index + 1 < arguments.count {
            _email = State(initialValue: arguments[index + 1])
        } else {
            _email = State(initialValue: "")
        }
        #else
        _email = State(initialValue: "")
        #endif
        _model = StateObject(wrappedValue: TenantAccessModel(
            propertyId: propertyId,
            unitId: unitId,
            service: service,
            auth: auth,
            tokenProvider: tokenProvider,
            onLifecycleChange: onLifecycleChange
        ))
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(unitName ?? propertyName)
                        .font(.title3.bold())
                        .fixedSize(horizontal: false, vertical: true)
                    Text(app.text(.invitationSubtitle))
                        .font(.caption)
                        .foregroundStyle(Color.hpMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let error = model.error {
                    errorPanel(error)
                }
                if let notice = model.notice {
                    Label(app.text(notice), systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.hpGreen)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("invitation.notice")
                }

                createCard.frame(maxWidth: .infinity, alignment: .leading)
                if model.createdLink != nil {
                    createdLinkSection
                }
                membersCard.frame(maxWidth: .infinity, alignment: .leading)
                invitationsCard.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
        }
        .background(Color.hpCanvas)
        .tint(Color.hpGreen)
        .navigationTitle(app.text(.invitationTitle))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(hasUnsavedInvitation || model.isWorking)
        .unsavedFormCloseAlert($closeGuard, language: app.language)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(app.text(.commonBack)) {
                    closeGuard.requestClose(isDirty: hasUnsavedInvitation, isSaving: model.isWorking) { dismiss() }
                }
                .disabled(model.isWorking)
                .accessibilityIdentifier("invitation.back")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(app.text(.commonDone)) { focusedField = nil }
                    .accessibilityIdentifier("invitation.keyboard-done")
            }
        }
        .onChange(of: model.createdLink) { _, link in
            guard link != nil else { return }
            withAnimation(.easeOut(duration: 0.2)) { scrollProxy.scrollTo("invitation-created-link", anchor: .center) }
        }
        .refreshable { await model.load() }
        .task {
            await model.load()
            if !hasUnsavedInvitation { savedComposer = composerSnapshot }
        }
        }
    }

    @ViewBuilder
    private var createdLinkSection: some View {
        if let link = model.createdLink {
            createdLinkCard(link)
                .id("invitation-created-link")
        }
    }

    private var createCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(app.text(.invitationCreate)).font(.headline)
            VStack(alignment: .leading, spacing: 7) {
                Text(app.text(.invitationEmail)).font(.caption.weight(.semibold))
                TextField(app.text(.invitationEmailPlaceholder), text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: "email")
                    .padding(12)
                    .background(Color(hex: 0xfbfcf8))
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.hpLine))
                    .accessibilityIdentifier("invitation.email-field")
            }

            Picker(RentalOfferCopy.text(app.language, zh: "邀请类型", en: "Invitation type"), selection: $model.offerMode) {
                Text(RentalOfferCopy.text(app.language, zh: "居住访问", en: "Resident access")).tag(false)
                Text(RentalOfferCopy.text(app.language, zh: "出租要约", en: "Rental offer")).tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("invitation.offer-mode")
            Text(RentalOfferCopy.text(
                app.language,
                zh: model.offerMode
                    ? "用于正式招租：包含租金、押金、租期和房屋规则；房客必须查看并接受这份固定版本。"
                    : (model.unitId == nil
                       ? "仅开通该住宅的房客访问，不包含租金、租期、押金或规则接受快照；正式招租请选择出租要约。"
                       : "仅开通该单元的房客访问，不包含租金、租期、押金或规则接受快照；正式招租请选择出租要约。"),
                en: model.offerMode
                    ? "For a real tenancy: rent, deposit, lease dates and house rules. The tenant must review and accept this exact snapshot."
                    : (model.unitId == nil
                       ? "Grants home access only, without rent, lease dates, deposit or a rules-acceptance snapshot. Use Rental offer for a real tenancy."
                       : "Grants unit access only, without rent, lease dates, deposit or a rules-acceptance snapshot. Use Rental offer for a real tenancy.")
            ))
            .font(.caption2)
            .foregroundStyle(Color.hpMuted)
            .fixedSize(horizontal: false, vertical: true)

            if model.offerMode { offerEditor }

            Picker(app.text(.invitationRole), selection: $role) {
                Text(app.text(.invitationRoleTenant)).tag(InvitationRole.tenant)
                Text(app.text(.invitationRoleCoTenant)).tag(InvitationRole.coTenant)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("invitation.role-picker")
            Text(app.text(.invitationRoleHelp))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)

            Picker(app.text(.invitationExpires), selection: $expiry) {
                Text(app.text(.invitationExpiry7Days)).tag(InvitationExpiry.sevenDays)
                Text(app.text(.invitationExpiry30Days)).tag(InvitationExpiry.thirtyDays)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("invitation.expiry-picker")
            Text(app.text(.invitationExpiryHelp))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
            if role == .coTenant && !model.activeTenancies.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text(app.text(.homeSelectedUnit)).font(.caption.weight(.semibold))
                    Picker(app.text(.homeSelectedUnit), selection: $model.selectedTenancyId) {
                        Text(app.text(.invitationCreate)).tag("")
                        ForEach(model.activeTenancies) { tenancy in
                            Text(String(tenancy.id.prefix(8))).tag(tenancy.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("invitation.tenancy-picker")
                }
            }

            Button {
                Task {
                    let success = model.offerMode
                        ? await model.createRentalOffer(email: email, role: role, expiry: expiry)
                        : await model.createInvitation(email: email, role: role, expiry: expiry)
                    if success {
                        email = ""
                        model.ruleBody = ""
                        savedComposer = composerSnapshot
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if model.isWorking { ProgressView().tint(.white) }
                    Text(model.offerMode
                         ? RentalOfferCopy.text(app.language, zh: "发送出租要约", en: "Send rental offer")
                         : app.text(model.isWorking ? .invitationSendingEmail : .invitationSendEmail))
                }
            }
            .buttonStyle(HPPrimaryButtonStyle())
            .disabled(model.isWorking || !AuthInputValidator.isValidEmail(email))
            .accessibilityIdentifier("invitation.create-button")
        }
        .hpCard(padding: 17)
    }

    private var offerEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                offerTextField(RentalOfferCopy.text(app.language, zh: "月租", en: "Monthly rent"), text: $model.monthlyRent, keyboard: .decimalPad, id: "rent")
                offerTextField(RentalOfferCopy.text(app.language, zh: "押金", en: "Deposit"), text: $model.deposit, keyboard: .decimalPad, id: "deposit")
            }
            HStack(spacing: 8) {
                offerTextField(RentalOfferCopy.text(app.language, zh: "币种", en: "Currency"), text: $model.currency, keyboard: .asciiCapable, id: "currency")
                    .frame(maxWidth: 90)
                Text(RentalOfferCopy.text(app.language, zh: "日期留空表示未约定；结束日期不能早于开始日期。", en: "Leave dates blank if not agreed. End must not precede start."))
                    .font(.caption2).foregroundStyle(Color.hpMuted)
            }
            Toggle(RentalOfferCopy.text(app.language, zh: "约定开始日期", en: "Set start date"), isOn: $model.hasStartDate)
                .font(.caption)
                .accessibilityIdentifier("offer.start-date-toggle")
            if model.hasStartDate {
                DatePicker("", selection: $model.startsOn, displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .labelsHidden()
                    .accessibilityIdentifier("offer.start-date")
            }
            Toggle(RentalOfferCopy.text(app.language, zh: "约定结束日期", en: "Set end date"), isOn: $model.hasEndDate)
                .font(.caption)
                .accessibilityIdentifier("offer.end-date-toggle")
            if model.hasEndDate {
                DatePicker("", selection: $model.endsOn, in: model.startsOn..., displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .labelsHidden()
                    .accessibilityIdentifier("offer.end-date")
            }
            offerTextField(RentalOfferCopy.text(app.language, zh: "付款说明（可选）", en: "Payment notes (optional)"), text: $model.paymentNote, keyboard: .default, id: "payment-note")
            offerTextField(RentalOfferCopy.text(app.language, zh: "补充约定（可选）", en: "Additional terms (optional)"), text: $model.additionalTerms, keyboard: .default, id: "additional-terms")
            offerTextField(RentalOfferCopy.text(app.language, zh: "规则标题", en: "Rules title"), text: $model.ruleTitle, keyboard: .default, id: "rules-title")
            VStack(alignment: .leading, spacing: 6) {
                Text(RentalOfferCopy.text(app.language, zh: "房屋规则正文", en: "House rules body"))
                    .font(.caption.weight(.semibold))
                TextEditor(text: $model.ruleBody)
                    .focused($focusedField, equals: "rules-body")
                    .frame(minHeight: 100)
                    .padding(7)
                    .scrollContentBackground(.hidden)
                    .background(Color(hex: 0xfbfcf8))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hpLine))
                    .accessibilityIdentifier("offer.rules-body")
                Text(RentalOfferCopy.text(app.language, zh: "留空则使用该 Unit 当前最新规则；从未发布规则时必须填写。发送后条款和规则形成不可变快照。", en: "Leave blank to use the current rules. If none exist, enter them here. Sent terms and rules become an immutable snapshot."))
                    .font(.caption2).foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(11)
        .background(Color.hpGreenSoft.opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func offerTextField(_ title: String, text: Binding<String>, keyboard: UIKeyboardType, id: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption2.weight(.semibold))
            TextField(title, text: text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedField, equals: id)
                .padding(10)
                .background(Color(hex: 0xfbfcf8))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hpLine))
                .accessibilityIdentifier("offer.\(id)")
        }
    }

    private func createdLinkCard(_ link: URL) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(app.text(.invitationCreated), systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.hpGreen)
                .fixedSize(horizontal: false, vertical: true)
            if model.createdOffer {
                Text(RentalOfferCopy.text(app.language, zh: "租金、租期、补充约定与房屋规则快照已随要约保存。请将链接发给房客确认。", en: "The rent, lease dates, additional terms, and house-rules snapshot are saved with this offer. Send the link to your tenant for confirmation."))
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("offer.snapshot-saved")
            }
            emailRequestStatus
            if model.emailRequestState == .requested
                || model.emailRequestState == .failed
                || model.emailRequestState == .rateLimited {
                Text(app.text(.invitationEmailDeliveryHelp))
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.emailRequestState == .requested
                || model.emailRequestState == .failed
                || model.emailRequestState == .rateLimited {
                Button {
                    Task { await model.resendCreatedInvitationEmail() }
                } label: {
                    Label(app.text(.invitationSendAgain), systemImage: "envelope.fill")
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .disabled(model.isWorking)
                .accessibilityIdentifier("invitation.resend-email")
            }
            Button {
                model.copyCreatedLink()
            } label: {
                Label(app.text(model.copied ? .invitationCopied : .invitationCopyToSend), systemImage: "doc.on.doc")
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .accessibilityIdentifier("invitation.copy-link")
            Text(app.text(.invitationManualLinkHelp))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .hpCard(padding: 17)
        .overlay(RoundedRectangle(cornerRadius: HPRadius.card).stroke(Color.hpGreen.opacity(0.45)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("invitation.created-card")
    }

    @ViewBuilder
    private var emailRequestStatus: some View {
        switch model.emailRequestState {
        case .idle, .sending:
            HStack(spacing: 8) {
                ProgressView().tint(Color.hpGreen)
                Text(app.text(.invitationSendingEmail))
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
            }
            .accessibilityIdentifier("invitation.email-sending")
        case .requested:
            Label(app.text(.invitationEmailRequested), systemImage: "envelope.fill")
                .font(.caption2)
                .foregroundStyle(Color.hpGreen)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("invitation.email-requested")
        case .failed:
            Text(app.text(.invitationEmailFailed))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("invitation.email-failed")
        case .rateLimited:
            Text(app.text(.invitationEmailRateLimited))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("invitation.email-rate-limited")
        }
    }

    private var membersCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(app.text(.invitationMembersTitle)).font(.headline)
            if model.tenants.isEmpty {
                Text(app.text(.invitationNoMembers))
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("invitation.no-members")
            } else {
                ForEach(model.tenants) { tenant in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "person.fill")
                            .foregroundStyle(Color.hpGreen)
                            .frame(width: 30, height: 30)
                            .background(Color.hpGreenSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tenant.member.role == "co_tenant"
                                 ? app.text(.invitationRoleCoTenant)
                                 : app.text(.invitationRoleTenant))
                                .font(.caption.weight(.semibold))
                            Text(app.text(.invitationStatusAccepted))
                                .font(.caption2)
                                .foregroundStyle(Color.hpMuted)
                        }
                        Spacer(minLength: 6)
                        if pendingMemberRemoval?.id == tenant.id {
                            confirmationButtons(
                                confirmID: "invitation.remove-member.confirm",
                                action: {
                                    pendingMemberRemoval = nil
                                    Task { await model.removeMember(tenant) }
                                },
                                cancel: { pendingMemberRemoval = nil }
                            )
                        } else {
                            Button(app.text(.invitationRemoveMember)) {
                                withAnimation { pendingMemberRemoval = tenant }
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.hpRed)
                            .accessibilityIdentifier("invitation.remove-member.\(tenant.id)")
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
            ForEach(model.activeTenancies) { tenancy in
                HStack {
                    leaseLabel
                        .font(.caption2)
                        .foregroundStyle(Color.hpMuted)
                    Spacer()
                    if pendingEndTenancy?.id == tenancy.id {
                        confirmationButtons(
                            confirmID: "invitation.end-tenancy.confirm",
                            action: {
                                pendingEndTenancy = nil
                                Task { await model.endTenancy(tenancy) }
                            },
                            cancel: { pendingEndTenancy = nil }
                        )
                    } else {
                        Button(app.text(.invitationEndTenancy)) {
                            withAnimation { pendingEndTenancy = tenancy }
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.hpRed)
                        .accessibilityIdentifier("invitation.end-tenancy.\(tenancy.id)")
                    }
                }
            }
        }
        .hpCard(padding: 17)
    }

    private var leaseLabel: Text {
        if let unitName {
            return Text(app.text(.invitationDisplayLeaseWithUnit, replacing: ["unit": unitName]))
        }
        return Text(app.text(.invitationDisplayLease))
    }

    private var invitationsCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(app.text(.invitationTitle)).font(.headline)
            if model.isLoading && model.invitations.isEmpty {
                ProgressView().tint(Color.hpGreen)
            } else if model.invitations.isEmpty {
                Text(model.unitId == nil
                     ? L10n.text(app.language, zh: "该住宅还没有邀请。", en: "No invitations for this home yet.")
                     : app.text(.invitationEmpty))
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(model.invitations) { invitation in
                    invitationRow(invitation)
                }
            }
        }
        .hpCard(padding: 17)
    }

    private func invitationRow(_ invitation: UnitInvitation) -> some View {
        let status = invitation.displayStatus()
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 9) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(invitation.email)
                        .font(.caption.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(invitation.role == "co_tenant"
                         ? app.text(.invitationRoleCoTenant)
                         : app.text(.invitationRoleTenant))
                        .font(.caption2)
                        .foregroundStyle(Color.hpMuted)
                }
                Spacer(minLength: 6)
                HPBadge(text: statusText(status), tone: statusTone(status))
            }
            HStack {
                if let expiresAt = invitation.expiresAt, let date = UnitInvitation.date(expiresAt) {
                    Text("\(app.text(.invitationExpires)) \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 9))
                        .foregroundStyle(Color.hpSubtle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if status == .pending {
                    if pendingRevoke?.id == invitation.id {
                        confirmationButtons(
                            confirmID: "invitation.revoke.confirm",
                            action: {
                                pendingRevoke = nil
                                Task { await model.revoke(invitation) }
                            },
                            cancel: { pendingRevoke = nil }
                        )
                    } else {
                        Button(app.text(.invitationRevoke)) {
                            withAnimation { pendingRevoke = invitation }
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.hpRed)
                        .accessibilityIdentifier("invitation.revoke.\(invitation.id)")
                    }
                }
            }
        }
        .padding(12)
        .background(Color(hex: 0xfafaf6))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("invitation.row.\(invitation.id)")
    }

    private func confirmationButtons(
        confirmID: String,
        action: @escaping () -> Void,
        cancel: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Button(app.text(.commonCancel), action: cancel)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.hpMuted)
                .accessibilityIdentifier("\(confirmID).cancel")
            Button(app.text(.commonContinue), action: action)
                .font(.caption2.weight(.bold))
                .foregroundStyle(Color.hpRed)
                .accessibilityIdentifier(confirmID)
        }
    }

    private func statusText(_ status: InvitationStatus) -> String {
        switch status {
        case .pending: app.text(.invitationStatusPending)
        case .accepted: app.text(.invitationStatusAccepted)
        case .revoked: app.text(.invitationStatusRevoked)
        case .expired: app.text(.invitationStatusExpired)
        case .notFound: app.text(.invitationNotFoundTitle)
        }
    }

    private func statusTone(_ status: InvitationStatus) -> HPBadgeTone {
        switch status {
        case .pending: .warning
        case .accepted: .success
        case .revoked, .expired, .notFound: .neutral
        }
    }

    private func errorPanel(_ error: InvitationError) -> some View {
        HPStatePanel(
            title: app.text(.galleryErrorTitle),
            message: app.text(errorCopyKey(error)),
            icon: "exclamationmark.triangle.fill",
            tone: .danger
        )
        .accessibilityIdentifier("invitation.error")
    }

    private func errorCopyKey(_ error: InvitationError) -> CopyKey {
        switch error {
        case .invalidEmail: .authErrorEmail
        case .invalidCode: .invitationNotFoundBody
        case .notFound: .invitationNotFoundError
        case .expired: .invitationExpiredError
        case .revoked: .invitationRevokedError
        case .used: .invitationUsedError
        case .emailMismatch: .invitationEmailMismatchError
        case .network: .authErrorNetwork
        case .forbidden, .unauthorized: .propertyForbiddenError
        case .scope, .unitRequired: .propertyScopeError
        case .tenancyNotActive, .membershipRevoked, .invalidState,
             .confirmationRequired, .termsChanged, .rulesChanged, .offerNotPending,
             .activeTenancyExists, .rulesRequired, .invalidTerms: .invitationActionError
        case .server: .invitationLoadError
        }
    }
}
