import SwiftUI
import Combine

@MainActor
final class AppModel: ObservableObject {
    @Published var language: AppLanguage {
        didSet { preferences.saveLanguage(language) }
    }
    @Published var screen: AppScreen = .welcome
    @Published var selectedRole: UserRole = .landlord

    private let preferences: LocalPreferenceStore

    init(
        userDefaults: UserDefaults = .standard,
        preferredLanguages: [String] = Locale.preferredLanguages,
        launchArguments: [String] = ProcessInfo.processInfo.arguments
    ) {
        preferences = LocalPreferenceStore(userDefaults: userDefaults)
        let stored = preferences.storedLanguage()
        let launchLanguage = Self.value(for: "-uiLanguage", in: launchArguments)
        language = Self.resolveLanguage(stored: launchLanguage ?? stored, preferredLanguages: preferredLanguages)

        let role = UserRole(rawValue: Self.value(for: "-uiRole", in: launchArguments) ?? "") ?? .landlord
        selectedRole = role
        switch Self.value(for: "-uiScreen", in: launchArguments) {
        case "gallery": screen = .gallery
        case "preview": screen = .preview
        default: screen = .welcome
        }
    }

    static func resolveLanguage(stored: String?, preferredLanguages: [String]) -> AppLanguage {
        if let stored, let language = AppLanguage(rawValue: stored) { return language }
        return preferredLanguages.first?.lowercased().hasPrefix("zh") == true ? .zhHans : .en
    }

    private static func value(for option: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: option), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    func text(_ key: CopyKey) -> String {
        CopyTable.text(key, language: language)
    }

    func toggleLanguage() {
        language = language == .en ? .zhHans : .en
    }

    func openPreview(role: UserRole) {
        selectedRole = role
        screen = .preview
    }

    func returnToWelcome() {
        screen = .welcome
    }
}
