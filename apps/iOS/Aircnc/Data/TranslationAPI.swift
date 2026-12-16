import Foundation

private struct TranslationRequestPayload: Encodable {
    let kind: TranslationKind
    let resourceID: String
    let targetLanguage: TranslationTarget
    let field: TranslationField

    enum CodingKeys: String, CodingKey {
        case kind
        case resourceID = "resource_id"
        case targetLanguage = "target_language"
        case field
    }
}

private struct TranslationResponsePayload: Decodable {
    let translatedText: String?
    let targetLanguage: TranslationTarget?
    let cached: Bool?

    enum CodingKeys: String, CodingKey {
        case translatedText = "translated_text"
        case targetLanguage = "target_language"
        case cached
    }
}

extension SupabaseAPIClient: TranslationDataServicing {
    func translate(
        kind: TranslationKind,
        resourceID: String,
        field: TranslationField,
        target: TranslationTarget,
        accessToken: String
    ) async throws -> String {
        guard Self.isSafeIdentifier(resourceID),
              field == (kind == .maintenanceRequest ? .description : .body) else {
            throw TranslationServiceError.invalidResponse
        }

        let data: Data
        do {
            data = try await send(
                path: "functions/v1/translate-text",
                method: "POST",
                body: TranslationRequestPayload(
                    kind: kind,
                    resourceID: resourceID,
                    targetLanguage: target,
                    field: field
                ),
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
        } catch let error as AircncError {
            if error.kind == .cancelled { throw CancellationError() }
            if error.kind == .rateLimited { throw TranslationServiceError.rateLimited }
            throw TranslationServiceError.unavailable
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TranslationServiceError.unavailable
        }

        let decoder = JSONDecoder()
        guard let response = try? decoder.decode(TranslationResponsePayload.self, from: data),
              let text = response.translatedText,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              response.targetLanguage == target else {
            throw TranslationServiceError.invalidResponse
        }
        return text
    }
}
