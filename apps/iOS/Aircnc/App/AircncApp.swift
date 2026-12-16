import SwiftUI

@main
struct AircncApp: App {
    @UIApplicationDelegateAdaptor(AircncAppDelegate.self) private var appDelegate
    @StateObject private var app: AppModel

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        #if DEBUG
        if let fixture = UITestFixtures.makeAppModelIfRequested(
            launchArguments: arguments,
            userDefaults: .standard,
            preferredLanguages: Locale.preferredLanguages
        ) {
            _app = StateObject(wrappedValue: fixture)
        } else {
            _app = StateObject(wrappedValue: AppModel())
        }
        #else
        _app = StateObject(wrappedValue: AppModel())
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .task { app.attachPushCoordinator() }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        ZStack {
            Color.hpCanvas.ignoresSafeArea()
            if app.isRestoringSession {
                SessionRestoreView()
            } else {
                switch app.screen {
                case .welcome:
                    WelcomeView()
                        .transition(.opacity)
                case .auth:
                    AuthFlowView()
                        .transition(.opacity)
                case .home:
                    RootShellView()
                        .transition(.opacity)
                case .gallery:
                    DesignGalleryView()
                        .transition(.opacity)
                case .preview:
                    RolePreviewView(role: app.selectedRole)
                        .transition(.opacity)
                case .publicMarket:
                    MarketplaceHomeView(
                        service: app.marketplaceService,
                        isSignedIn: false,
                        onSignIn: { listingID in app.requestMarketplaceSignIn(listingID: listingID) },
                        onClose: { app.screen = .welcome }
                    )
                    .environmentObject(app)
                    .transition(.opacity)
                case .invitation:
                    if let invitationData = app.session.invitationData {
                        InvitationLandingView(
                            initialToken: app.pendingInvitationToken,
                            service: invitationData,
                            auth: app.session.auth,
                            onVerified: { session in
                                await app.session.activate(session)
                                app.didCompleteAuthentication()
                            },
                            authenticatedTokenProvider: { try await app.session.propertyAccessToken() },
                            onAccepted: { accepted in
                                await app.finishInvitationAcceptance(accepted)
                            },
                            onGoHome: { app.returnFromInvitation() }
                        )
                        .id("invitation-landing")
                        .transition(.opacity)
                    } else {
                        WelcomeView()
                    }
                }
            }
        }
        .overlay(alignment: .top) {
                if app.screen == .home, let alert = app.messageCenter?.latestAlert {
                    Button {
                        let route = alert.route
                        app.messageCenter?.dismissAlert()
                        app.pendingMessageRoute = route
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "message.badge.fill")
                                .foregroundStyle(Color.hpGreen)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.text(.messagesOpen))
                                    .font(.caption.weight(.semibold))
                                Text(alert.unitName)
                                    .font(.caption2)
                                    .foregroundStyle(Color.hpMuted)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(Color.hpMuted)
                        }
                        .padding(13)
                        .background(Color.hpPaper)
                        .clipShape(RoundedRectangle(cornerRadius: 15))
                        .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.hpLine))
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                        .padding(.horizontal, 18)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.message-alert")
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
        }
        .animation(.easeInOut(duration: 0.18), value: app.screen)
        .onOpenURL { app.handleOpenURL($0) }
    }
}

private struct SessionRestoreView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        VStack(spacing: 18) {
            HPBrand()
            ProgressView()
                .tint(Color.hpGreen)
            Text(app.text(.commonLoading))
                .font(.caption)
                .foregroundStyle(Color.hpMuted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("session.restoring")
    }
}
