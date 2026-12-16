import SwiftUI
import Combine

@MainActor
final class AppModel: ObservableObject {
    @Published var language: AppLanguage {
        didSet {
            preferences.saveLanguage(language)
            guard oldValue != language else { return }
            notificationCenter?.languageDidChange()
        }
    }
    @Published var screen: AppScreen = .welcome
    @Published var selectedRole: UserRole = .landlord
    @Published private(set) var isRestoringSession = false
    @Published private(set) var launchConfigurationError = false
    @Published var pendingLinkError: AUTHErrorPresentation?
    @Published private(set) var pendingInvitationToken: String?
    @Published var invitationReturnScreen: AppScreen?
    @Published private(set) var pendingMarketplaceListingID: String?
    var marketplaceService: (any MarketplaceAPIProviding)?

    let session: AppSessionModel
    let launchArguments: [String]
    @Published private(set) var notificationCenter: NotificationCenterModel?
    @Published private(set) var messageCenter: MessageCenterModel?
    @Published var pendingMessageRoute: GlobalMessageRoute?
    private var notificationUserID: String?
    private var messageUserID: String?
    private var messageCancellable: AnyCancellable?
    private let preferences: LocalPreferenceStore
    private let configuration: PublicSupabaseConfig?
    private var isPreviewMode = false
    private var cancellables = Set<AnyCancellable>()
    private var notificationCancellable: AnyCancellable?
    private var pushCoordinator: PushNotificationCoordinator?

    init(
        userDefaults: UserDefaults = .standard,
        preferredLanguages: [String] = Locale.preferredLanguages,
        launchArguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary,
        session: AppSessionModel? = nil
    ) {
        self.launchArguments = launchArguments
        preferences = LocalPreferenceStore(userDefaults: userDefaults)
        let stored = preferences.storedLanguage()
        let launchLanguage = Self.value(for: "-uiLanguage", in: launchArguments)
        language = Self.resolveLanguage(stored: launchLanguage ?? stored, preferredLanguages: preferredLanguages)

        let role = UserRole(rawValue: Self.value(for: "-uiRole", in: launchArguments) ?? "") ?? .landlord
        selectedRole = role
        let configuration = try? PublicSupabaseConfig.read(environment: environment, infoDictionary: infoDictionary)
        self.configuration = configuration
        if let session {
            self.session = session
        } else {
            let client = configuration.map { SupabaseAPIClient(config: $0) }
            let realtime = configuration.map { SupabaseMessagesRealtime(config: $0) }
            self.session = AppSessionModel(
                isConfigured: configuration != nil,
                auth: client,
                accounts: client,
                messagesData: client,
                maintenanceData: client,
                householdServiceData: client,
                notificationsData: client,
                messagesRealtime: realtime,
                contextStore: preferences
            )
        }
        let hasDesignLaunchArgument = Self.hasPreviewLaunchArgument(launchArguments)
        switch Self.value(for: "-uiScreen", in: launchArguments) {
        case "gallery": screen = .gallery
        case "preview": screen = .preview
        case "auth": screen = .auth
        case "home": screen = .home
        case "welcome": screen = .welcome
        case "invitation":
            screen = .invitation
            pendingInvitationToken = Self.value(for: "-uiInvitationToken", in: launchArguments)
            invitationReturnScreen = self.session.phase == .authenticated ? .home : .welcome
        case "market":
            screen = .publicMarket
        default: screen = .welcome
        }
        isPreviewMode = hasDesignLaunchArgument && screen != .auth && screen != .home && screen != .invitation
        bindSession()
        if !isPreviewMode {
            restoreSession()
        }
    }

    private func bindSession() {
        session.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        session.onProfileLanguage = { [weak self] language in
            guard let self else { return }
            if self.launchArguments.firstIndex(of: "-uiLanguage") == nil {
                self.language = language
            }
        }
        session.onAuthenticated = { [weak self] in
            guard let self else { return }
            self.rebuildNotificationCenterIfNeeded(force: true)
            self.rebuildMessageCenterIfNeeded(force: true)
            self.pushCoordinator?.userDidChange()
            Task { await self.pushCoordinator?.registerAfterLogin() }
        }
        session.onSessionInvalidated = { [weak self] in
            guard let self else { return }
            self.pushCoordinator?.userDidChange()
            self.clearNotificationCenter()
            self.clearMessageCenter()
            guard !self.isPreviewMode else { return }
            self.screen = .welcome
        }
    }

    private func restoreSession() {
        guard configuration != nil else { return }
        isRestoringSession = true
        session.restore()
        if session.phase == .authenticated {
            rebuildNotificationCenterIfNeeded(force: true)
            rebuildMessageCenterIfNeeded(force: true)
            screen = .home
            Task { @MainActor in
                await session.loadAccount()
                isRestoringSession = false
            }
        } else {
            isRestoringSession = false
        }
    }

    func attachPushCoordinator() {
        guard pushCoordinator == nil else { return }
        let coordinator = PushNotificationCoordinator(session: session)
        coordinator.refreshInbox = { [weak self] in
            await self?.notificationCenter?.refresh()
        }
        pushCoordinator = coordinator
        AircncAppDelegate.pushCoordinator = coordinator
        if session.phase == .authenticated {
            Task { await coordinator.registerAfterLogin() }
        }
    }

    func notificationModelForCurrentUser() -> NotificationCenterModel? {
        rebuildNotificationCenterIfNeeded(force: false)
        return notificationCenter
    }

    private func rebuildNotificationCenterIfNeeded(force: Bool) {
        guard let userID = session.userId,
              let service = session.notificationsData else {
            clearNotificationCenter()
            return
        }
        if !force, notificationUserID == userID, notificationCenter != nil { return }
        notificationCenter?.reset()
        notificationUserID = userID
        let model = NotificationCenterModel(
            userID: userID,
            service: service,
            tokenProvider: { [weak self] in
                guard let self, self.session.userId == userID else { throw AircncError(.cancelled) }
                return try await self.session.propertyAccessToken()
            }
        )
        notificationCenter = model
        notificationCancellable = model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }

    private func clearNotificationCenter() {
        notificationCenter?.reset()
        notificationCenter = nil
        notificationCancellable?.cancel()
        notificationCancellable = nil
        notificationUserID = nil
    }

    func messageModelForCurrentUser() -> MessageCenterModel? {
        rebuildMessageCenterIfNeeded(force: false)
        return messageCenter
    }

    private func rebuildMessageCenterIfNeeded(force: Bool) {
        guard let userID = session.userId, let service = session.messagesData else {
            clearMessageCenter()
            return
        }
        if !force, messageUserID == userID, messageCenter != nil { return }
        messageCenter?.stop()
        messageUserID = userID
        let model = MessageCenterModel(
            userID: userID,
            service: service,
            tokenProvider: { [weak self] in
                guard let self, self.session.userId == userID else { throw AircncError(.cancelled) }
                return try await self.session.propertyAccessToken()
            },
            feedback: nil
        )
        messageCenter = model
        messageCancellable = model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
        model.start()
    }

    private func clearMessageCenter() {
        messageCenter?.stop()
        messageCenter = nil
        messageCancellable?.cancel()
        messageCancellable = nil
        messageUserID = nil
    }

    func openAuthentication() {
        guard configuration != nil else {
            launchConfigurationError = true
            screen = .auth
            return
        }
        screen = .auth
    }

    func openInvitation(token: String) {
        guard let token = InvitationToken.normalized(token).nilIfEmpty else { return }
        pendingInvitationToken = token
        invitationReturnScreen = session.phase == .authenticated ? .home : .welcome
        screen = .invitation
    }

    func showInvitationCodeEntry() {
        pendingInvitationToken = nil
        invitationReturnScreen = session.phase == .authenticated ? .home : .welcome
        screen = .invitation
    }

    func openPublicMarket() {
        screen = .publicMarket
    }

    func requestMarketplaceSignIn(listingID: String?) {
        pendingMarketplaceListingID = listingID
        invitationReturnScreen = nil
        openAuthentication()
    }

    func didCompleteAuthentication() {
        if invitationReturnScreen != nil {
            invitationReturnScreen = .home
            screen = .invitation
        } else {
            screen = .home
        }
    }

    func consumePendingMarketplaceListing() -> String? {
        defer { pendingMarketplaceListingID = nil }
        return pendingMarketplaceListingID
    }

    func consumePendingInvitationToken() -> String? {
        let token = pendingInvitationToken
        pendingInvitationToken = nil
        return token
    }

    func finishInvitationAcceptance(_ accepted: AcceptedInvitation) async {
        // Membership and property caches are both derived from the account
        // bootstrap. Reload them before letting the tenant return home.
        await session.refreshAfterPropertyChange(preferredKey: accepted.preferredContextKey)
        objectWillChange.send()
    }

    func returnFromInvitation() {
        screen = session.phase == .authenticated ? .home : (invitationReturnScreen ?? .welcome)
        invitationReturnScreen = nil
    }

    func handleOpenURL(_ url: URL) {
        let invitationToken = invitationToken(from: url)
        let authRoute = EmailLinkCallbackParser.parse(url)
        if invitationToken != nil && authRoute == .ignored {
            openInvitation(token: invitationToken!)
            return
        }
        guard !isPreviewMode else { return }
        guard let coordinator = session.emailLinks else {
            if let invitationToken { openInvitation(token: invitationToken) }
            return
        }
        Task { @MainActor in
            do {
                if let linkedSession = try await coordinator.handle(url) {
                    await session.activate(linkedSession)
                    if invitationToken != nil {
                        openInvitation(token: invitationToken!)
                    } else {
                        didCompleteAuthentication()
                    }
                }
            } catch {
                // An invitation link remains usable with an email code even
                // when a cross-device PKCE callback cannot be exchanged.
                if invitationToken == nil {
                    pendingLinkError = (error as? AircncError).map { AUTHErrorPresentation($0.kind) } ?? .invalidCredentials
                    screen = .auth
                }
            }
            if let invitationToken { openInvitation(token: invitationToken) }
        }
    }

    func signOut() async {
        await pushCoordinator?.unregisterForSignOut()
        let scheduler = MaintenancePlanLocalScheduler(
            propertyID: "sign-out-cleanup",
            center: UNMaintenancePlanNotificationCenter()
        )
        await scheduler.cancelAllPlanNotifications()
        await session.signOut()
        screen = .welcome
    }

    private func invitationToken(from url: URL) -> String? {
        let host = url.host?.lowercased()
        let isInvitePage = url.path == "/invite.html"
            || url.path == "/invite"
            || (host == "aircnc.cc" && url.path == "/")
            || (host == "www.aircnc.cc" && url.path == "/")
            || url.scheme?.lowercased() == "aircnc"
        guard isInvitePage || url.scheme?.lowercased() == "aircnc" else { return nil }
        let token = InvitationToken.normalized(url.absoluteString)
        return InvitationToken.isValid(token) ? token : nil
    }

    private static func hasPreviewLaunchArgument(_ arguments: [String]) -> Bool {
        arguments.contains("-uiScreen") || arguments.contains("-uiRole") || arguments.contains("-uiLanguage")
    }

    static func resolveLanguage(stored: String?, preferredLanguages: [String]) -> AppLanguage {
        if let stored, let language = AppLanguage(rawValue: stored) { return language }
        return preferredLanguages.first?.lowercased().hasPrefix("zh") == true ? .zhHans : .en
    }

    private static func value(for option: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: option), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    func text(_ key: CopyKey) -> String {
        CopyTable.text(key, language: language)
    }

    func text(_ key: CopyKey, replacing placeholders: [String: String]) -> String {
        var value = text(key)
        for (name, replacement) in placeholders {
            value = value.replacingOccurrences(of: "{\(name)}", with: replacement)
        }
        return value
    }

    func toggleLanguage() {
        language = language == .en ? .zhHans : .en
    }

    func openPreview(role: UserRole) {
        selectedRole = role
        screen = .preview
    }

    func returnToWelcome() {
        screen = .welcome
    }
}
