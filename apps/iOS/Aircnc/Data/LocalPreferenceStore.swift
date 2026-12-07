import Foundation

struct LocalPreferenceStore {
    static let languageKey = "aircnc.language"

    let userDefaults: UserDefaults

    func storedLanguage() -> String? {
        userDefaults.string(forKey: Self.languageKey)
    }

    func saveLanguage(_ language: AppLanguage) {
        userDefaults.set(language.rawValue, forKey: Self.languageKey)
    }
}
