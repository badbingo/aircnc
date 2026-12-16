import Foundation
import Combine

@MainActor
final class HouseholdServiceModel: ObservableObject {
    @Published private(set) var providers: [HouseholdServiceProvider] = []
    @Published private(set) var didLoad = false
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published private(set) var archivingProviderIDs: Set<String> = []
    @Published private(set) var deletingProviderIDs: Set<String> = []
    @Published var loadError: HouseholdServiceError?
    @Published var actionError: HouseholdServiceError?
    @Published var saveValidationError: HouseholdServiceValidationError?
    @Published var saveError: HouseholdServiceError?
    @Published private(set) var showArchived = false
    @Published private(set) var refreshWarning = false

    let propertyID: String
    /// nil means the whole property. A unit scope includes property-wide providers.
    let unitFilter: String?
    private let service: HouseholdServiceProviding
    private let tokenProvider: () async throws -> String
    private var loadGeneration = UUID()

    init(
        propertyID: String,
        unitFilter: String? = nil,
        service: HouseholdServiceProviding,
        tokenProvider: @escaping () async throws -> String
    ) {
        self.propertyID = propertyID
        self.unitFilter = unitFilter
        self.service = service
        self.tokenProvider = tokenProvider
    }

    var visibleProviders: [HouseholdServiceProvider] {
        providers.filter { provider in
            guard let unitFilter else { return true }
            return provider.unitId == nil || provider.unitId == unitFilter
        }
    }

    var activeProviders: [HouseholdServiceProvider] {
        visibleProviders.filter { !$0.isArchived }
    }

    var archivedProviders: [HouseholdServiceProvider] {
        visibleProviders.filter(\.isArchived)
    }

    func load() async {
        loadGeneration = UUID()
        let generation = loadGeneration
        isLoading = true
        loadError = nil
        actionError = nil
        defer { if generation == loadGeneration { isLoading = false } }
        do {
            let token = try await tokenProvider()
            let rows = try await service.loadProviders(
                propertyID: propertyID,
                includeArchived: true,
                accessToken: token
            )
            guard generation == loadGeneration else { return }
            guard rows.allSatisfy({ $0.propertyId.lowercased() == propertyID.lowercased() }) else {
                throw HouseholdServiceError.invalidResponse
            }
            providers = rows.sorted { lhs, rhs in
                if lhs.isArchived != rhs.isArchived { return !lhs.isArchived }
                return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            }
            didLoad = true
            refreshWarning = false
        } catch {
            guard generation == loadGeneration else { return }
            loadError = HouseholdServiceError(error)
        }
    }

    func setShowArchived(_ value: Bool) {
        showArchived = value
    }

    /// The write and subsequent read are separate outcomes. A successful POST or
    /// PATCH must never be reported as a failed save merely because refresh failed.
    func save(
        _ draft: HouseholdServiceDraft,
        editing: HouseholdServiceProvider?
    ) async -> Bool {
        guard !isSaving else { return false }
        saveValidationError = nil
        saveError = nil
        do {
            _ = try draft.validated()
        } catch let error as HouseholdServiceValidationError {
            saveValidationError = error
            return false
        } catch {
            saveValidationError = .invalidUnitScope
            return false
        }

        isSaving = true
        defer { isSaving = false }
        do {
            let token = try await tokenProvider()
            let saved: HouseholdServiceProvider
            if let editing {
                saved = try await service.updateProvider(
                    id: editing.id,
                    propertyID: propertyID,
                    draft: draft,
                    accessToken: token
                )
            } else {
                saved = try await service.createProvider(
                    propertyID: propertyID,
                    draft: draft,
                    accessToken: token
                )
            }
            guard saved.propertyId.lowercased() == propertyID.lowercased() else {
                throw HouseholdServiceError.invalidResponse
            }
            invalidateInFlightLoads()
            upsert(saved)
            didLoad = true
            refreshWarning = false
            NotificationCenter.default.post(name: .propertyServiceDataDidChange, object: nil)
            await refreshAfterSuccessfulWrite()
            return true
        } catch {
            if let validation = error as? HouseholdServiceValidationError {
                saveValidationError = validation
            } else {
                saveError = HouseholdServiceError(error)
            }
            return false
        }
    }

    func isArchiving(_ provider: HouseholdServiceProvider) -> Bool {
        archivingProviderIDs.contains(provider.id)
    }

    func isDeleting(_ provider: HouseholdServiceProvider) -> Bool {
        deletingProviderIDs.contains(provider.id)
    }

    func setArchived(_ provider: HouseholdServiceProvider, archived: Bool) async {
        guard !archivingProviderIDs.contains(provider.id),
              !deletingProviderIDs.contains(provider.id) else { return }
        archivingProviderIDs.insert(provider.id)
        actionError = nil
        defer { archivingProviderIDs.remove(provider.id) }
        do {
            let token = try await tokenProvider()
            let updated = try await service.setProviderArchived(
                id: provider.id,
                propertyID: propertyID,
                archived: archived,
                accessToken: token
            )
            invalidateInFlightLoads()
            upsert(updated)
            actionError = nil
            NotificationCenter.default.post(name: .propertyServiceDataDidChange, object: nil)
        } catch {
            actionError = HouseholdServiceError(error)
        }
    }

    @discardableResult
    func delete(_ provider: HouseholdServiceProvider) async -> Bool {
        guard !deletingProviderIDs.contains(provider.id),
              !archivingProviderIDs.contains(provider.id) else { return false }
        deletingProviderIDs.insert(provider.id)
        actionError = nil
        defer { deletingProviderIDs.remove(provider.id) }
        do {
            let token = try await tokenProvider()
            try await service.deleteProvider(
                id: provider.id,
                propertyID: propertyID,
                accessToken: token
            )
            invalidateInFlightLoads()
            providers.removeAll { $0.id == provider.id }
            actionError = nil
            NotificationCenter.default.post(name: .propertyServiceDataDidChange, object: nil)
            return true
        } catch {
            actionError = HouseholdServiceError(error)
            return false
        }
    }

    func dismissMessages() {
        loadError = nil
        actionError = nil
        refreshWarning = false
    }

    private func upsert(_ provider: HouseholdServiceProvider) {
        if let index = providers.firstIndex(where: { $0.id == provider.id }) {
            providers[index] = provider
        } else {
            providers.append(provider)
        }
        providers.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    private func invalidateInFlightLoads() {
        loadGeneration = UUID()
        isLoading = false
    }

    private func refreshAfterSuccessfulWrite() async {
        let generation = loadGeneration
        isLoading = false
        defer { if generation == loadGeneration { isLoading = false } }
        do {
            let token = try await tokenProvider()
            let rows = try await service.loadProviders(
                propertyID: propertyID,
                includeArchived: true,
                accessToken: token
            )
            guard generation == loadGeneration else { return }
            guard rows.allSatisfy({ $0.propertyId.lowercased() == propertyID.lowercased() }) else {
                throw HouseholdServiceError.invalidResponse
            }
            providers = rows
            didLoad = true
            refreshWarning = false
        } catch {
            guard generation == loadGeneration else { return }
            // Keep the returned record visible. The editor still closes and the
            // user can explicitly retry loading without repeating the write.
            refreshWarning = true
            loadError = nil
        }
    }
}
