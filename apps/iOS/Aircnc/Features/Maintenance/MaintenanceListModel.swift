import Foundation
import Combine

@MainActor
final class MaintenanceListModel: ObservableObject {
    @Published private(set) var requests: [MaintenanceRequest] = []
    @Published private(set) var isLoading = false
    @Published private(set) var hasLoadedOnce = false
    @Published private(set) var error: MaintenanceServiceError?

    private let service: MaintenanceDataServicing
    private let tokenProvider: () async throws -> String
    private(set) var scope: MaintenanceScope?
    private var generation = UUID()

    init(
        context: MaintenanceContext?,
        service: MaintenanceDataServicing,
        tokenProvider: @escaping () async throws -> String
    ) {
        scope = context.map { .unit($0) }
        self.service = service
        self.tokenProvider = tokenProvider
    }

    init(
        scope: MaintenanceScope?,
        service: MaintenanceDataServicing,
        tokenProvider: @escaping () async throws -> String
    ) {
        self.scope = scope?.normalized
        self.service = service
        self.tokenProvider = tokenProvider
    }

    var context: MaintenanceContext? { scope?.unitContext }
    var canSubmit: Bool { scope?.canSubmitRequest == true }

    func replaceContext(_ next: MaintenanceContext?) {
        replaceScope(next.map { .unit($0) })
    }

    func replaceScope(_ next: MaintenanceScope?) {
        let normalized = next?.normalized
        guard normalized != scope else { return }
        generation = UUID()
        scope = normalized
        requests = []
        hasLoadedOnce = false
        error = nil
        isLoading = false
    }

    func load() async {
        let currentGeneration = UUID()
        let requestScope = scope
        generation = currentGeneration
        if requests.isEmpty { isLoading = true }
        error = nil
        defer {
            if generation == currentGeneration { isLoading = false }
        }
        guard let requestScope else {
            hasLoadedOnce = true
            return
        }
        if let propertyID = requestScope.propertyId, propertyID.nilIfEmpty == nil {
            error = .invalidInput
            hasLoadedOnce = true
            return
        }

        func isCurrent() -> Bool {
            generation == currentGeneration && scope == requestScope
        }

        do {
            let token = try await tokenProvider()
            guard isCurrent() else { return }
            let rows: [MaintenanceRequest]
            switch requestScope {
            case .allProperties:
                rows = try await service.listRequests(
                    propertyId: nil, scope: .accessible, unitId: nil, accessToken: token
                )
            case let .property(propertyId):
                rows = try await service.listRequests(
                    propertyId: propertyId, scope: .propertyAll, unitId: nil, accessToken: token
                )
            case let .publicArea(propertyId):
                rows = try await service.listRequests(
                    propertyId: propertyId, scope: .publicArea, unitId: nil, accessToken: token
                )
            case let .unit(requestContext):
                rows = try await service.listRequests(
                    propertyId: requestContext.propertyId,
                    scope: .unit,
                    unitId: requestContext.unitId,
                    accessToken: token
                )
            }
            guard isCurrent() else { return }
            // Validate the complete response before publishing any row. In
            // particular, NULL never acts as a wildcard for a unit context.
            if rows.contains(where: { !$0.belongs(toListScope: requestScope) }) {
                throw MaintenanceServiceError.invalidResponse
            }
            guard isCurrent() else { return }

            let scoped: [MaintenanceRequest]
            switch requestScope {
            case .allProperties:
                scoped = rows
            case .property, .publicArea:
                var seen = Set<String>()
                scoped = rows.filter { seen.insert($0.id).inserted }
            case let .unit(requestContext):
                scoped = rows.filter { row in
                    if requestContext.isLandlord { return true }
                    // The RPC may return NULL-tenancy property rows to members
                    // of the same Unit; those are public to that membership.
                    // Tenancy-bound history remains limited to the current
                    // active tenancy, while landlords retain earlier tenancies.
                    if row.tenancyId?.nilIfEmpty != nil {
                        return row.belongs(to: requestContext)
                    }
                    return true
                }
            }
            requests = scoped.sorted { lhs, rhs in
                let left = lhs.lastEventAt ?? lhs.createdAt
                let right = rhs.lastEventAt ?? rhs.createdAt
                if left != right { return left > right }
                return lhs.createdAt > rhs.createdAt
            }
            hasLoadedOnce = true
        } catch {
            guard isCurrent() else { return }
            self.error = MaintenanceServiceError(error)
        }
    }

    func refreshPreservingRows() async { await load() }
}
