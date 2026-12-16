import SwiftUI

/// Displays server-derived translation state around the unchanged source text.
/// The caller supplies the original-text styling; this view never writes the
/// translation back to a message, event or request model.
struct TranslatableText<SourceContent: View>: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var translations: TranslationCoordinator

    let resource: TranslationResource
    let sourceText: String
    var alignment: HorizontalAlignment = .leading
    var maxWidth: CGFloat?
    var labelColor: Color = .hpMuted
    var errorColor: Color = .hpRed
    var actionColor: Color = .hpGreen
    var accessibilityPrefix: String
    @ViewBuilder let sourceContent: (String) -> SourceContent

    var body: some View {
        let state = translations.state(for: resource)
        VStack(alignment: alignment, spacing: 4) {
            if let labelKey = state.languageLabelKey {
                Text(app.text(labelKey))
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(labelColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("\(accessibilityPrefix).label.\(resource.resourceID)")
            }

            sourceContent(state.displayedText(original: sourceText))

            if let failure = state.failure, state.phase == .error {
                Text(app.text(failure == .rateLimited ? .translationRateLimited : .translationError))
                    .font(.system(size: 9))
                    .foregroundStyle(errorColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("\(accessibilityPrefix).error.\(resource.resourceID)")
            }

            Button {
                switch state.phase {
                case .translated:
                    translations.toggleOriginal(resource)
                case .loading:
                    break
                case .idle, .error:
                    Task { await translations.translate(resource)?.value }
                }
            } label: {
                HStack(spacing: 4) {
                    if state.phase == .loading {
                        ProgressView().controlSize(.mini)
                    }
                    Text(buttonTitle(state: state))
                        .font(.system(size: 10, weight: .semibold))
                        .multilineTextAlignment(alignment == .trailing ? .trailing : .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(actionColor)
            .disabled(state.phase == .loading || !translations.isAvailable)
            .accessibilityLabel(Text(buttonTitle(state: state)))
            .accessibilityIdentifier("\(accessibilityPrefix).\(resource.resourceID)")
        }
        .frame(maxWidth: maxWidth, alignment: alignment == .trailing ? .trailing : .leading)
        .onAppear { translations.prepare(resource: resource, sourceText: sourceText) }
        .onChange(of: sourceText) { _, newValue in
            translations.prepare(resource: resource, sourceText: newValue)
        }
        .onChange(of: resource) { oldValue, newValue in
            guard oldValue != newValue else { return }
            translations.reset(oldValue)
            translations.prepare(resource: newValue, sourceText: sourceText)
        }
    }

    private func buttonTitle(state: TranslationState) -> String {
        switch state.phase {
        case .loading:
            app.text(.translationTranslating)
        case .error:
            app.text(.translationRetry)
        case .translated:
            app.text(state.isShowingTranslation ? .translationShowOriginal : .translationShowTranslation)
        case .idle:
            app.text(resource.target.actionCopyKey)
        }
    }
}
