import Foundation
import Combine

struct PropertyServiceCounts: Equatable {
    var assets: Int?
    var plans: Int?
    var providers: Int?
    var requests: Int?

    static let unavailable = PropertyServiceCounts()
}

struct PropertyServiceSummaryItem: Equatable {
    let id: String
    let propertyID: String
    var unitID: String?
    var isArchived: Bool = false
    var planIsActive: Bool?
}

extension PropertyServiceSummaryItem {
    init(plan: MaintenancePlan) {
        self.init(
            id: plan.id,
            propertyID: plan.propertyId,
            unitID: plan.unitId,
            planIsActive: plan.isActive
        )
    }
}

struct PropertyServiceSummaryLoaders {
    var assets: ((_ propertyID: String, _ token: String) async throws -> [PropertyServiceSummaryItem])?
    var plans: ((_ propertyID: String, _ token: String) async throws -> [PropertyServiceSummaryItem])?
    var providers: ((_ propertyID: String, _ token: String) async throws -> [PropertyServiceSummaryItem])?
    var requests: ((_ token: String) async throws -> [PropertyServiceSummaryItem])?
}

@MainActor
final class PropertyServiceSummaryModel: ObservableObject {
    @Published private(set) var counts = PropertyServiceCounts()
    @Published private(set) var isLoading = false

    private var propertyID = ""
    private var units: [UnitRecord] = []
    private var loaders = PropertyServiceSummaryLoaders()
    private var tokenProvider: (() async throws -> String)?
    private var generation = UUID()

    func refresh(
        propertyID: String,
        units: [UnitRecord],
        loaders: PropertyServiceSummaryLoaders,
        tokenProvider: @escaping () async throws -> String
    ) async {
        generation = UUID()
        guard !propertyID.isEmpty else {
            self.propertyID = ""
            self.loaders = .init()
            counts = .unavailable
            isLoading = false
            return
        }
        self.propertyID = propertyID
        self.units = units
        self.loaders = loaders
        self.tokenProvider = tokenProvider
        counts = .unavailable
        await load()
    }

    func load() async {
        guard !propertyID.isEmpty, tokenProvider != nil else { return }
        let current = UUID()
        generation = current
        isLoading = true
        defer { if generation == current { isLoading = false } }

        let scopedUnitIDs = Set(units.filter { $0.propertyId == propertyID }.map(\.id))
        async let assets: Int? = countAssets()
        async let plans: Int? = countPlans()
        async let providers: Int? = countProviders()
        async let requests: Int? = countRequests(unitIDs: scopedUnitIDs)

        let result = PropertyServiceCounts(
            assets: await assets,
            plans: await plans,
            providers: await providers,
            requests: await requests
        )
        guard generation == current else { return }
        counts = result
    }

    private func token() async throws -> String {
        guard let tokenProvider else { throw CancellationError() }
        return try await tokenProvider()
    }

    private func countAssets() async -> Int? {
        await count(loader: loaders.assets, excludingArchived: true)
    }

    private func countPlans() async -> Int? {
        await count(loader: loaders.plans, excludingArchived: false)
    }

    private func countProviders() async -> Int? {
        await count(loader: loaders.providers, excludingArchived: true)
    }

    private func count(
        loader: ((String, String) async throws -> [PropertyServiceSummaryItem])?,
        excludingArchived: Bool
    ) async -> Int? {
        guard let loader else { return nil }
        do {
            let token = try await token()
            let rows = try await loader(propertyID, token)
            let matching = rows.filter {
                $0.propertyID == propertyID && (!excludingArchived || !$0.isArchived)
            }
            return Set(matching.map(\.id)).count
        } catch {
            return nil
        }
    }

    private func countRequests(unitIDs: Set<String>) async -> Int? {
        guard let loader = loaders.requests else { return nil }
        do {
            let token = try await token()
            let rows = try await loader(token)
            let matching = rows.filter {
                $0.propertyID == propertyID
                    && ($0.unitID == nil || $0.unitID.map { unitIDs.contains($0) } == true)
            }
            return Set(matching.map(\.id)).count
        } catch {
            return nil
        }
    }
}
