import Foundation

protocol SelectedContextStoring {
    func load(userId: String) -> MembershipContextKey?
    func save(_ key: MembershipContextKey?, userId: String)
}

struct LocalPreferenceStore {
    static let languageKey = "aircnc.language"
    static let contextKeyPrefix = "aircnc.selectedContext."

    let userDefaults: UserDefaults

    func storedLanguage() -> String? {
        userDefaults.string(forKey: Self.languageKey)
    }

    func saveLanguage(_ language: AppLanguage) {
        userDefaults.set(language.rawValue, forKey: Self.languageKey)
    }
}

extension LocalPreferenceStore: SelectedContextStoring {
    func load(userId: String) -> MembershipContextKey? {
        guard let data = userDefaults.data(forKey: Self.contextKeyPrefix + userId) else { return nil }
        return try? JSONDecoder().decode(MembershipContextKey.self, from: data)
    }

    func save(_ key: MembershipContextKey?, userId: String) {
        let defaults = userDefaults
        let defaultKey = Self.contextKeyPrefix + userId
        guard let key, let data = try? JSONEncoder().encode(key) else {
            defaults.removeObject(forKey: defaultKey)
            return
        }
        defaults.set(data, forKey: defaultKey)
    }
}
