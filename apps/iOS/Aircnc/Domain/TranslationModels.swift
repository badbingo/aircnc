import Foundation

enum TranslationKind: String, Codable {
    case message
    case maintenanceEvent = "maintenance_event"
    case maintenanceRequest = "maintenance_request"
}

enum TranslationField: String, Codable {
    case body
    case description
}

enum TranslationTarget: String, Codable {
    case en
    case zhHans = "zh-Hans"

    var actionCopyKey: CopyKey {
        self == .zhHans ? .translationActionZhHans : .translationActionEn
    }
}

extension AppLanguage {
    var translationTarget: TranslationTarget {
        self == .zhHans ? .zhHans : .en
    }
}

/// Identity of one resource translation. `scopeID` isolates otherwise equal
/// fixture/local IDs across tenancies and maintenance requests; only
/// `resourceID` is sent to the server.
struct TranslationResource: Hashable {
    let scopeID: String
    let kind: TranslationKind
    let resourceID: String
    let field: TranslationField
    let target: TranslationTarget

    init(
        scopeID: String,
        kind: TranslationKind,
        resourceID: String,
        target: TranslationTarget
    ) {
        self.scopeID = scopeID
        self.kind = kind
        self.resourceID = resourceID
        self.target = target
        self.field = kind == .maintenanceRequest ? .description : .body
    }
}

enum TranslationFailure: Equatable {
    case unavailable
    case rateLimited
}

struct TranslationState: Equatable {
    enum Phase: Equatable {
        case idle
        case loading
        case translated
        case error
    }

    private(set) var phase: Phase = .idle
    private(set) var translatedText: String?
    private(set) var failure: TranslationFailure?
    var isShowingTranslation = true

    static func loading() -> Self {
        Self(phase: .loading, translatedText: nil, failure: nil, isShowingTranslation: true)
    }

    static func translated(_ text: String) -> Self {
        Self(phase: .translated, translatedText: text, failure: nil, isShowingTranslation: true)
    }

    static func failed(_ failure: TranslationFailure) -> Self {
        Self(phase: .error, translatedText: nil, failure: failure, isShowingTranslation: true)
    }

    var languageLabelKey: CopyKey? {
        guard phase == .translated else { return nil }
        return isShowingTranslation ? .translationTranslatedLabel : .translationOriginalLabel
    }

    func displayedText(original: String) -> String {
        guard phase == .translated,
              isShowingTranslation,
              let translatedText else { return original }
        return translatedText
    }
}

enum TranslationServiceError: Error, Equatable {
    case unavailable
    case rateLimited
    case invalidResponse
}

protocol TranslationDataServicing {
    func translate(
        kind: TranslationKind,
        resourceID: String,
        field: TranslationField,
        target: TranslationTarget,
        accessToken: String
    ) async throws -> String
}

enum TranslationEligibility {
    static func hasSourceText(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func canTranslate(message: ChatMessage) -> Bool {
        !message.isSystem && hasSourceText(message.body)
    }

    static func canTranslate(event: MaintenanceEvent, requestDescription: String) -> Bool {
        guard hasSourceText(event.body) else { return false }
        // Submitted-event text is the report description, which has its own
        // control at the top. If that top-level text is unexpectedly absent,
        // retain access through the event instead of hiding the only control.
        if event.type == .submitted { return !hasSourceText(requestDescription) }
        return true
    }
}
