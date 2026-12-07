import SwiftUI

@main
struct AircncApp: App {
    @StateObject private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        ZStack {
            Color.hpCanvas.ignoresSafeArea()
            switch app.screen {
            case .welcome:
                WelcomeView()
                    .transition(.opacity)
            case .gallery:
                DesignGalleryView()
                    .transition(.opacity)
            case .preview:
                RolePreviewView(role: app.selectedRole)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: app.screen)
    }
}
