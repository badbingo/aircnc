import Foundation
import Combine

/// Owns translation presentation state only. Source text is kept by the
/// original message/event models and is never sent to the translation API.
@MainActor
final class TranslationCoordinator: ObservableObject {
    @Published private(set) var states: [TranslationResource: TranslationState] = [:]

    private let service: TranslationDataServicing?
    private let tokenProvider: () async throws -> String
    private var generations: [TranslationResource: UUID] = [:]
    private var sourceTexts: [TranslationResource: String] = [:]
    private var tasks: [TranslationResource: Task<Void, Never>] = [:]

    init(
        service: TranslationDataServicing?,
        tokenProvider: @escaping () async throws -> String
    ) {
        self.service = service
        self.tokenProvider = tokenProvider
    }

    var isAvailable: Bool { service != nil }

    func state(for resource: TranslationResource) -> TranslationState {
        states[resource] ?? TranslationState()
    }

    /// A refresh may replace a row with the same ID. Reset only when its source
    /// actually changed; ordinary refreshes preserve a successful translation.
    func prepare(resource: TranslationResource, sourceText: String) {
        if let previous = sourceTexts[resource], previous != sourceText {
            reset(resource)
        }
        sourceTexts[resource] = sourceText
    }

    @discardableResult
    func translate(_ resource: TranslationResource) -> Task<Void, Never>? {
        guard service != nil else { return nil }
        if states[resource]?.phase == .loading { return tasks[resource] }

        let generation = UUID()
        generations[resource] = generation
        tasks[resource]?.cancel()
        states[resource] = .loading()

        let task = Task { [weak self] in
            guard let self else { return }
            await self.performTranslation(resource: resource, generation: generation)
        }
        tasks[resource] = task
        return task
    }

    func retry(_ resource: TranslationResource) -> Task<Void, Never>? {
        translate(resource)
    }

    func toggleOriginal(_ resource: TranslationResource) {
        guard var current = states[resource], current.phase == .translated else { return }
        current.isShowingTranslation.toggle()
        states[resource] = current
    }

    func reset(_ resource: TranslationResource) {
        generations[resource] = UUID()
        tasks[resource]?.cancel()
        tasks[resource] = nil
        states.removeValue(forKey: resource)
        sourceTexts.removeValue(forKey: resource)
    }

    /// Changing the UI language invalidates every in-flight target. Cached
    /// translations for the previous target are not reused.
    func resetAll() {
        let resources = Set(states.keys)
            .union(generations.keys)
            .union(tasks.keys)
            .union(sourceTexts.keys)
        for resource in resources { reset(resource) }
    }

    func resetScope(_ scopeID: String) {
        let resources = Set(states.keys)
            .union(generations.keys)
            .union(tasks.keys)
            .union(sourceTexts.keys)
        for resource in resources where resource.scopeID == scopeID {
            reset(resource)
        }
    }

    private func performTranslation(resource: TranslationResource, generation: UUID) async {
        guard let service else { return }
        do {
            let token = try await tokenProvider()
            try Task.checkCancellation()
            guard isCurrent(resource: resource, generation: generation) else { return }
            let text = try await service.translate(
                kind: resource.kind,
                resourceID: resource.resourceID,
                field: resource.field,
                target: resource.target,
                accessToken: token
            )
            try Task.checkCancellation()
            guard isCurrent(resource: resource, generation: generation) else { return }
            states[resource] = .translated(text)
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent(resource: resource, generation: generation),
                  !Task.isCancelled else { return }
            let failure: TranslationFailure = (error as? TranslationServiceError) == .rateLimited
                ? .rateLimited
                : .unavailable
            states[resource] = .failed(failure)
        }
    }

    private func isCurrent(resource: TranslationResource, generation: UUID) -> Bool {
        generations[resource] == generation && !Task.isCancelled
    }
}
