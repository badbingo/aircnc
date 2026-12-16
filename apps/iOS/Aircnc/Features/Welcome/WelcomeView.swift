import SwiftUI

struct WelcomeView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    HPBrand(compact: true)
                    Spacer()
                    HStack(spacing: 10) {
                        #if DEBUG
                        Button(app.text(.welcomeGallery)) {
                            app.screen = .gallery
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.hpMuted)
                        .accessibilityIdentifier("welcome.gallery")
                        #endif
                        HPLanguageToggle()
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(app.text(.welcomeTitleLine1))
                        .accessibilityIdentifier("welcome.title")
                    Text(app.text(.welcomeTitleLine2))
                        .foregroundStyle(Color.hpGreen)
                }
                .font(.system(size: app.language == .zhHans ? 29 : 32, weight: .semibold, design: .rounded))
                .tracking(-1.1)
                .lineSpacing(1)
                .fixedSize(horizontal: false, vertical: true)

                Text(app.text(.welcomeSubtitle))
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                    .lineSpacing(3)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    app.openPublicMarket()
                } label: {
                    Label(
                        L10n.text(app.language, zh: "浏览公开租赁市场", en: "Browse the rental market"),
                        systemImage: "storefront"
                    )
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier("welcome.market")

                VStack(alignment: .leading, spacing: 12) {
                    Text(app.text(.welcomeRoleTitle))
                        .font(.headline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(spacing: 8) {
                        HPRoleOption(role: .landlord, selected: app.selectedRole == .landlord, compact: true)
                            .accessibilityIdentifier("role.landlord")
                        HPRoleOption(role: .tenant, selected: app.selectedRole == .tenant, compact: true)
                            .accessibilityIdentifier("role.tenant")
                    }

                    Button {
                        app.openAuthentication()
                    } label: {
                        HStack {
                            Text(app.text(.welcomeSignIn))
                            Image(systemName: "arrow.right")
                        }
                    }
                    .buttonStyle(HPPrimaryButtonStyle())
                    .accessibilityIdentifier("welcome.sign-in")

                    Button {
                        app.openPreview(role: app.selectedRole)
                    } label: {
                        HStack(spacing: 6) {
                            Text(app.text(.welcomePreviewOnly))
                            Image(systemName: "eye")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.hpGreen)
                        .frame(minHeight: 32)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("welcome.continue")

                    Button {
                        app.showInvitationCodeEntry()
                    } label: {
                        Label(app.text(.homeHaveInvitationLink), systemImage: "link.badge.plus")
                            .font(.caption2.weight(.semibold))
                            .frame(minHeight: 32)
                    }
                    .foregroundStyle(Color.hpGreen)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("welcome.invitation-code")
                }
                .padding(16)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.hpLine))
                .shadow(color: Color.hpInk.opacity(0.045), radius: 18, y: 8)

                Text(app.text(.welcomePreviewNote))
                    .font(.caption2)
                    .foregroundStyle(Color.hpSubtle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 24)
            .frame(maxWidth: 580)
            .frame(maxWidth: .infinity)
        }
        .background(Color.hpCanvas)
    }
}
