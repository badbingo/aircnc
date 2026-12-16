import SwiftUI

struct AuthenticatedHomeView: View {
    @EnvironmentObject private var app: AppModel
    @State private var displayName = ""
    @State private var preferredLanguage: AppLanguage = .en
    @State private var didSeedProfile = false
    @State private var showPropertyWorkspace = false
    @State private var showRentalGuide = false
    @State private var showMessages = false
    @State private var showMaintenance = false
    @State private var showNotifications = false
    @State private var messageRoute: GlobalMessageRoute?

    private var session: AppSessionModel { app.session }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                accountHeading

                if let error = session.actionError {
                    actionError(error)
                }

                switch session.loadState {
                case .idle, .loading:
                    loadingPanel
                case let .error(error):
                    loadErrorPanel(error)
                case .loaded:
                    membershipsSection
                }

                profileSection
                secureNote
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 34)
            .frame(maxWidth: 580)
            .frame(maxWidth: .infinity)
        }
        .background(Color.hpCanvas)
        .refreshable { await session.loadAccount() }
        .onChange(of: session.profile) { _, profile in
            guard let profile else { return }
            displayName = profile.displayName
            preferredLanguage = profile.preferredLanguage
            didSeedProfile = true
        }
        .onAppear {
            if let profile = session.profile, !didSeedProfile {
                displayName = profile.displayName
                preferredLanguage = profile.preferredLanguage
                didSeedProfile = true
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.screen")
        .safeAreaInset(edge: .bottom) {
            if session.invitationData != nil {
                Button {
                    app.showInvitationCodeEntry()
                } label: {
                    Label(app.text(.homeHaveInvitationLink), systemImage: "link.badge.plus")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(Color.hpPaper)
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                        .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.hpGreen.opacity(0.35)))
                }
                .foregroundStyle(Color.hpGreen)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .accessibilityIdentifier("home.invitation-code")
            }
        }
        .sheet(isPresented: $showPropertyWorkspace) {
            if let propertyData = session.propertyData, let userId = session.userId {
                PropertyWorkspaceView(
                    membership: session.selectedMembership?.appRole == .landlord ? session.selectedMembership : nil,
                    ownerId: userId,
                    service: propertyData,
                    invitationData: session.invitationData,
                    profileVisibilityData: session.profileVisibilityData,
                    tokenProvider: { try await session.propertyAccessToken() }
                ) { preferredKey in
                    Task { await session.refreshAfterPropertyChange(preferredKey: preferredKey) }
                }
                .environmentObject(app)
            }
        }
        .sheet(isPresented: $showNotifications, onDismiss: {
            Task { await app.notificationCenter?.refreshCount() }
        }) {
            if let model = app.notificationModelForCurrentUser() {
                NotificationListView(model: model)
                    .environmentObject(app)
            }
        }
        .sheet(isPresented: $showMessages, onDismiss: {
            app.messageCenter?.setActiveTenancy(nil)
            Task { await app.messageCenter?.refresh() }
        }) {
            if let messagesData = session.messagesData, let userId = session.userId {
                MessageListView(
                    propertyID: messageRoute?.propertyID
                        ?? (messageRoute == nil ? session.selectedMembership?.propertyId : nil),
                    unitID: messageRoute?.unitID
                        ?? (messageRoute == nil ? session.selectedMembership?.normalizedUnitId : nil),
                    service: messagesData,
                    realtime: session.messagesRealtime,
                    currentUserID: userId,
                    tokenProvider: { try await session.propertyAccessToken() },
                    initialTenancyID: messageRoute?.tenancyID,
                    onDone: { showMessages = false }
                )
                .environmentObject(app)
                .id(messageRoute?.tenancyID ?? "messages.all")
            }
        }
        .onChange(of: showMessages) { _, isPresented in
            if !isPresented { messageRoute = nil }
        }
        .onChange(of: app.pendingMessageRoute) { _, route in
            guard let route else { return }
            messageRoute = route
            app.pendingMessageRoute = nil
            showMessages = true
        }
        .onAppear {
            if let route = app.pendingMessageRoute {
                messageRoute = route
                app.pendingMessageRoute = nil
                showMessages = true
            }
        }
        .sheet(isPresented: $showMaintenance) {
            if let maintenanceData = session.maintenanceData,
               let selected = session.selectedMembership,
               let context = MaintenanceContext(membership: selected),
               let userId = session.userId {
            NavigationStack {
                MaintenanceListView(
                    scope: selected.appRole == .landlord ? .allProperties : .unit(context),
                    service: maintenanceData,
                    currentUserID: userId,
                    tokenProvider: { try await session.propertyAccessToken() },
                    messagesData: session.messagesData,
                    messagesRealtime: session.messagesRealtime,
                    onDone: { showMaintenance = false }
                )
            }
            .id("maintenance.\(selected.appRole == .landlord ? "all-properties" : context.scopeKey)")
            .environmentObject(app)
            }
        }
        .sheet(isPresented: $showRentalGuide) {
            if let rentalData = session.rentalData, let selected = session.selectedMembership {
                NavigationStack {
                    ScrollView {
                        MyRentalView(
                            tenancyId: selected.tenancyId,
                            service: rentalData,
                            tokenProvider: { try await session.propertyAccessToken() }
                        )
                        .padding(18)
                    }
                    .background(Color.hpCanvas)
                    .navigationTitle(app.text(.rentalTitle))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(app.text(.commonDone)) { showRentalGuide = false }
                                .accessibilityIdentifier("rental.done")
                        }
                    }
                }
                .environmentObject(app)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            HPBrand(compact: true)
            Spacer()
            HPLanguageToggle()
            if let notifications = app.notificationCenter {
                Button {
                    showNotifications = true
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: notifications.unreadCount > 0 ? "bell.fill" : "bell")
                            .font(.caption.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .background(Color.hpPaper)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hpLine))
                        if let badge = notifications.unreadBadge {
                            Text(badge)
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 15, minHeight: 15)
                                .background(Color.hpRed)
                                .clipShape(Capsule())
                                .offset(x: 6, y: -5)
                                .accessibilityIdentifier("home.notification-badge")
                        }
                    }
                }
                .foregroundStyle(Color.hpGreen)
                .accessibilityLabel(Text(app.text(.notificationBellAccessibility)))
                .accessibilityValue(Text(notifications.unreadCount > 0
                    ? "\(notifications.unreadCount)"
                    : app.text(.notificationInboxUnread)))
                .accessibilityIdentifier("home.notifications")
                .task { notifications.start() }
            }
            Button {
                Task { await app.signOut() }
            } label: {
                if session.isSigningOut {
                    ProgressView().tint(Color.hpGreen)
                } else {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.caption.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(Color.hpPaper)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hpLine))
                }
            }
            .foregroundStyle(Color.hpGreen)
            .accessibilityLabel(Text(app.text(.commonLogout)))
            .accessibilityIdentifier("home.sign-out")
            .disabled(session.isSigningOut)
        }
    }

    private var accountHeading: some View {
        HStack(spacing: 13) {
            Text(avatarText)
                .font(.title3.bold())
                .frame(width: 48, height: 48)
                .background(Color.hpGreenSoft)
                .foregroundStyle(Color.hpGreenDark)
                .clipShape(RoundedRectangle(cornerRadius: 15))
            VStack(alignment: .leading, spacing: 4) {
                Text(app.text(.homeSession))
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1.1)
                    .foregroundStyle(Color.hpGreen)
                Text(session.profile?.displayName.nilIfEmpty ?? session.userEmail ?? "—")
                    .font(.title3.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("home.display-name")
                if let email = session.userEmail {
                    Text(email)
                        .font(.caption)
                        .foregroundStyle(Color.hpMuted)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
    }

    private var avatarText: String {
        let value = session.profile?.displayName.nilIfEmpty ?? session.userEmail
        return String((value?.prefix(1) ?? "?").uppercased())
    }

    private var loadingPanel: some View {
        HStack(spacing: 12) {
            ProgressView().tint(Color.hpGreen)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.text(.commonLoading)).font(.subheadline.weight(.semibold))
                Text(app.text(.homeLoadingMemberships)).font(.caption).foregroundStyle(Color.hpMuted)
            }
            Spacer()
        }
        .hpCard()
        .accessibilityIdentifier("home.loading")
    }

    private func loadErrorPanel(_ error: AUTHErrorPresentation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HPStatePanel(
                title: app.text(.galleryErrorTitle),
                message: app.text(copyKey(for: error)),
                icon: "exclamationmark.triangle.fill",
                tone: .danger
            )
            Button {
                Task { await session.loadAccount() }
            } label: {
                Label(app.text(.commonRetry), systemImage: "arrow.clockwise")
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .accessibilityIdentifier("home.retry")
        }
    }

    private var membershipsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(app.text(.homeMembershipsTitle)).font(.headline)
                Text(app.text(.homeMembershipsSubtitle))
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if session.context.memberships.isEmpty {
                emptyState
            } else {
                ForEach(session.context.memberships) { membership in
                    MembershipCard(
                        membership: membership,
                        selected: session.context.selectedKey == membership.contextKey,
                        openTitle: app.text(.homeOpenContext),
                        roleTitle: app.text(membership.appRole == .landlord ? .homeRoleLandlord : .homeRoleTenant)
                    ) {
                        session.select(membership)
                    }
                    .accessibilityIdentifier("membership.\(membership.appRole.rawValue).\(membership.normalizedUnitId ?? "property-\(membership.propertyId)")")
                }
                if let selected = session.selectedMembership {
                    selectedContext(selected)
                    if selected.appRole == .landlord {
                        Button {
                            showPropertyWorkspace = true
                        } label: {
                            Label(app.text(.propertyManage), systemImage: "building.2.crop.circle.fill")
                        }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .accessibilityIdentifier("home.manage-property")
                    } else if session.rentalData != nil {
                        Button {
                            showRentalGuide = true
                        } label: {
                            Label(app.text(.rentalYourHome), systemImage: "house.lodge.fill")
                        }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .accessibilityIdentifier("home.open-rental")
                    }
                    if session.maintenanceData != nil,
                       MaintenanceContext(membership: selected) != nil {
                        Button {
                            showMaintenance = true
                        } label: {
                            Label(app.mt(MKey.title), systemImage: "wrench.and.screwdriver.fill")
                        }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .accessibilityIdentifier("home.open-maintenance")
                    }
                    if session.messagesData != nil {
                        Button {
                            messageRoute = nil
                            showMessages = true
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                Label(app.text(.messagesOpen), systemImage: "message.fill")
                                if let center = app.messageCenter, center.totalUnreadCount > 0 {
                                    Text("\(min(center.totalUnreadCount, 99))")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .frame(minWidth: 17, minHeight: 17)
                                        .background(Color.hpRed)
                                        .clipShape(Capsule())
                                        .offset(x: 12, y: -9)
                                        .accessibilityIdentifier("home.message-badge")
                                }
                            }
                        }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .accessibilityIdentifier("home.open-messages")
                    }
                    if selected.appRole == .tenant, !showRentalGuide, let rentalData = session.rentalData {
                        MyRentalView(
                            tenancyId: selected.tenancyId,
                            service: rentalData,
                            tokenProvider: { try await session.propertyAccessToken() }
                        )
                        .id("rental.\(selected.contextKey.unitId).\(selected.tenancyId ?? "")")
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 13) {
            Image(systemName: "house.lodge.fill")
                .font(.title2)
                .foregroundStyle(Color.hpGreen)
                .frame(width: 48, height: 48)
                .background(Color.hpGreenSoft)
                .clipShape(RoundedRectangle(cornerRadius: 15))
            Text(app.text(.homeEmptyTitle))
                .font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("home.empty-title")
            Text(app.text(.homeEmptyBody))
                .font(.caption)
                .foregroundStyle(Color.hpMuted)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            roleEmptyNote(role: .landlord, text: .homeLandlordEmpty)
            roleEmptyNote(role: .tenant, text: .homeTenantEmpty)
            if session.userId != nil {
                Button {
                    showPropertyWorkspace = true
                } label: {
                    Label(app.text(.propertyCreateProperty), systemImage: "plus.circle.fill")
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .accessibilityIdentifier("home.create-first-property")
            }
        }
        .hpCard(padding: 19)
    }

    private func roleEmptyNote(role: UserRole, text: CopyKey) -> some View {
        HStack(alignment: .top, spacing: 9) {
            HPBadge(
                text: app.text(role == .landlord ? .homeRoleLandlord : .homeRoleTenant),
                tone: role == .landlord ? .info : .success
            )
            Text(app.text(text))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func selectedContext(_ membership: Membership) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(membership.normalizedUnitId == nil ? L10n.text(app.language, zh: "当前房产", en: "Current property") : app.text(.homeSelectedUnit))
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1.1)
                    .foregroundStyle(Color.hpGreen)
                Spacer()
                HPBadge(
                    text: app.text(membership.appRole == .landlord ? .homeRoleLandlord : .homeRoleTenant),
                    tone: membership.appRole == .landlord ? .info : .success
                )
            }
            Text(membership.scopeDisplayName)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("home.selected-unit")
            Text(membership.propertyName)
                .font(.caption)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
            Label(app.text(.homeContextIsolation), systemImage: "checkmark.shield.fill")
                .font(.caption2)
                .foregroundStyle(Color.hpGreen)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(17)
        .background(
            LinearGradient(
                colors: [Color(hex: 0xe9f2ea), Color.hpPaper],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: HPRadius.card))
        .overlay(RoundedRectangle(cornerRadius: HPRadius.card).stroke(Color.hpGreen.opacity(0.2)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.selected-context")
    }

    private var profileSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(app.text(.homeAccountSettings)).font(.headline)
            VStack(alignment: .leading, spacing: 12) {
                Text(app.text(.homeDisplayName)).font(.caption.weight(.semibold))
                Text(app.text(.homeDisplayNameHelp))
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                TextField(app.text(.homeDisplayName), text: $displayName)
                    .textContentType(.name)
                    .submitLabel(.done)
                    .padding(12)
                    .background(Color(hex: 0xfbfcf8))
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.hpLine))
                    .accessibilityIdentifier("home.display-name-field")

                Text(app.text(.homePreferredLanguage)).font(.caption.weight(.semibold))
                HStack(spacing: 9) {
                    languageButton(.en, title: "English")
                    languageButton(.zhHans, title: "简体中文")
                }

                if session.profileSaved {
                    Label(app.text(.homeProfileSaved), systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.hpGreen)
                        .accessibilityIdentifier("home.profile-saved")
                }

                Button {
                    Task {
                        await session.saveProfile(displayName: displayName, preferredLanguage: preferredLanguage)
                        if let profile = session.profile { displayName = profile.displayName }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if session.isSavingProfile { ProgressView().tint(.white) }
                        Text(app.text(session.isSavingProfile ? .commonSaving : .homeSaveProfile))
                    }
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .disabled(session.isSavingProfile || session.profile == nil)
                .accessibilityIdentifier("home.save-profile")
            }
            .hpCard(padding: 17)
        }
    }

    private func languageButton(_ language: AppLanguage, title: String) -> some View {
        Button {
            preferredLanguage = language
        } label: {
            HStack(spacing: 6) {
                Image(systemName: preferredLanguage == language ? "checkmark.circle.fill" : "circle")
                Text(title).font(.caption.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(preferredLanguage == language ? Color.hpGreen : Color.hpMuted)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(preferredLanguage == language ? Color.hpGreenSoft : Color(hex: 0xf7f7f2))
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .stroke(preferredLanguage == language ? Color.hpGreen.opacity(0.35) : Color.hpLine)
            )
        }
        .accessibilityIdentifier("home.language.\(language.rawValue)")
        .accessibilityAddTraits(preferredLanguage == language ? .isSelected : [])
    }

    private var secureNote: some View {
        Label(app.text(.homeSecurePreviewNote), systemImage: "lock.shield.fill")
            .font(.caption2)
            .foregroundStyle(Color.hpSubtle)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionError(_ error: AUTHErrorPresentation) -> some View {
        HPStatePanel(
            title: app.text(.galleryErrorTitle),
            message: app.text(copyKey(for: error)),
            icon: "exclamationmark.triangle.fill",
            tone: .danger
        )
        .accessibilityIdentifier("home.action-error")
    }

    private func copyKey(for error: AUTHErrorPresentation) -> CopyKey {
        switch error {
        case .network: .authErrorNetwork
        case .rateLimited: .authErrorRateLimit
        case .invalidCredentials: .authSessionExpired
        case .forbidden: .authErrorForbidden
        case .configuration: .authConfigurationBody
        case .invalidEmail, .invalidCode: .authErrorInvalid
        case .server, .unavailable: .authErrorServer
        case .cancelled: .authErrorInvalid
        }
    }
}

private struct MembershipCard: View {
    let membership: Membership
    let selected: Bool
    let openTitle: String
    let roleTitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: membership.appRole == .landlord ? "building.2.fill" : "key.fill")
                    .font(.subheadline)
                    .frame(width: 40, height: 40)
                    .background(membership.appRole == .landlord ? Color.hpBlueSoft : Color.hpGreenSoft)
                    .foregroundStyle(membership.appRole == .landlord ? Color.hpBlue : Color.hpGreen)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 5) {
                    Text(membership.scopeDisplayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.hpInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(membership.propertyName)
                        .font(.caption2)
                        .foregroundStyle(Color.hpMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    HPBadge(
                        text: roleTitle,
                        tone: membership.appRole == .landlord ? .info : .success
                    )
                    .padding(.top, 2)
                }
                Spacer(minLength: 6)
                VStack(spacing: 5) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.hpGreen : Color.hpLine)
                    Text(openTitle)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(selected ? Color.hpGreen : Color.hpSubtle)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color(hex: 0xf0f6ef) : Color.hpPaper)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(selected ? Color.hpGreen.opacity(0.5) : Color.hpLine, lineWidth: selected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
