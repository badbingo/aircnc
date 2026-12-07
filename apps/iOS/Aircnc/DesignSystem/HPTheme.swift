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
                .fixedSize(horizontal: true, vertical: false)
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
