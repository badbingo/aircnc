import SwiftUI

struct DesignGalleryView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    HPBrand(compact: true)
                    Spacer()
                    HPLanguageToggle()
                }
                Button(app.text(.galleryBackToWelcome)) { app.returnToWelcome() }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.hpGreen)

                Text("HOME PILOT / UI FOUNDATION")
                    .font(.system(size: 9, weight: .bold)).tracking(1.5).foregroundStyle(Color.hpGreen)
                Text(app.text(.galleryTitle))
                    .font(.system(size: 27, weight: .semibold, design: .rounded))
                    .tracking(-0.8)
                    .fixedSize(horizontal: false, vertical: true)
                Text(app.text(.gallerySubtitle))
                    .font(.subheadline).foregroundStyle(Color.hpMuted).fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 15) {
                    Text(app.text(.galleryButtons)).font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(Color.hpMuted)
                    Button(app.text(.galleryPrimary)) {}.buttonStyle(HPPrimaryButtonStyle())
                    Button(app.text(.gallerySecondary)) {}.buttonStyle(HPSecondaryButtonStyle())
                }.hpCard()

                VStack(alignment: .leading, spacing: 14) {
                    Text(app.text(.galleryStates)).font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(Color.hpMuted)
                    HStack {
                        HPBadge(text: app.text(.galleryBadgeNew), tone: .info)
                        HPBadge(text: app.text(.galleryBadgeProgress), tone: .warning)
                        HPBadge(text: app.text(.galleryBadgeResolved), tone: .success)
                    }
                    HPStatePanel(title: app.text(.galleryEmptyTitle), message: app.text(.galleryEmptyBody))
                    HPStatePanel(title: app.text(.galleryErrorTitle), message: app.text(.galleryErrorBody), icon: "bell.fill", tone: .danger)
                }.hpCard()

                VStack(alignment: .leading, spacing: 14) {
                    Text(app.text(.galleryForm)).font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(Color.hpMuted)
                    HPFieldPreview()
                }.hpCard()

                Text(app.text(.galleryLongTextPreview))
                    .font(.subheadline)
                    .foregroundStyle(Color(hex: 0x4f625b))
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .hpCard()

                Button(app.text(.galleryBackToWelcome)) { app.returnToWelcome() }
                    .buttonStyle(HPSecondaryButtonStyle())
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color.hpCanvas)
        .navigationBarBackButtonHidden(true)
    }
}
