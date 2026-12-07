import SwiftUI

struct HPBrand: View {
    @EnvironmentObject private var app: AppModel
    var compact = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "house.fill")
                .font(.system(size: compact ? 16 : 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: compact ? 34 : 38, height: compact ? 34 : 38)
                .background(Color.hpGreen)
                .clipShape(RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous))
            Text(app.text(.appName))
                .font(.system(size: compact ? 19 : 21, weight: .bold, design: .rounded))
                .foregroundStyle(Color.hpInk)
        }
        .accessibilityElement(children: .combine)
    }
}

struct HPLanguageToggle: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        Button {
            app.toggleLanguage()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "globe").font(.caption)
                Text(app.language == .en ? "中文" : "EN")
                    .font(.caption.weight(.semibold))
            }
            .frame(minHeight: 38)
            .padding(.horizontal, 10)
            .background(Color.hpPaper.opacity(0.8))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hpLine))
        }
        .foregroundStyle(Color.hpInk)
        .accessibilityLabel(Text(app.text(.languageSwitch)))
    }
}

struct HPRoleOption: View {
    @EnvironmentObject private var app: AppModel
    let role: UserRole
    let selected: Bool

    private var icon: String { role == .landlord ? "building.2.fill" : "key.fill" }
    private var title: CopyKey { role == .landlord ? .roleLandlordTitle : .roleTenantTitle }
    private var descriptionKey: CopyKey { role == .landlord ? .roleLandlordBody : .roleTenantBody }

    var body: some View {
        Button {
            app.selectedRole = role
        } label: {
            HStack(alignment: .top, spacing: 13) {
                Image(systemName: icon)
                    .font(.title3)
                    .frame(width: 43, height: 43)
                    .background(role == .landlord ? Color.hpGreenSoft : Color(hex: 0xf3eadb))
                    .foregroundStyle(role == .landlord ? Color.hpGreen : Color(hex: 0x987032))
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 5) {
                    Text(app.text(title)).font(.subheadline.weight(.semibold)).foregroundStyle(Color.hpInk)
                    Text(app.text(descriptionKey))
                        .font(.caption)
                        .foregroundStyle(Color.hpMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 18)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.hpGreen : Color(hex: 0xc8d0c9))
                    .font(.title3)
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color(hex: 0xf0f6ef) : Color(hex: 0xfafaf6))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(selected ? Color.hpGreen : Color(hex: 0xe8e9e2), lineWidth: selected ? 1.5 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct HPFieldPreview: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(app.text(.galleryFieldLabel)).font(.caption.weight(.semibold))
            TextField(app.text(.galleryFieldPlaceholder), text: .constant(""))
                .accessibilityIdentifier("gallery.unit-nickname")
                .textInputAutocapitalization(.never)
                .padding(13)
                .background(Color(hex: 0xfbfcf8))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.hpLine))
            Text(app.text(.galleryFieldHelp)).font(.caption2).foregroundStyle(Color.hpMuted)
        }
    }
}
