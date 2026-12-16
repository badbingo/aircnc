import SwiftUI

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 8) & 0xff) / 255,
            blue: Double(hex & 0xff) / 255,
            opacity: alpha
        )
    }

    static let hpInk = Color(hex: 0x18332e)
    static let hpMuted = Color(hex: 0x6c7974)
    static let hpSubtle = Color(hex: 0x939d98)
    static let hpPaper = Color(hex: 0xfffefb)
    static let hpCanvas = Color(hex: 0xf5f4ef)
    static let hpLine = Color(hex: 0xe5e7df)
    static let hpGreen = Color(hex: 0x176b57)
    static let hpGreenDark = Color(hex: 0x105342)
    static let hpGreenSoft = Color(hex: 0xe4f0e9)
    static let hpAmber = Color(hex: 0xa56817)
    static let hpAmberSoft = Color(hex: 0xfbf0d9)
    static let hpRed = Color(hex: 0xb64b43)
    static let hpRedSoft = Color(hex: 0xfbeae7)
    static let hpBlue = Color(hex: 0x39718a)
    static let hpBlueSoft = Color(hex: 0xe8f1f4)
}

enum HPSpacing {
    static let xs: CGFloat = 6
    static let sm: CGFloat = 10
    static let md: CGFloat = 16
    static let lg: CGFloat = 22
    static let xl: CGFloat = 30
}

enum HPRadius {
    static let small: CGFloat = 11
    static let card: CGFloat = 17
    static let panel: CGFloat = 24
}

struct HPCardModifier: ViewModifier {
    var padding: CGFloat = HPSpacing.md

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Color.hpPaper)
            .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                    .stroke(Color.hpLine, lineWidth: 1)
            }
    }
}

extension View {
    func hpCard(padding: CGFloat = HPSpacing.md) -> some View {
        modifier(HPCardModifier(padding: padding))
    }
}

struct HPSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.hpGreenDark)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .background(Color.hpPaper)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Color.hpLine, lineWidth: 1)
            }
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct HPPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .background(Color.hpGreen)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

enum HPBadgeTone {
    case neutral, info, success, warning, danger

    var foreground: Color {
        switch self {
        case .neutral: .hpMuted
        case .info: .hpBlue
        case .success: .hpGreen
        case .warning: .hpAmber
        case .danger: .hpRed
        }
    }

    var background: Color {
        switch self {
        case .neutral: Color(hex: 0xf0f1ed)
        case .info: .hpBlueSoft
        case .success: .hpGreenSoft
        case .warning: .hpAmberSoft
        case .danger: .hpRedSoft
        }
    }
}

struct HPBadge: View {
    let text: String
    var tone: HPBadgeTone = .neutral

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(tone.foreground).frame(width: 5, height: 5)
            Text(text)
                .font(.caption2.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
        .foregroundStyle(tone.foreground)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(tone.background)
        .clipShape(Capsule())
    }
}

struct HPSectionTitle: View {
    @EnvironmentObject private var app: AppModel
    let title: String
    var action: (() -> Void)?
    var actionIcon: String?

    var body: some View {
        HStack {
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.hpInk)
            Spacer()
            if let action, let actionIcon {
                Button(action: action) {
                    Image(systemName: actionIcon)
                        .font(.caption.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .background(Color.hpPaper)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hpLine))
                }
                .accessibilityLabel(Text(app.text(.commonAddUnit)))
            }
        }
        .padding(.top, 8)
    }
}

struct HPServiceIcon: View {
    let systemName: String
    var tone: HPBadgeTone = .success
    var size: CGFloat = 42

    private var colors: (foreground: Color, background: Color) {
        switch tone {
        case .neutral: (Color.hpMuted, Color(hex: 0xf0f1ed))
        case .info: (Color.hpBlue, Color.hpBlueSoft)
        case .success: (Color.hpGreen, Color.hpGreenSoft)
        case .warning: (Color.hpAmber, Color.hpAmberSoft)
        case .danger: (Color.hpRed, Color.hpRedSoft)
        }
    }

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.4, weight: .semibold))
            .foregroundStyle(colors.foreground)
            .frame(width: size, height: size)
            .background(colors.background)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct HPServicePageIntro: View {
    let icon: String
    let title: String
    let subtitle: String
    var detail: String?

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            HPServiceIcon(systemName: icon, size: 46)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.title3.bold())
                    .foregroundStyle(Color.hpInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Label(detail, systemImage: "iphone")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.hpMuted)
                        .padding(.top, 1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [Color.hpGreenSoft.opacity(0.9), Color.hpPaper],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                .stroke(Color.hpLine.opacity(0.8), lineWidth: 1)
        }
    }
}

struct HPServiceSection<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var content: Content
    var footnote: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.hpGreen)
                    .frame(width: 24, height: 24)
                    .background(Color.hpGreenSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.hpInk)
                Spacer(minLength: 0)
            }
            .accessibilityAddTraits(.isHeader)

            content

            if let footnote {
                Text(footnote)
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                .stroke(Color.hpLine, lineWidth: 1)
        }
    }
}

struct HPServiceField<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content
    var hint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.hpMuted)
            content
                .font(.subheadline)
                .foregroundStyle(Color.hpInk)
                .frame(minHeight: 24)
            if let hint {
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(Color.hpSubtle)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct HPServiceMetaRow: View {
    let icon: String
    let text: String
    var tone: HPBadgeTone = .neutral

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(tone.foreground)
        }
        .font(.caption)
        .foregroundStyle(Color.hpMuted)
        .lineSpacing(2)
    }
}

struct HPServiceToolbarButtonStyle: ButtonStyle {
    var iconOnly = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.hpGreenDark)
            .frame(minWidth: 44, minHeight: 44)
            .padding(.horizontal, iconOnly ? 0 : 4)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

typealias HPServiceToolbarIconButtonStyle = HPServiceToolbarButtonStyle

struct HPServiceFilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 13)
                .frame(minHeight: 38)
                .background(isSelected ? Color.hpGreen : Color.hpPaper)
                .foregroundStyle(isSelected ? Color.white : Color.hpMuted)
                .clipShape(Capsule())
                .overlay {
                    Capsule().stroke(isSelected ? Color.clear : Color.hpLine, lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct HPServiceSummaryItem: Identifiable {
    let id: String
    let value: String
    let label: String
    let icon: String
    var tone: HPBadgeTone = .success
}

struct HPServiceSummaryStrip: View {
    let items: [HPServiceSummaryItem]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                VStack(spacing: 5) {
                    HStack(spacing: 5) {
                        Image(systemName: item.icon)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(item.tone.foreground)
                        Text(item.value)
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(Color.hpInk)
                    }
                    Text(item.label)
                        .font(.caption2)
                        .foregroundStyle(Color.hpMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
                if index < items.count - 1 {
                    Rectangle()
                        .fill(Color.hpLine)
                        .frame(width: 1, height: 30)
                }
            }
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 8)
        .hpCard(padding: 0)
    }
}

struct HPStatePanel: View {
    let title: String
    let message: String
    var icon: String = "wrench"
    var tone: HPBadgeTone = .neutral

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline)
                .frame(width: 36, height: 36)
                .background(tone.background)
                .foregroundStyle(tone.foreground)
                .clipShape(RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(message).font(.caption).foregroundStyle(Color.hpMuted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(15)
        .background(tone.background.opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
