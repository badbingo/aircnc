import Foundation
import Combine

enum AppSessionPhase: Equatable {
    case signedOut
    case authenticated
}

enum HomeLoadState: Equatable {
    case idle
    case loading
    case loaded
    case error(AUTHErrorPresentation)
}

/// UI-safe error categories only. Server detail strings and tokens are never
/// published to views or logs.
enum AUTHErrorPresentation: String, Equatable {
    case configuration
    case invalidEmail
    case invalidCode
    case invalidCredentials
    case rateLimited
    case network
    case forbidden
    case server
    case cancelled
    case unavailable

    init(_ kind: AuthErrorKind) {
        switch kind {
        case .configuration: self = .configuration
        case .invalidEmail: self = .invalidEmail
        case .invalidCode: self = .invalidCode
        case .invalidCredentials, .missingSession: self = .invalidCredentials
        case .rateLimited: self = .rateLimited
        case .network: self = .network
        case .forbidden: self = .forbidden
        case .server: self = .server
        case .unavailable: self = .unavailable
        case .cancelled: self = .cancelled
        }
    }

    var kind: AuthErrorKind {
        switch self {
        case .configuration: .configuration
        case .invalidEmail: .invalidEmail
        case .invalidCode: .invalidCode
        case .invalidCredentials: .invalidCredentials
        case .rateLimited: .rateLimited
        case .network: .network
        case .forbidden: .forbidden
        case .server: .server
        case .cancelled: .cancelled
        case .unavailable: .unavailable
        }
    }
}

@MainActor
final class AppSessionModel: ObservableObject {
    @Published private(set) var phase: AppSessionPhase = .signedOut
    @Published private(set) var loadState: HomeLoadState = .idle
    @Published private(set) var profile: Profile?
    @Published private(set) var context = SessionContext()
    @Published private(set) var isSavingProfile = false
    @Published private(set) var isSigningOut = false
    @Published private(set) var profileSaved = false
    @Published var actionError: AUTHErrorPresentation?
    @Published private(set) var sessionExpiredNotice = false

    let isConfigured: Bool
    let auth: AuthServicing?
    let accounts: AccountDataServicing?
    let propertyData: PropertyDataServicing?
    let invitationData: InvitationDataServicing?
    let profileVisibilityData: ProfileVisibilityDataServicing?
    let rentalData: MyRentalDataServicing?
    let messagesData: MessagesDataServicing?
    let maintenanceData: MaintenanceDataServicing?
    let householdServiceData: HouseholdServiceProviding?
    let notificationsData: NotificationDataServicing?
    let messagesRealtime: MessagesRealtimeServicing?
    let emailLinks: EmailLinkCoordinator?

    let apple: AppleSignInCoordinating
    private let sessionStore: SessionStoring
    private var session: AuthSession?
    private var generation = UUID()
    private var refreshTask: Task<AuthSession, Error>?
    private var preferredContextKey: MembershipContextKey?
    private let contextStore: SelectedContextStoring?

    var onAuthenticated: (() -> Void)?
    var onSessionInvalidated: (() -> Void)?
    var onProfileLanguage: ((AppLanguage) -> Void)?

    var accessToken: String? { session?.accessToken }
    var userEmail: String? { session?.user.email }
    var userId: String? { session?.user.id }
    var generationForPush: UUID { generation }
    var selectedMembership: Membership? { context.selectedMembership }

    init(
        isConfigured: Bool,
        auth: AuthServicing?,
        accounts: AccountDataServicing?,
        propertyData: PropertyDataServicing? = nil,
        invitationData: InvitationDataServicing? = nil,
        profileVisibilityData: ProfileVisibilityDataServicing? = nil,
        rentalData: MyRentalDataServicing? = nil,
        messagesData: MessagesDataServicing? = nil,
        maintenanceData: MaintenanceDataServicing? = nil,
        householdServiceData: HouseholdServiceProviding? = nil,
        notificationsData: NotificationDataServicing? = nil,
        messagesRealtime: MessagesRealtimeServicing? = nil,
        sessionStore: SessionStoring = KeychainSessionStore(),
        emailLinks: EmailLinkCoordinator? = nil,
        contextStore: SelectedContextStoring? = nil,
        apple: AppleSignInCoordinating? = nil
    ) {
        self.isConfigured = isConfigured
        self.auth = auth
        self.accounts = accounts
        self.propertyData = propertyData ?? (accounts as? PropertyDataServicing)
        self.invitationData = invitationData ?? (accounts as? InvitationDataServicing)
        self.profileVisibilityData = profileVisibilityData ?? (accounts as? ProfileVisibilityDataServicing)
        self.rentalData = rentalData ?? (accounts as? MyRentalDataServicing)
        self.messagesData = messagesData ?? (accounts as? MessagesDataServicing)
        self.maintenanceData = maintenanceData ?? (accounts as? MaintenanceDataServicing)
        self.householdServiceData = householdServiceData ?? (accounts as? HouseholdServiceProviding)
        self.notificationsData = notificationsData ?? (accounts as? NotificationDataServicing)
        self.messagesRealtime = messagesRealtime
        self.sessionStore = sessionStore
        self.contextStore = contextStore
        self.apple = apple ?? AppleSignInCoordinator()
        if let auth {
            self.emailLinks = emailLinks ?? EmailLinkCoordinator(
                auth: auth,
                verifierStore: KeychainPKCEStore()
            )
        } else {
            self.emailLinks = nil
        }
    }

    convenience init(config: PublicSupabaseConfig?) {
        let client = config.map { SupabaseAPIClient(config: $0) }
        let realtime = config.map { SupabaseMessagesRealtime(config: $0) }
        self.init(
            isConfigured: config != nil, auth: client, accounts: client,
            propertyData: client, messagesData: client, maintenanceData: client,
            messagesRealtime: realtime
        )
    }

    func restore() {
        guard isConfigured else {
            phase = .signedOut
            return
        }
        do {
            session = try sessionStore.loadSession()
            if session != nil {
                generation = UUID()
                profile = nil
                context = SessionContext()
                loadState = .idle
                sessionExpiredNotice = false
                phase = .authenticated
            } else {
                phase = .signedOut
            }
        } catch {
            // A corrupt/unreadable item must not strand the user at launch.
            try? sessionStore.clearSession()
            session = nil
            phase = .signedOut
        }
    }

    func activate(_ newSession: AuthSession) async {
        generation = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        session = newSession
        profile = nil
        context = SessionContext()
        loadState = .idle
        actionError = nil
        profileSaved = false
        sessionExpiredNotice = false
        do { try sessionStore.saveSession(newSession) } catch { /* in-memory session still works for this run. */ }
        phase = .authenticated
        onAuthenticated?()
        await loadAccount()
    }

    func loadAccount(preferredKey: MembershipContextKey? = nil) async {
        guard let currentSession = session else {
            phase = .signedOut
            return
        }
        guard let accounts else {
            loadState = .error(.configuration)
            return
        }
        let currentGeneration = generation
        let userId = currentSession.user.id
        loadState = .loading
        actionError = nil

        do {
            let token = try await validAccessToken()
            async let profileResult = accounts.loadProfile(userId: userId, accessToken: token)
            async let membershipResult = accounts.loadMemberships(accessToken: token)
            let (loadedProfile, rows) = try await (profileResult, membershipResult)
            guard generation == currentGeneration, self.session?.user.id == userId else { return }
            profile = loadedProfile
            let savedKey = preferredKey ?? contextStore?.load(userId: userId)
            context.replaceMemberships(rows, preferredKey: savedKey)
            if let selected = context.selectedKey {
                contextStore?.save(selected, userId: userId)
            }
            loadState = .loaded
            onProfileLanguage?(loadedProfile.preferredLanguage)
        } catch {
            guard generation == currentGeneration else { return }
            let presentation = mapError(error)
            if presentation == .invalidCredentials {
                invalidateSession(notify: true)
            } else {
                loadState = .error(presentation)
            }
        }
    }

    func select(_ membership: Membership) {
        context.select(membership)
        if let userId, let selected = context.selectedKey {
            contextStore?.save(selected, userId: userId)
        }
        actionError = nil
    }

    func saveProfile(displayName: String, preferredLanguage: AppLanguage) async {
        guard var profile, let userId, let accounts else { return }
        let saveGeneration = generation
        let trimmed = String(displayName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard !isSavingProfile else { return }
        isSavingProfile = true
        profileSaved = false
        actionError = nil
        defer { isSavingProfile = false }

        var draft = profile
        draft.displayName = trimmed
        draft.preferredLanguage = preferredLanguage
        do {
            let token = try await validAccessToken()
            let saved = try await accounts.updateProfile(draft, accessToken: token)
            guard generation == saveGeneration, self.userId == userId else { return }
            self.profile = saved
            onProfileLanguage?(saved.preferredLanguage)
            profileSaved = true
        } catch {
            guard generation == saveGeneration else { return }
            let presentation = mapError(error)
            if presentation == .invalidCredentials {
                invalidateSession(notify: true)
            } else {
                actionError = presentation
            }
        }
    }

    func signOut() async {
        guard !isSigningOut else { return }
        isSigningOut = true
        let current = session
        // Local removal happens first: offline users must remain able to exit.
        try? sessionStore.clearSession()
        resetAfterSignOut()
        if let auth {
            _ = try? await auth.signOut(current)
        }
        isSigningOut = false
    }

    func handleSessionExpired() {
        invalidateSession(notify: true)
    }

    func propertyAccessToken() async throws -> String {
        try await validAccessToken()
    }

    func refreshAfterPropertyChange(preferredKey: MembershipContextKey? = nil) async {
        await loadAccount(preferredKey: preferredKey ?? context.selectedKey)
        NotificationCenter.default.post(name: .propertyPortfolioDidChange, object: nil)
    }

    private func validAccessToken() async throws -> String {
        guard let current = session else { throw AircncError(.missingSession) }
        guard current.isExpired() else { return current.accessToken }
        guard !current.refreshToken.isEmpty, let auth else { throw AircncError(.missingSession) }
        let requestGeneration = generation
        let requestUserId = current.user.id
        if let refreshTask {
            let refreshed = try await refreshTask.value
            guard generation == requestGeneration, session?.user.id == requestUserId else {
                throw AircncError(.cancelled)
            }
            return refreshed.accessToken
        }
        let refreshClient = auth
        let task = Task {
            try await refreshClient.refreshedSession(current)
        }
        refreshTask = task
        defer {
            if generation == requestGeneration { refreshTask = nil }
        }
        do {
            let refreshed = try await task.value
            // A sign-out/account switch may finish while the refresh request is
            // in flight. Never persist or publish that stale account's tokens.
            guard generation == requestGeneration, session?.user.id == requestUserId else {
                throw AircncError(.cancelled)
            }
            try sessionStore.saveSession(refreshed)
            session = refreshed
            return refreshed.accessToken
        } catch {
            guard generation == requestGeneration, session?.user.id == requestUserId else {
                throw AircncError(.cancelled)
            }
            if let aircnc = error as? AircncError, aircnc.isAuthenticationFailure {
                invalidateSession(notify: true)
            }
            throw error
        }
    }

    private func invalidateSession(notify: Bool) {
        try? sessionStore.clearSession()
        resetAfterSignOut()
        if notify {
            sessionExpiredNotice = true
            onSessionInvalidated?()
        }
    }

    private func resetAfterSignOut() {
        generation = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        session = nil
        profile = nil
        context = SessionContext()
        NotificationCenter.default.post(name: .propertyCoverCacheDidClear, object: nil)
        loadState = .idle
        profileSaved = false
        actionError = nil
        phase = .signedOut
        onSessionInvalidated?()
    }

    private func mapError(_ error: Error) -> AUTHErrorPresentation {
        if let aircnc = error as? AircncError {
            return AUTHErrorPresentation(aircnc.kind)
        }
        return AUTHErrorPresentation(AircncErrorClassifier.transport(error).kind)
    }
}

extension Notification.Name {
    static let propertyPhotosDidChange = Notification.Name("aircnc.propertyPhotosDidChange")
    static let propertyCoverCacheDidClear = Notification.Name("aircnc.propertyCoverCacheDidClear")
    static let propertyPortfolioDidChange = Notification.Name("aircnc.propertyPortfolioDidChange")
}
