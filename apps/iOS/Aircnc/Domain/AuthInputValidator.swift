import Foundation

enum AuthInputValidator {
    static func normalizedEmail(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func isValidEmail(_ value: String) -> Bool {
        let email = normalizedEmail(value)
        guard email.count <= 254,
              !email.contains(" "),
              !email.contains(".."),
              let at = email.firstIndex(of: "@"),
              at != email.startIndex,
              at != email.index(before: email.endIndex) else { return false }

        let local = email[email.startIndex..<at]
        let domain = email[email.index(after: at)...]
        guard !local.isEmpty, domain.contains("."),
              domain.first != ".", domain.last != ".",
              !domain.contains("..") else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._%+-"))
        return local.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    static func normalizedCode(_ value: String) -> String {
        String(value.filter(\.isNumber).prefix(6))
    }

    static func isValidCode(_ value: String) -> Bool {
        let code = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return code.count == 6 && code.allSatisfy(\.isNumber)
    }
}
