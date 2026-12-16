import SwiftUI

private struct PropertyWorkspaceRoute: Identifiable {
    let id = UUID()
    let propertyID: String?
    let unitID: String?
    var propertyLevel = false
}

struct RootShellView: View {
    @EnvironmentObject private var app: AppModel
    @State private var selection: RootTab = .home
    @State private var showNotifications = false
    @State private var propertyWorkspaceRoute: PropertyWorkspaceRoute?
    @State private var showCreateProperty = false
    @State private var showRentalGuide = false
    @State private var messageRoute: GlobalMessageRoute?
    @State private var pendingMarketplaceListingID: String?
    @State private var settingsDirty = false
    @State private var settingsResetNonce = 0
    @State private var tabCloseGuard = UnsavedFormCloseGuard()

    private var session: AppSessionModel { app.session }

    private var showPropertyWorkspace: Binding<Bool> {
        Binding(
            get: { propertyWorkspaceRoute != nil },
            set: { presented in
                if presented {
                    if propertyWorkspaceRoute == nil {
                        propertyWorkspaceRoute = PropertyWorkspaceRoute(propertyID: nil, unitID: nil)
                    }
                } else {
                    propertyWorkspaceRoute = nil
                }
            }
        )
    }

    enum RootTab: Hashable { case home, market, messages, tasks, settings }

    private var tabSelection: Binding<RootTab> {
        Binding(get: { selection }, set: { requestTabChange($0) })
    }

    private func requestTabChange(_ next: RootTab) {
        guard next != selection else { return }
        tabCloseGuard.requestClose(isDirty: selection == .settings && settingsDirty) {
            if selection == .settings { settingsResetNonce += 1 }
            selection = next
        }
    }

    var body: some View {
        TabView(selection: tabSelection) {
            homeTab
                .tabItem { Label(homeTabTitle, systemImage: app.selectedRole == .tenant ? "house.fill" : "building.2.fill") }
                .tag(RootTab.home)
            marketTab
                .tabItem { Label(L10n.text(app.language, zh: "找房", en: "Market"), systemImage: "storefront") }
                .tag(RootTab.market)
            messagesTab
                .tabItem { Label(app.text(.messagesTitle), systemImage: "message") }
                .badge(app.messageCenter?.totalUnreadCount ?? 0)
                .tag(RootTab.messages)
            tasksTab
                .tabItem { Label(L10n.text(app.language, zh: "待办", en: "Tasks"), systemImage: "checkmark.circle") }
                .tag(RootTab.tasks)
            SettingsView(resetNonce: settingsResetNonce, onDirtyChange: { settingsDirty = $0 }, onRequestRoleChange: { role, row, apply in
                tabCloseGuard.requestClose(isDirty: settingsDirty) {
                    settingsResetNonce += 1
                    apply()
                    selection = .home
                }
            }, onRequestSignOut: { signOut in
                tabCloseGuard.requestClose(isDirty: settingsDirty) {
                    settingsResetNonce += 1
                    signOut()
                }
            })
                .tabItem { Label(L10n.text(app.language, zh: "设置", en: "Settings"), systemImage: "gearshape") }
                .tag(RootTab.settings)
        }
        .tint(Color.hpGreen)
        .background(Color.hpCanvas)
        .unsavedFormCloseAlert($tabCloseGuard, language: app.language)
        .sheet(item: $propertyWorkspaceRoute) { route in
            propertyWorkspace(route)
        }
        .sheet(isPresented: $showCreateProperty) {
            createPropertyFlow
                .id("root-create-property")
        }
        .sheet(isPresented: $showNotifications, onDismiss: {
            Task { await app.notificationCenter?.refreshCount() }
        }) {
            if let model = app.notificationModelForCurrentUser() {
                NotificationListView(model: model).environmentObject(app)
            }
        }
        .sheet(isPresented: $showRentalGuide) { rentalGuide }
        .onChange(of: app.pendingMessageRoute) { _, route in
            guard let route else { return }
            activateMessageRoute(route)
        }
        .onChange(of: session.selectedMembership?.appRole) { _, role in
            guard let role else { return }
            app.selectedRole = role
        }
        .onReceive(NotificationCenter.default.publisher(for: .openMaintenanceTab)) { _ in requestTabChange(.tasks) }
        .onReceive(NotificationCenter.default.publisher(for: .openMessagesTab)) { _ in requestTabChange(.messages) }
        .onChange(of: session.userId) { _, _ in openPendingMarketplaceListing() }
        .onAppear {
            app.selectedRole = session.selectedMembership?.appRole ?? .landlord
            openPendingMarketplaceListing()
            if let route = app.pendingMessageRoute {
                activateMessageRoute(route)
            }
        }
    }

    private func openPendingMarketplaceListing() {
        guard let listingID = app.consumePendingMarketplaceListing() else { return }
        pendingMarketplaceListingID = listingID
        requestTabChange(.market)
    }

    private var homeTabTitle: String {
        app.selectedRole == .tenant ? L10n.text(app.language, zh: "住所", en: "My home") : L10n.text(app.language, zh: "房产", en: "Properties")
    }

    private var homeTab: some View {
        NavigationStack {
            Group {
                switch session.loadState {
                case .idle, .loading:
                    ProgressView(app.text(.commonLoading)).frame(maxWidth: .infinity, maxHeight: .infinity)
                case let .error(error):
                    VStack(spacing: 14) {
                        HPStatePanel(title: app.text(.galleryErrorTitle), message: app.text(errorCopy(error)), icon: "exclamationmark.triangle.fill", tone: .danger)
                        Button(app.text(.commonRetry)) { Task { await session.loadAccount() } }
                            .buttonStyle(HPSecondaryButtonStyle())
                    }.padding(20)
                case .loaded:
                    homeContent
                }
            }
            .background(Color.hpCanvas)
            .navigationTitle(app.selectedRole == .landlord ? "" : homeTabTitle)
            .navigationBarTitleDisplayMode(app.selectedRole == .landlord ? .inline : .large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        app.toggleLanguage()
                    } label: {
                        Text(app.language == .en ? "中文" : "EN").font(.caption.weight(.bold))
                    }
                    .accessibilityLabel(Text(L10n.text(app.language, zh: "切换语言", en: "Switch language")))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("home.language-toggle")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if app.selectedRole == .landlord {
                        Button {
                            showCreateProperty = true
                        } label: { Image(systemName: "plus") }
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                            .accessibilityLabel(Text(app.text(.propertyCreateProperty)))
                            .accessibilityIdentifier("home.add-property")
                    }
                    if let notifications = app.notificationCenter {
                        Button { showNotifications = true } label: {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: "bell")
                                if notifications.unreadCount > 0 {
                                    Circle().fill(Color.hpRed).frame(width: 7, height: 7).offset(x: 4, y: -4)
                                }
                            }
                        }
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityLabel(Text(app.text(.notificationBellAccessibility)))
                        .accessibilityValue(Text(notifications.unreadCount > 0
                            ? "\(notifications.unreadCount)"
                            : app.text(.notificationInboxUnread)))
                        .accessibilityIdentifier("home.notifications")
                        .task { notifications.start() }
                    }
                }
            }
        }
    }

    private var homeContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ContextSwitcherBar()
                if let error = session.actionError {
                    HPStatePanel(title: app.text(.galleryErrorTitle), message: app.text(errorCopy(error)), tone: .danger)
                }
                if app.selectedRole == .tenant {
                    TenantHomeContent(
                        showRentalGuide: $showRentalGuide,
                        showPropertyWorkspace: showPropertyWorkspace,
                        openMarketApplications: { requestTabChange(.market) },
                        openMessages: { requestTabChange(.messages) },
                        openMaintenance: { requestTabChange(.tasks) }
                    )
                } else {
                    LandlordPortfolioContent(openCreate: {
                        showCreateProperty = true
                    }, openProperty: { propertyID, unitID in
                        propertyWorkspaceRoute = PropertyWorkspaceRoute(
                            propertyID: propertyID.nilIfEmpty,
                            unitID: unitID?.nilIfEmpty
                        )
                    }, openAllMaintenance: {
                        requestTabChange(.tasks)
                    })
                }
                if session.invitationData != nil && app.selectedRole == .tenant {
                    Button { app.showInvitationCodeEntry() } label: {
                        Label(app.text(.homeHaveInvitationLink), systemImage: "link.badge.plus")
                            .font(.caption.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(HPSecondaryButtonStyle())
                    .accessibilityIdentifier("home.invitation-code")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 24)
        }
        .accessibilityIdentifier("home.screen")
        .refreshable { await session.loadAccount() }
    }

    private var marketTab: some View {
        Group {
            let service = app.marketplaceService ?? (try? MarketplaceAPI(tokenProvider: { try await session.propertyAccessToken() }))
            MarketplaceHomeView(
                service: service,
                isSignedIn: session.userId != nil,
                onSignIn: { listingID in app.requestMarketplaceSignIn(listingID: listingID) },
                initialListingID: pendingMarketplaceListingID
            )
        }
        .environmentObject(app)
    }

    @ViewBuilder
    private var messagesTab: some View {
        if let messagesData = session.messagesData, let userId = session.userId {
            NavigationStack {
                MessageListView(
                    propertyID: messageRoute?.propertyID,
                    unitID: messageRoute?.unitID,
                    service: messagesData,
                    realtime: session.messagesRealtime,
                    currentUserID: userId,
                    tokenProvider: { try await session.propertyAccessToken() },
                    initialTenancyID: messageRoute?.tenancyID,
                    onDone: nil
                )
                .environmentObject(app)
            }
            .id(messageRoute?.tenancyID ?? "messages.tab")
        } else {
            unavailableTab(title: app.text(.messagesTitle), message: L10n.text(app.language, zh: "当前账号暂无可用会话。", en: "No conversations are available for this account."))
        }
    }

    @ViewBuilder
    private var tasksTab: some View {
        if let maintenanceData = session.maintenanceData,
           let userId = session.userId {
            if app.selectedRole == .landlord {
                NavigationStack {
                    MaintenanceListView(
                        scope: .allProperties,
                        service: maintenanceData,
                        currentUserID: userId,
                        tokenProvider: { try await session.propertyAccessToken() },
                        messagesData: session.messagesData,
                        messagesRealtime: session.messagesRealtime,
                        onDone: nil
                    )
                }
                .id("tasks.all-properties")
                .environmentObject(app)
            } else if let selected = session.selectedMembership,
                      let context = MaintenanceContext(membership: selected) {
                NavigationStack {
                    MaintenanceListView(
                        context: context,
                        service: maintenanceData,
                        currentUserID: userId,
                        tokenProvider: { try await session.propertyAccessToken() },
                        messagesData: session.messagesData,
                        messagesRealtime: session.messagesRealtime,
                        onDone: nil
                    )
                }
                .id("tasks.\(context.scopeKey)")
                .environmentObject(app)
            } else {
                unavailableTasks
            }
        } else {
            unavailableTasks
        }
    }

    private var unavailableTasks: some View {
        unavailableTab(title: L10n.text(app.language, zh: "待办", en: "Tasks"), message: L10n.text(app.language, zh: "接受房产邀请后，这里会显示维修与待处理事项。", en: "After accepting a property invitation, maintenance and action items appear here."))
    }

    private func activateMessageRoute(_ route: GlobalMessageRoute) {
        let routePropertyID = route.propertyID?.nilIfEmpty
        let routeUnitID = route.unitID?.nilIfEmpty
        let matchingProperty: (Membership) -> Bool = { membership in
            routePropertyID == nil || membership.propertyId == routePropertyID
        }
        if let matching = session.context.memberships.first(where: {
            matchingProperty($0) && $0.normalizedUnitId == routeUnitID && $0.tenancyId == route.tenancyID
        }) ?? session.context.memberships.first(where: {
            matchingProperty($0) && $0.normalizedUnitId == routeUnitID
        }) {
            session.select(matching)
            app.selectedRole = matching.appRole
        }
        messageRoute = route
        app.pendingMessageRoute = nil
        requestTabChange(.messages)
    }

    private func unavailableTab(title: String, message: String) -> some View {
        NavigationStack {
            HPStatePanel(title: title, message: message, icon: "tray", tone: .neutral)
                .padding(20)
                .navigationTitle(title)
        }
    }

    @ViewBuilder
    private func propertyWorkspace(_ route: PropertyWorkspaceRoute) -> some View {
        if let propertyData = session.propertyData, let userId = session.userId {
            #if DEBUG
            let invalidReviewTarget = ProcessInfo.processInfo.arguments.contains("-uiReviewInvalidDeepLink")
            let initialPropertyID = invalidReviewTarget ? "property-owner" : route.propertyID
            let initialUnitID = invalidReviewTarget ? "missing-review-unit" : route.unitID
            #else
            let initialPropertyID = route.propertyID
            let initialUnitID = route.unitID
            #endif
            let landlordSelection = session.selectedMembership?.appRole == .landlord ? session.selectedMembership : nil
            let target = PropertyNavigationResolver.resolve(
                propertyID: initialPropertyID,
                unitID: initialUnitID,
                memberships: session.context.memberships(for: .landlord),
                selectedMembership: landlordSelection
            )
            let routeMembership = PropertyNavigationResolver.workspaceMembership(
                for: target,
                memberships: session.context.memberships(for: .landlord),
                selectedMembership: landlordSelection
            )
            PropertyWorkspaceView(
                membership: routeMembership,
                initialPropertyID: target.propertyID,
                initialUnitID: target.unitID,
                initialPropertyLevel: route.propertyLevel,
                ownerId: userId,
                service: propertyData,
                invitationData: session.invitationData,
                profileVisibilityData: session.profileVisibilityData,
                tokenProvider: { try await session.propertyAccessToken() },
                onMembershipChanged: { preferredKey in
                    Task { await session.refreshAfterPropertyChange(preferredKey: preferredKey) }
                }
            )
            .environmentObject(app)
        }
    }

    @ViewBuilder
    private var createPropertyFlow: some View {
        if let propertyData = session.propertyData, let userId = session.userId {
            CreatePropertyFlowView(
                service: propertyData,
                ownerId: userId,
                tokenProvider: { try await session.propertyAccessToken() },
                onCreated: { preferredKey in
                    Task { await session.refreshAfterPropertyChange(preferredKey: preferredKey) }
                }
            )
            .environmentObject(app)
        }
    }

    @ViewBuilder
    private var rentalGuide: some View {
        if let rentalData = session.rentalData, let selected = session.selectedMembership {
            NavigationStack {
                ScrollView {
                    MyRentalView(tenancyId: selected.tenancyId, service: rentalData, tokenProvider: { try await session.propertyAccessToken() })
                        .padding(18)
                }
                .background(Color.hpCanvas)
                .navigationTitle(app.text(.rentalTitle))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(app.text(.commonDone)) { showRentalGuide = false }.accessibilityIdentifier("rental.done") } }
            }
            .environmentObject(app)
        }
    }

}

private func errorCopy(_ error: AUTHErrorPresentation) -> CopyKey {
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

enum L10n {
    static func text(_ language: AppLanguage, zh: String, en: String) -> String {
        language == .zhHans ? zh : en
    }
}

private struct CreatePropertyFlowView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: PropertyWorkspaceModel
    let onCreated: (MembershipContextKey?) -> Void

    init(service: PropertyDataServicing, ownerId: String, tokenProvider: @escaping () async throws -> String, onCreated: @escaping (MembershipContextKey?) -> Void) {
        _model = StateObject(wrappedValue: PropertyWorkspaceModel(service: service, tokenProvider: tokenProvider, membership: nil, ownerId: ownerId))
        self.onCreated = onCreated
    }

    var body: some View {
        PropertyFormView(draft: PropertyDraft(), isEditing: false, isSaving: model.isSaving) { draft, setup in
            Task {
                let success: Bool
                if setup == .wholeHome {
                    success = await model.createWholeHomeProperty(draft: draft, wholeHomeUnitName: app.text(.propertyWholeUnitName))
                } else {
                    success = await model.createProperty(draft: draft, setup: .multiUnit)
                }
                guard success else { return }
                onCreated(model.preferredMembershipContextKey)
                dismiss()
            }
        }
        .alert(L10n.text(app.language, zh: "无法保存", en: "Couldn’t save"), isPresented: Binding(
            get: { model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button(app.text(.commonDone), role: .cancel) { model.error = nil }
        } message: {
            Text(model.error.map { app.text(PropertyWorkspaceView.copyKey(for: $0)) } ?? "")
        }
    }
}

private struct ContextSwitcherBar: View {
    @EnvironmentObject private var app: AppModel
    private var session: AppSessionModel { app.session }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(selectedPropertyTitle)
                            .font(.system(size: 20, weight: .semibold, design: .serif))
                            .foregroundStyle(.white)
                            .shadow(color: Color.black.opacity(0.55), radius: 4, y: 1)
                            .lineLimit(2)
                            .minimumScaleFactor(0.82)
                            .accessibilityIdentifier("home.selected-unit")
                            .accessibilityLabel(session.selectedMembership?.scopeDisplayName ?? selectedPropertyTitle)
                        if let selected = session.selectedMembership {
                            Text(selected.appRole == .landlord ? app.text(.homeRoleLandlord) : app.text(.homeRoleTenant))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white.opacity(0.92))
                                .shadow(color: Color.black.opacity(0.45), radius: 2, y: 1)
                        }
                    }
                    Spacer(minLength: 8)
                    if let selected = session.selectedMembership {
                        Text(UIOverhaulCopy.usage(UnitUsageState.resolve(activeTenancyId: selected.activeTenancyId ?? selected.tenancyId, usageMode: selected.usageMode), language: app.language))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 9)
                            .frame(minHeight: 27)
                            .background(Color.black.opacity(0.48))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(.white.opacity(0.32)))
                            .accessibilityIdentifier("home.current-usage-status")
                    }
                }

                if !session.context.memberships.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 18) {
                            ForEach(session.context.memberships) { membership in
                                let isSelected = session.context.selectedKey == membership.contextKey
                                Button {
                                    session.select(membership)
                                    app.selectedRole = membership.appRole
                                } label: {
                                    VStack(spacing: 6) {
                                        Text(membership.scopeDisplayName)
                                            .font(.caption.weight(isSelected ? .semibold : .medium))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Color.black.opacity(isSelected ? 0.42 : 0.32))
                                            .clipShape(Capsule())
                                        Rectangle()
                                            .fill(Color.white.opacity(isSelected ? 0.92 : 0))
                                            .frame(height: 1.5)
                                    }
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("membership.\(membership.appRole.rawValue).\(membership.normalizedUnitId ?? "property-\(membership.propertyId)")")
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                        .padding(.horizontal, 1)
                    }
                    .accessibilityIdentifier("home.membership-selector")
                }

            }
            .padding(.horizontal, 16)
            .padding(.top, 15)
            .padding(.bottom, 7)
            .background {
                ZStack {
                    Image("HomeAtmosphere")
                        .resizable()
                        .scaledToFill()
                        .accessibilityIdentifier("home.atmosphere-image")
                    GeometryReader { geometry in
                        VStack(spacing: 0) {
                            LinearGradient(
                                colors: [Color.black.opacity(0.54), Color.black.opacity(0.18), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: geometry.size.height * 0.58)
                            Spacer(minLength: 0)
                            LinearGradient(
                                colors: [.clear, Color.black.opacity(0.20), Color.black.opacity(0.58)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: geometry.size.height * 0.40)
                        }
                    }
                    .allowsHitTesting(false)
                }
                .clipped()
            }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 1)
        }
        .shadow(color: Color(hex: 0x20352E).opacity(0.10), radius: 16, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.selected-context")
    }

    private var selectedPropertyTitle: String {
        session.selectedMembership?.propertyName
            ?? L10n.text(app.language, zh: "你的住所", en: "Your homes")
    }
}

private struct LandlordPortfolioContent: View {
    @EnvironmentObject private var app: AppModel
    let openCreate: () -> Void
    let openProperty: (String, String?) -> Void
    let openAllMaintenance: () -> Void

    private var rows: [Membership] { app.session.context.memberships(for: .landlord) }
    @State private var ownedProperties: [PropertyRecord] = []
    @State private var didLoadOwnedProperties = false
    @State private var isLoadingOwnedProperties = false
    @State private var propertyLoadFailed = false
    @State private var filter: UnitUsageState?

    private var groups: [PropertyPortfolioGroup] {
        PropertyPortfolio.groups(from: rows, ownedProperties: ownedProperties)
    }
    private var filtered: [PropertyPortfolioGroup] { PropertyPortfolio.filter(groups, state: filter) }
    private var counts: [UnitUsageState: Int] { PropertyPortfolio.counts(from: groups) }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if didLoadOwnedProperties && !groups.isEmpty {
                HStack(spacing: 0) {
                    PortfolioMetric(value: groups.count, label: L10n.text(app.language, zh: "房产", en: "Properties"))
                    PortfolioMetric(value: counts[.rented] ?? 0, label: L10n.text(app.language, zh: "出租中", en: "Rented"))
                    PortfolioMetric(value: counts[.rentalReady] ?? 0, label: L10n.text(app.language, zh: "待出租", en: "For rent"))
                    PortfolioMetric(value: counts[.unknown] ?? 0, label: L10n.text(app.language, zh: "待确认", en: "Unknown"))
                }
                .padding(.vertical, 10)
            }

            if didLoadOwnedProperties && !groups.isEmpty {
                HStack(spacing: 2) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 18) {
                            filterChip(nil, title: L10n.text(app.language, zh: "全部 \(groups.count)", en: "All \(groups.count)"))
                            ForEach([UnitUsageState.rented, .rentalReady, .ownerOccupied, .unknown]) { state in
                                filterChip(state, title: "\(UIOverhaulCopy.usage(state, language: app.language)) \(counts[state] ?? 0)")
                            }
                        }
                    }
                    Button(action: openCreate) {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .foregroundStyle(Color.hpGreenDark)
                    .accessibilityLabel(Text(app.text(.propertyCreateProperty)))
                    .accessibilityIdentifier("home.create-property")
                }
                .frame(minHeight: 44)
            }

            if !didLoadOwnedProperties && groups.isEmpty {
                if isLoadingOwnedProperties {
                    ProgressView(app.text(.commonLoading))
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    HPStatePanel(
                        title: app.text(.homePropertyDetailsLoadError),
                        message: "",
                        icon: "exclamationmark.triangle.fill",
                        tone: .neutral
                    )
                    .accessibilityIdentifier("home.property-scope-unavailable")
                }
            } else if groups.isEmpty {
                emptyPortfolio
            } else if filtered.isEmpty {
                HPStatePanel(title: L10n.text(app.language, zh: "没有符合筛选的房产", en: "No matching properties"), message: L10n.text(app.language, zh: "清除筛选查看全部房产。", en: "Clear the filter to see all properties."), icon: "line.3.horizontal.decrease.circle")
            } else {
                ForEach(filtered) { group in
                    PropertyPortfolioCard(
                        group: group,
                        count: group.units.count,
                        openProperty: { open(group: group, unitID: nil) },
                        openUnit: { unit in open(group: group, unitID: unit.unitId) },
                        openAllUnits: { open(group: group, unitID: nil) }
                    )
                }
            }

            if app.session.maintenanceData != nil && !(didLoadOwnedProperties && groups.isEmpty) {
                Button(action: openAllMaintenance) {
                    Label(app.text(.homeAllMaintenance), systemImage: "wrench.and.screwdriver")
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier("home.open-maintenance")
            }

            if app.session.invitationData != nil && !(didLoadOwnedProperties && groups.isEmpty) {
                Button { app.showInvitationCodeEntry() } label: {
                    Label(app.text(.homeHaveInvitationLink), systemImage: "link.badge.plus")
                        .font(.caption.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier("home.invitation-code")
            }

            if propertyLoadFailed {
                Label(app.text(.homePropertyDetailsLoadError), systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button(app.text(.commonRetry)) { Task { await loadOwnedProperties(force: true) } }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("home.retry-property-details")
            }
        }
        .task { await loadOwnedProperties() }
        .onReceive(NotificationCenter.default.publisher(for: .propertyPortfolioDidChange)) { _ in
            Task { await loadOwnedProperties(force: true) }
        }
        .onChange(of: rows.map(\.contextKey)) { _, _ in
            Task { await loadOwnedProperties(force: true) }
        }
    }

    private func open(group: PropertyPortfolioGroup, unitID: String?) {
        let normalizedUnitID = unitID?.nilIfEmpty
        let matchingMembership: Membership?
        if let normalizedUnitID {
            matchingMembership = group.membership(forUnitID: normalizedUnitID, selectedKey: nil)
        } else {
            // A property card may select a real property-level row, but must
            // not manufacture one from the first Unit or blank membership.
            matchingMembership = group.propertyLevelMembership
        }
        if let matchingMembership,
           app.session.context.memberships(for: .landlord).contains(where: { $0.contextKey == matchingMembership.contextKey }) {
            app.session.select(matchingMembership)
        } else if let propertyLevel = group.propertyLevelMembership {
            // Summary-derived Unit rows are display models, not additional
            // account contexts. Select the owning property's real row.
            app.session.select(propertyLevel)
        }
        // Keep explicit property cards at property scope even when a unit
        // membership was selected earlier. Unit chips still pass their ID.
        openProperty(group.propertyId, normalizedUnitID)
    }

    private func loadOwnedProperties(force: Bool = false) async {
        guard let service = app.session.propertyData, let ownerID = app.session.userId else {
            propertyLoadFailed = true
            didLoadOwnedProperties = false
            return
        }
        if !force, !ownedProperties.isEmpty { return }
        isLoadingOwnedProperties = true
        defer { isLoadingOwnedProperties = false }
        do {
            let token = try await app.session.propertyAccessToken()
            let properties = try await service.loadProperties(ownerId: ownerID, accessToken: token)
            guard properties.allSatisfy({ $0.ownerId == ownerID }) else {
                propertyLoadFailed = true
                didLoadOwnedProperties = false
                return
            }
            ownedProperties = properties.filter { !$0.isArchived }
            propertyLoadFailed = false
            didLoadOwnedProperties = true
        } catch {
            propertyLoadFailed = true
            didLoadOwnedProperties = false
        }
    }

    private var emptyPortfolio: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "house.lodge.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.hpGreen)
                    .frame(width: 46, height: 46)
                    .background(Color.hpGreenSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.text(.homeFirstPropertyEyebrow))
                        .font(.system(size: 9, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(Color.hpGreen)
                    Text(app.text(.homeEmptyTitle)).font(.title3.bold())
                        .accessibilityIdentifier("home.empty-title")
                }
            }

            Text(app.text(.homeEmptyBody))
                .font(.subheadline)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                firstFeature("photo.on.rectangle.angled", text: app.text(.homeFirstFeatureProfile))
                firstFeature("wrench.and.screwdriver.fill", text: app.text(.homeFirstFeatureMaintenance))
                firstFeature("doc.text.fill", text: app.text(.homeFirstFeatureAssets))
                firstFeature("person.2.fill", text: app.text(.homeFirstFeatureTenants), isLast: true)
            }

            Button(action: openCreate) {
                Label(L10n.text(app.language, zh: "添加第一套房产", en: "Add your first property"), systemImage: "plus.circle.fill")
            }
            .buttonStyle(HPPrimaryButtonStyle())
            .accessibilityIdentifier("home.create-first-property")
        }
        .padding(20)
        .background(
            LinearGradient(
                colors: [Color.hpPaper, Color(hex: 0xf2f6ee)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.hpLine))
        .shadow(color: Color.hpInk.opacity(0.045), radius: 18, y: 8)
    }

    private func firstFeature(_ icon: String, text: String, isLast: Bool = false) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.hpGreen)
                .frame(width: 26, height: 26)
                .background(Color.hpGreenSoft)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.hpInk)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle().fill(Color.hpLine.opacity(0.65)).frame(height: 0.5)
                    .padding(.leading, 37)
            }
        }
    }

    private func filterChip(_ state: UnitUsageState?, title: String) -> some View {
        Button { filter = state } label: {
            VStack(spacing: 7) {
                Text(title)
                    .font(.caption.weight(filter == state ? .semibold : .regular))
                    .lineLimit(1)
                Rectangle()
                    .fill(filter == state ? Color.hpGreen : .clear)
                    .frame(height: 1.5)
            }
            .foregroundStyle(filter == state ? Color.hpGreenDark : Color.hpMuted)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.filter.\(state?.rawValue ?? "all")")
        .accessibilityAddTraits(filter == state ? .isSelected : [])
    }
}

private struct PortfolioMetric: View {
    let value: Int
    let label: String
    var body: some View {
        VStack(spacing: 3) {
            Text("\(value)")
                .font(.system(size: 21, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.hpGreenDark)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.hpMuted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct PropertyPortfolioCard: View {
    @EnvironmentObject private var app: AppModel
    let group: PropertyPortfolioGroup
    let count: Int
    let openProperty: () -> Void
    let openUnit: (Membership) -> Void
    let openAllUnits: () -> Void
    @State private var cover: UnitPhotoRecord?
    @State private var coverLoadGeneration = 0

    private var visibleUnits: [Membership] {
        group.isExplicitWholeHome ? [] : Array(group.units.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: openProperty) {
                HStack(alignment: .center, spacing: 13) {
                    ZStack {
                        if let cover {
                            PropertyCoverImage(
                                photo: cover,
                                service: app.session.propertyData as? PropertyV2DataServicing,
                                tokenProvider: { try await app.session.propertyAccessToken() }
                            )
                            .accessibilityIdentifier("home.property.cover.\(group.propertyId)")
                        } else {
                            LinearGradient(
                                colors: [Color(hex: 0xE8EDE4), Color(hex: 0xD8DFD3)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            .overlay {
                                Image(systemName: group.propertyType == "multi_family" ? "building.2" : "house")
                                    .font(.system(size: 25, weight: .light))
                                    .foregroundStyle(Color.hpGreen.opacity(0.72))
                            }
                        }
                    }
                    .frame(width: 76, height: 82)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(group.propertyName)
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.hpInk)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(group.showsPropertyLevelLabel
                             ? [group.locationSummary, L10n.text(app.language, zh: "房产级管理", en: "Property-level")].filter { !$0.isEmpty }.joined(separator: " · ")
                             : group.needsFirstUnit
                                ? L10n.text(app.language, zh: "尚未添加单元 · 点击开始设置", en: "No units yet · Tap to set up")
                                : [group.locationSummary, group.localizedUnitSummary(language: app.language)].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(group.needsFirstUnit ? Color.hpGreen : Color.hpMuted)
                            .fixedSize(horizontal: false, vertical: true)
                            .lineLimit(2)
                        HStack(spacing: 7) {
                            Circle()
                                .fill(toneColor(group.primaryUsageState))
                                .frame(width: 5, height: 5)
                            Text(group.showsPropertyLevelLabel
                                 ? L10n.text(app.language, zh: "房产级管理", en: "Property-level")
                                 : group.needsFirstUnit
                                    ? L10n.text(app.language, zh: "待设置", en: "Setup needed")
                                    : group.isMixed && group.units.count > 1
                                        ? L10n.text(app.language, zh: "多单元 · 混合状态", en: "Multiple units · Mixed")
                                        : UIOverhaulCopy.usage(group.primaryUsageState, language: app.language))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color.hpMuted)
                            if count > 1 {
                                Text("·")
                                    .foregroundStyle(Color.hpSubtle)
                                Text("\(count)")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color.hpMuted)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.property.manage.\(group.propertyId)")

            if !visibleUnits.isEmpty {
                Rectangle().fill(Color.hpLine.opacity(0.7)).frame(height: 1)
                    .padding(.horizontal, 14)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)], alignment: .leading, spacing: 0) {
                    ForEach(visibleUnits) { unit in
                        unitButton(unit)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 3)
                if !group.isExplicitWholeHome && group.units.count > 3 {
                    Button(action: openAllUnits) {
                        HStack(spacing: 5) {
                            Text(app.text(.propertyAllUnitsCount).replacingOccurrences(of: "{count}", with: "\(group.units.count)"))
                            Image(systemName: "arrow.right").font(.caption2.weight(.semibold))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.hpGreenDark)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.property.all-units.\(group.propertyId)")
                }
            }
        }
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.hpLine.opacity(0.8)))
        .shadow(color: Color(hex: 0x263C32).opacity(0.035), radius: 10, y: 5)
        .task(id: group.propertyId) { await loadCover() }
        .onReceive(NotificationCenter.default.publisher(for: .propertyPhotosDidChange)) { notification in
            guard let changedPropertyID = notification.userInfo?["propertyId"] as? String,
                  changedPropertyID == group.propertyId else { return }
            Task { await loadCover(force: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .propertyCoverCacheDidClear)) { _ in
            coverLoadGeneration += 1
            PropertyCoverCache.shared.removeAll()
            PropertyCoverImageCache.shared.removeAll()
            cover = nil
        }
        .accessibilityElement(children: .contain)
    }

    private func unitButton(_ unit: Membership) -> some View {
        let usage = UnitUsageState.resolve(activeTenancyId: unit.activeTenancyId ?? unit.tenancyId, usageMode: unit.usageMode)
        let isSelected = app.session.context.selectedKey == unit.contextKey
        return Button { openUnit(unit) } label: {
            HStack(spacing: 7) {
                Circle().fill(toneColor(usage)).frame(width: 5, height: 5)
                Text(unit.unitName)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.hpGreenDark : Color.hpInk)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.hpGreen)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.property.unit.\(unit.unitId)")
        .accessibilityLabel(Text(app.text(.propertyOpenUnit).replacingOccurrences(of: "{unit}", with: unit.unitName)))
        .accessibilityValue(Text(UIOverhaulCopy.usage(usage, language: app.language)))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func toneColor(_ state: UnitUsageState) -> Color {
        switch state {
        case .rented: Color.hpGreen
        case .rentalReady: Color.hpAmber
        case .ownerOccupied: Color.hpBlue
        case .unavailable: Color.hpRed
        case .unknown: Color.hpSubtle
        }
    }

    private func loadCover(force: Bool = false) async {
        coverLoadGeneration += 1
        let generation = coverLoadGeneration
        guard let service = app.session.propertyData as? PropertyV2DataServicing else {
            cover = nil
            return
        }
        if !force, let cached = PropertyCoverCache.shared.photo(for: group.propertyId) {
            cover = cached
            return
        }
        if force { PropertyCoverCache.shared.remove(propertyID: group.propertyId) }
        let selected = await PropertyPortfolioCover.load(
            propertyID: group.propertyId,
            unitIDs: group.units.map(\.unitId),
            service: service,
            tokenProvider: { try await app.session.propertyAccessToken() }
        )
        guard !Task.isCancelled, generation == coverLoadGeneration else { return }
        cover = selected
        PropertyCoverCache.shared.set(photo: selected, for: group.propertyId)
    }

    private func tone(_ state: UnitUsageState) -> HPBadgeTone {
        switch state {
        case .rented: .success
        case .rentalReady: .warning
        case .ownerOccupied: .info
        case .unavailable: .danger
        case .unknown: .neutral
        }
    }
}

private struct TenantHomeContent: View {
    @EnvironmentObject private var app: AppModel
    @Binding var showRentalGuide: Bool
    @Binding var showPropertyWorkspace: Bool
    let openMarketApplications: () -> Void
    let openMessages: () -> Void
    let openMaintenance: () -> Void

    private var selected: Membership? { app.session.selectedMembership }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let selected, selected.hasActiveTenancy {
                VStack(alignment: .leading, spacing: 8) {
                    Text(app.text(.rentalYourHome)).font(.title2.bold())
                    Text(selected.propertyName).font(.headline)
                    Text(selected.normalizedUnitId == nil ? app.text(.propertyLayoutHomeLabel) : selected.unitName)
                        .font(.caption)
                        .foregroundStyle(Color.hpMuted)
                    if let city = selected.city, let state = selected.state, !city.isEmpty {
                        Text("\(city), \(state)").font(.caption).foregroundStyle(Color.hpMuted)
                    }
                    HPBadge(text: L10n.text(app.language, zh: "当前租约", en: "Active tenancy"), tone: .success)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(18)
                .background(LinearGradient(colors: [Color.hpGreenSoft, Color.hpPaper], startPoint: .topLeading, endPoint: .bottomTrailing))
                .clipShape(RoundedRectangle(cornerRadius: 18))
                Button { showRentalGuide = true } label: { Label(app.text(.rentalYourHome), systemImage: "house.lodge") }
                    .buttonStyle(HPPrimaryButtonStyle()).accessibilityIdentifier("home.open-rental")
                HStack(spacing: 10) {
                    if app.session.maintenanceData != nil {
                        Button(action: openMaintenance) { Label(app.mt(MKey.title), systemImage: "wrench") }
                            .accessibilityIdentifier("home.open-maintenance")
                    }
                    if app.session.messagesData != nil {
                        Button(action: openMessages) { Label(app.text(.messagesOpen), systemImage: "message") }
                            .accessibilityIdentifier("home.open-messages")
                    }
                }.buttonStyle(HPSecondaryButtonStyle())
            } else {
                HPStatePanel(title: L10n.text(app.language, zh: "还没有当前住所", en: "No current home"), message: L10n.text(app.language, zh: "接受房东邀请后，可在这里查看房屋指南、规则、维修和消息。也可以先去市场查看我的申请。", en: "Accept a landlord invitation to see guides, rules, maintenance and messages. You can also track applications in Market."), icon: "key")
                Button(action: openMarketApplications) {
                    Label(L10n.text(app.language, zh: "查看市场与我的申请", en: "Browse market & my applications"), systemImage: "storefront")
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier("home.tenant-browse-market")
            }
        }
    }
}

private struct SettingsView: View {
    @EnvironmentObject private var app: AppModel
    let resetNonce: Int
    let onDirtyChange: (Bool) -> Void
    let onRequestRoleChange: (UserRole, Membership?, @escaping () -> Void) -> Void
    let onRequestSignOut: (@escaping () -> Void) -> Void
    @State private var displayName = ""
    @State private var preferredLanguage: AppLanguage = .en
    @State private var didSeed = false
    @State private var showNotificationsPreferences = false
    @State private var showPrivacyForCurrentProperty = false
    @FocusState private var isDisplayNameFocused: Bool

    private var isDirty: Bool {
        displayName != (session.profile?.displayName ?? "") || preferredLanguage != session.profile?.preferredLanguage
    }

    private var session: AppSessionModel { app.session }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    profileCard
                    roleCard
                    preferenceLinks
                    supportCard
                    Button { onRequestSignOut { Task { await app.signOut() } } } label: {
                        if session.isSigningOut { ProgressView() } else { Label(app.text(.commonLogout), systemImage: "rectangle.portrait.and.arrow.right") }
                    }
                    .buttonStyle(HPSecondaryButtonStyle())
                    .foregroundStyle(Color.hpRed)
                    .accessibilityIdentifier("home.sign-out")
                }.padding(18).frame(maxWidth: 680).frame(maxWidth: .infinity)
            }
            .background(Color.hpCanvas)
            .navigationTitle(L10n.text(app.language, zh: "设置", en: "Settings"))
            .onAppear(perform: seed)
            .onChange(of: session.profile) { _, _ in seed() }
            .onChange(of: resetNonce) { _, _ in resetToSavedProfile() }
            .onChange(of: isDirty) { _, dirty in onDirtyChange(dirty) }
            .onDisappear { onDirtyChange(false) }
            .sheet(isPresented: $showNotificationsPreferences) {
                if let model = app.notificationCenter { NotificationPreferencesView(model: model).environmentObject(app) }
            }
            .sheet(isPresented: $showPrivacyForCurrentProperty) {
                if let visibilityData = session.profileVisibilityData,
                   let selected = session.selectedMembership,
                   selected.appRole == .landlord {
                    NavigationStack {
                        ProfileVisibilityView(
                            propertyId: selected.propertyId,
                            unitId: selected.unitId,
                            unitName: selected.unitName,
                            initialTenancyId: selected.tenancyId,
                            service: visibilityData,
                            tokenProvider: { try await session.propertyAccessToken() }
                        )
                            .environmentObject(app)
                            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(app.text(.commonDone)) { showPrivacyForCurrentProperty = false } } }
                    }
                }
            }
        }
    }

    private var profileCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(app.text(.homeAccountSettings)).font(.headline)
            TextField(app.text(.homeDisplayName), text: $displayName)
                .textContentType(.name).padding(12).background(Color.hpCanvas).clipShape(RoundedRectangle(cornerRadius: 11))
                .focused($isDisplayNameFocused)
                .accessibilityIdentifier("home.display-name-field")
            HStack {
                languageButton(.en, "English")
                languageButton(.zhHans, "简体中文")
            }
            profileFeedback
            saveProfileButton
        }.hpCard()
    }

    @ViewBuilder
    private var profileFeedback: some View {
        if session.profileSaved {
            Label(app.text(.homeProfileSaved), systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(Color.hpGreen)
                .accessibilityIdentifier("home.profile-saved")
        }
        if let error = session.actionError {
            Text(profileErrorMessage(error))
                .font(.caption)
                .foregroundStyle(Color.hpRed)
                .accessibilityIdentifier("home.profile-error")
        }
    }

    private var saveProfileButton: some View {
        Button {
            Task { await saveProfile() }
        } label: {
            Text(app.text(session.isSavingProfile ? .commonSaving : .homeSaveProfile))
        }
        .buttonStyle(HPPrimaryButtonStyle())
        .disabled(session.isSavingProfile || session.profile == nil)
        .accessibilityIdentifier("home.save-profile")
    }

    private func profileErrorMessage(_ error: AUTHErrorPresentation) -> String {
        app.text(errorCopy(error))
    }

    @MainActor
    private func saveProfile() async {
        isDisplayNameFocused = false
        await session.saveProfile(displayName: displayName, preferredLanguage: preferredLanguage)
        guard session.profileSaved, let profile = session.profile else { return }
        displayName = profile.displayName
        preferredLanguage = profile.preferredLanguage
    }

    private var roleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text(app.language, zh: "角色与当前房屋", en: "Role & current home")).font(.headline)
            ForEach([UserRole.landlord, .tenant], id: \.self) { role in
                Button {
                    let row = session.context.memberships(for: role).first
                    onRequestRoleChange(role, row) {
                        app.selectedRole = role
                        if let row { session.select(row) }
                    }
                } label: {
                    HStack {
                        Image(systemName: role == .landlord ? "building.2" : "key")
                        Text(role == .landlord ? app.text(.homeRoleLandlord) : app.text(.homeRoleTenant))
                        Spacer()
                        if app.selectedRole == role { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.hpGreen) }
                    }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.role.\(role.rawValue)")
            }
            if let selected = session.selectedMembership {
                Text("\(selected.propertyName) · \(selected.scopeDisplayName)").font(.caption).foregroundStyle(Color.hpMuted)
            }
        }.hpCard()
    }

    private var preferenceLinks: some View {
        VStack(spacing: 0) {
            settingsRow("bell", L10n.text(app.language, zh: "消息与通知", en: "Messages & notifications"), action: { showNotificationsPreferences = true })
            Divider()
            Button {
                showPrivacyForCurrentProperty = true
            } label: {
                settingsRow("shield", L10n.text(app.language, zh: "隐私与资料可见性", en: "Privacy & visibility"), detail: L10n.text(app.language, zh: "在具体房屋中管理共享", en: "Manage sharing inside each property"))
            }
            .buttonStyle(.plain)
            .disabled(session.selectedMembership?.appRole != .landlord || session.profileVisibilityData == nil)
            .accessibilityIdentifier("settings.privacy-current-property")
            Divider()
            settingsRow("globe", L10n.text(app.language, zh: "语言与地区", en: "Language & region"), detail: app.language == .zhHans ? "简体中文" : "English")
        }.hpCard(padding: 4)
    }

    private var supportCard: some View {
        VStack(spacing: 0) {
            settingsRow("questionmark.circle", L10n.text(app.language, zh: "帮助与操作手册", en: "Help & guide"), detail: app.text(.homeSecurePreviewNote))
            Divider()
            settingsRow("info.circle", L10n.text(app.language, zh: "关于 Aircnc", en: "About Aircnc"), detail: "0.1.0")
        }.hpCard(padding: 4)
    }

    private func settingsRow(_ icon: String, _ title: String, detail: String? = nil, action: (() -> Void)? = nil) -> some View {
        Button { action?() } label: {
            HStack(spacing: 11) {
                Image(systemName: icon).frame(width: 26).foregroundStyle(Color.hpGreen)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.hpInk)
                    if let detail { Text(detail).font(.caption2).foregroundStyle(Color.hpMuted).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer()
                if action != nil { Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.hpSubtle) }
            }.padding(.horizontal, 12).padding(.vertical, 11).frame(minHeight: 48)
        }.buttonStyle(.plain)
    }

    private func languageButton(_ language: AppLanguage, _ title: String) -> some View {
        Button { preferredLanguage = language; app.language = language } label: {
            Text(title).font(.caption.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 42)
                .foregroundStyle(preferredLanguage == language ? Color.hpGreen : Color.hpMuted)
                .background(preferredLanguage == language ? Color.hpGreenSoft : Color.hpCanvas)
                .clipShape(RoundedRectangle(cornerRadius: 11))
        }
        .accessibilityIdentifier("home.language.\(language.rawValue)")
    }

    private func seed() {
        guard let profile = session.profile else { return }
        if !didSeed || displayName.isEmpty { displayName = profile.displayName }
        preferredLanguage = profile.preferredLanguage
        app.language = profile.preferredLanguage
        didSeed = true
        onDirtyChange(isDirty)
    }

    private func resetToSavedProfile() {
        guard let profile = session.profile else { return }
        displayName = profile.displayName
        preferredLanguage = profile.preferredLanguage
        app.language = profile.preferredLanguage
        onDirtyChange(false)
    }
}

@MainActor
private final class PropertyCoverCache {
    static let shared = PropertyCoverCache()
    private var photos: [String: UnitPhotoRecord] = [:]

    func photo(for propertyID: String) -> UnitPhotoRecord? { photos[propertyID] }
    func set(photo: UnitPhotoRecord?, for propertyID: String) { photos[propertyID] = photo }
    func remove(propertyID: String) { photos[propertyID] = nil }
    func removeAll() { photos.removeAll() }
}

@MainActor
private final class PropertyCoverImageCache {
    static let shared = PropertyCoverImageCache()
    private let cache = NSCache<NSString, UIImage>()

    func image(for photoID: String) -> UIImage? { cache.object(forKey: photoID as NSString) }
    func set(_ image: UIImage, for photoID: String) { cache.setObject(image, forKey: photoID as NSString) }
    func removeAll() { cache.removeAllObjects() }
}

private struct PropertyCoverImage: View {
    let photo: UnitPhotoRecord
    let service: PropertyV2DataServicing?
    let tokenProvider: () async throws -> String
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { proxy in
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .accessibilityIdentifier("home.property.cover.image.\(photo.id)")
                } else {
                    Color.hpGreenSoft
                        .overlay(Image(systemName: "photo").font(.title2).foregroundStyle(Color.hpGreen.opacity(0.55)))
                }
            }
        }
        .accessibilityValue(image == nil ? "loading" : "loaded")
        .task(id: photo.id) {
            image = nil
            if let cached = PropertyCoverImageCache.shared.image(for: photo.id) {
                image = cached
                return
            }
            guard let service, let token = try? await tokenProvider(),
                  let data = try? await service.downloadPhotoData(
                    bucket: "home-photos", storagePath: photo.storagePath,
                    namespaceID: photo.unitId ?? photo.propertyId, accessToken: token
                  ),
                  let downloaded = UIImage(data: data), !Task.isCancelled else { return }
            image = downloaded
            PropertyCoverImageCache.shared.set(downloaded, for: photo.id)
        }
    }
}

private extension Notification.Name {
    static let openMaintenanceTab = Notification.Name("aircnc.openMaintenanceTab")
    static let openMessagesTab = Notification.Name("aircnc.openMessagesTab")
}
