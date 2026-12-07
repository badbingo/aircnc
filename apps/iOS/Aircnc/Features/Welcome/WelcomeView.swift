import SwiftUI

struct WelcomeView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    HPBrand()
                    Spacer()
                    HStack(spacing: 12) {
                        Button(app.text(.welcomeGallery)) {
                            app.screen = .gallery
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.hpMuted)
                        .accessibilityIdentifier("welcome.gallery")
                        HPLanguageToggle()
                    }
                }

                VStack(alignment: .leading, spacing: 16) {
                    Label(app.text(.welcomeEyebrow), systemImage: "sparkle")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.3)
                        .foregroundStyle(Color.hpGreen)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.text(.welcomeTitleLine1))
                        Text(app.text(.welcomeTitleLine2))
                            .foregroundStyle(Color.hpGreen)
                    }
                    .font(.system(size: app.language == .zhHans ? 34 : 42, weight: .semibold, design: .rounded))
                    .tracking(-1.5)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("welcome.title")

                    Text(app.text(.welcomeSubtitle))
                        .font(.subheadline)
                        .foregroundStyle(Color.hpMuted)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        FeatureChip(icon: "house.fill", text: app.text(.welcomeFeatureProfile))
                        FeatureChip(icon: "message.fill", text: app.text(.welcomeFeatureMessages))
                        FeatureChip(icon: "wrench.and.screwdriver.fill", text: app.text(.welcomeFeatureRepairs))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                HPWelcomeIllustration()
                    .frame(height: 154)

                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 12) {
                        Text("01")
                            .font(.caption2.bold())
                            .foregroundStyle(Color.hpGreen)
                            .frame(width: 28, height: 28)
                            .overlay(Circle().stroke(Color.hpLine))
                        VStack(alignment: .leading, spacing: 7) {
                            Text(app.text(.welcomeRoleTitle))
                                .font(.title3.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(app.text(.welcomeRoleSubtitle))
                                .font(.caption)
                                .foregroundStyle(Color.hpMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    VStack(spacing: 11) {
                        HPRoleOption(role: .landlord, selected: app.selectedRole == .landlord)
                            .accessibilityIdentifier("role.landlord")
                        HPRoleOption(role: .tenant, selected: app.selectedRole == .tenant)
                            .accessibilityIdentifier("role.tenant")
                    }

                    Button {
                        app.openPreview(role: app.selectedRole)
                    } label: {
                        HStack {
                            Text(app.text(.commonContinue))
                            Image(systemName: "arrow.right")
                        }
                    }
                    .buttonStyle(HPPrimaryButtonStyle())
                    .accessibilityIdentifier("welcome.continue")

                    Text(app.text(.welcomeContinueHint))
                        .font(.caption2)
                        .foregroundStyle(Color.hpSubtle)
                        .frame(maxWidth: .infinity)

                    HStack(spacing: 7) {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundStyle(Color.hpGreen)
                        Text(app.text(.welcomeFooter))
                            .font(.caption2)
                            .foregroundStyle(Color.hpMuted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                }
                .padding(20)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: HPRadius.panel, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: HPRadius.panel).stroke(Color.hpLine))
                .shadow(color: Color.hpInk.opacity(0.055), radius: 25, y: 12)

                Text(app.text(.welcomePreviewNote))
                    .font(.caption2)
                    .foregroundStyle(Color.hpSubtle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 34)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(Color.hpCanvas)
    }
}

private struct FeatureChip: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.caption2)
            Text(text).font(.caption2.weight(.medium))
        }
        .foregroundStyle(Color(hex: 0x4e625b))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.hpPaper)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.hpLine))
        .lineLimit(1)
    }
}

private struct HPWelcomeIllustration: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(hex: 0xe9efe3))
            Circle()
                .fill(Color(hex: 0xdde8d5))
                .frame(width: 128, height: 128)
                .offset(x: -70)
            Image(systemName: "house.lodge.fill")
                .font(.system(size: 66, weight: .light))
                .foregroundStyle(Color.hpGreenDark.opacity(0.78))
                .offset(x: -70, y: 4)
            VStack(alignment: .leading, spacing: 5) {
                Label(app.text(.homeProfileUpToDate), systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.hpGreen)
                Text(app.text(.homeUpToDate))
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
            }
            .padding(13)
            .background(Color.hpPaper.opacity(0.94))
            .clipShape(RoundedRectangle(cornerRadius: 13))
            .shadow(color: Color.hpInk.opacity(0.07), radius: 12, y: 6)
            .offset(x: 92, y: -30)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Circle().fill(Color(hex: 0x6a9c77)).frame(width: 7, height: 7)
                    Text(app.text(.homeRepairActive)).font(.caption.weight(.semibold))
                }
                Text(app.text(.homeUpdatedJustNow)).font(.caption2).foregroundStyle(Color.hpMuted)
            }
            .padding(13)
            .background(Color.hpPaper.opacity(0.94))
            .clipShape(RoundedRectangle(cornerRadius: 13))
            .shadow(color: Color.hpInk.opacity(0.07), radius: 12, y: 6)
            .offset(x: 75, y: 43)
        }
        .accessibilityHidden(true)
    }
}
