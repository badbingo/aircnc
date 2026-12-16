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
    var compact = false

    private var icon: String { role == .landlord ? "building.2.fill" : "key.fill" }
    private var title: CopyKey { role == .landlord ? .roleLandlordTitle : .roleTenantTitle }
    private var descriptionKey: CopyKey { role == .landlord ? .roleLandlordBody : .roleTenantBody }

    var body: some View {
        Button {
            app.selectedRole = role
        } label: {
            HStack(alignment: .center, spacing: compact ? 10 : 13) {
                Image(systemName: icon)
                    .font(compact ? .subheadline : .title3)
                    .frame(width: compact ? 34 : 43, height: compact ? 34 : 43)
                    .background(role == .landlord ? Color.hpGreenSoft : Color(hex: 0xf3eadb))
                    .foregroundStyle(role == .landlord ? Color.hpGreen : Color(hex: 0x987032))
                    .clipShape(RoundedRectangle(cornerRadius: compact ? 10 : 13))
                VStack(alignment: .leading, spacing: compact ? 2 : 5) {
                    Text(app.text(title)).font(.subheadline.weight(.semibold)).foregroundStyle(Color.hpInk)
                    Text(app.text(descriptionKey))
                        .font(compact ? .caption2 : .caption)
                        .foregroundStyle(Color.hpMuted)
                        .lineLimit(compact ? 1 : nil)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.hpGreen : Color(hex: 0xc8d0c9))
                    .font(.title3)
            }
            .padding(compact ? 11 : 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color(hex: 0xf0f6ef) : Color(hex: 0xfafaf6))
            .clipShape(RoundedRectangle(cornerRadius: compact ? 13 : 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: compact ? 13 : 16, style: .continuous)
                    .stroke(selected ? Color.hpGreen : Color(hex: 0xe8e9e2), lineWidth: selected ? 1.5 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct UnsavedFormCloseGuard {
    private(set) var pendingClose: (() -> Void)?
    var isConfirmingDiscard = false

    mutating func requestClose(isDirty: Bool, isSaving: Bool = false, close: @escaping () -> Void) {
        guard !isSaving else { return }
        guard isDirty else { close(); return }
        pendingClose = close
        isConfirmingDiscard = true
    }

    mutating func cancel() {
        pendingClose = nil
        isConfirmingDiscard = false
    }

    mutating func discard() {
        let action = pendingClose
        pendingClose = nil
        isConfirmingDiscard = false
        action?()
    }
}

private struct UnsavedFormCloseAlert: ViewModifier {
    @Binding var guardState: UnsavedFormCloseGuard
    let language: AppLanguage

    func body(content: Content) -> some View {
        content.alert(
            L10n.text(language, zh: "放弃未保存的修改？", en: "Discard unsaved changes?"),
            isPresented: $guardState.isConfirmingDiscard
        ) {
            Button(L10n.text(language, zh: "继续编辑", en: "Keep editing"), role: .cancel) {
                guardState.cancel()
            }
            .accessibilityIdentifier("unsaved.keep-editing")
            Button(L10n.text(language, zh: "放弃修改", en: "Discard changes"), role: .destructive) {
                guardState.discard()
            }
            .accessibilityIdentifier("unsaved.discard")
        } message: {
            Text(L10n.text(language, zh: "当前表单还有未保存的内容。放弃后将无法恢复。", en: "This form has unsaved changes. They will be lost if you discard them."))
        }
    }
}

extension View {
    func unsavedFormCloseAlert(_ guardState: Binding<UnsavedFormCloseGuard>, language: AppLanguage) -> some View {
        modifier(UnsavedFormCloseAlert(guardState: guardState, language: language))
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
