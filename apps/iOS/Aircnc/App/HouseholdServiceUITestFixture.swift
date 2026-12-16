#if DEBUG
import Foundation

/// Deterministic, fictional roster for UI tests. No real contact details.
@MainActor
final class MockHouseholdService: HouseholdServiceProviding {
    private let launchArguments: [String]
    private var records: [HouseholdServiceProvider]
    private(set) var createCalls = 0
    private(set) var updateCalls = 0
    private(set) var deleteCalls = 0

    init(launchArguments: [String]) {
        self.launchArguments = launchArguments
        let fixturePropertyID = "property-owner"
        records = [
            HouseholdServiceProvider(
                id: "household-gardener",
                propertyId: fixturePropertyID,
                unitId: nil,
                displayName: "Example Gardening Co.",
                category: HouseholdServiceCategory.landscaping.rawValue,
                contactName: "Sample Gardener",
                contactPhone: "+1 555 010 2001",
                contactEmail: "gardener@example.com",
                weekdays: [3],
                serviceDetails: "Weeding, tree trimming and leaf removal",
                notes: "Use the side gate.",
                createdAt: nil,
                updatedAt: nil
            ),
            HouseholdServiceProvider(
                id: "household-pool",
                propertyId: fixturePropertyID,
                unitId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
                displayName: "Sample Pool Care",
                category: HouseholdServiceCategory.pool.rawValue,
                contactPhone: "+1 555 010 2002",
                weekdays: [],
                monthlyCount: 2,
                serviceDetails: "Pool cleaning and water check"
            ),
            HouseholdServiceProvider(
                id: "household-archived",
                propertyId: fixturePropertyID,
                displayName: "Archived Sample Cleaner",
                category: HouseholdServiceCategory.cleaning.rawValue,
                monthlyCount: 1,
                archivedAt: "2026-01-01T00:00:00Z"
            )
        ]
        if launchArguments.contains("-uiHouseholdEmptyRoster") {
            records = []
        }
        if launchArguments.contains("-uiHouseholdLongText") {
            records[0].displayName = "Alexander Maximilian Jonathan Rodriguez-Georgopoulos"
            records[0].unitId = "unit-landlord-a"
            records[0].serviceDetails = "Weekly garden maintenance including hedge trimming, irrigation inspection, seasonal planting and cleanup after storms"
            records[0].notes = "Please use the side gate beside the garage and avoid the newly planted beds near the pool. Call before arriving if the large truck cannot fit in the driveway."
        }
    }

    func loadProviders(propertyID: String, includeArchived: Bool, accessToken: String) async throws -> [HouseholdServiceProvider] {
        if launchArguments.contains("-uiHouseholdLoadFailure") { throw AircncError(.network) }
        if launchArguments.contains("-uiHouseholdRefreshFailureAfterWrite"), createCalls + updateCalls > 0 {
            throw AircncError(.network)
        }
        return records
            .filter { $0.propertyId == propertyID }
            .filter { includeArchived || !$0.isArchived }
    }

    func createProvider(propertyID: String, draft: HouseholdServiceDraft, accessToken: String) async throws -> HouseholdServiceProvider {
        if launchArguments.contains("-uiHouseholdCreateFailure") { throw AircncError(.network) }
        createCalls += 1
        let record = HouseholdServiceProvider(
            id: "household-created-\(createCalls)",
            propertyId: propertyID,
            unitId: draft.unitID,
            displayName: draft.displayName,
            category: draft.category,
            contactName: draft.contactName,
            contactPhone: draft.contactPhone,
            contactEmail: draft.contactEmail,
            weekdays: draft.weekdays,
            monthlyCount: draft.monthlyCount,
            serviceDetails: draft.serviceDetails,
            notes: draft.notes
        )
        records.append(record)
        return record
    }

    func updateProvider(id: String, propertyID: String, draft: HouseholdServiceDraft, accessToken: String) async throws -> HouseholdServiceProvider {
        if launchArguments.contains("-uiHouseholdUpdateFailure") { throw AircncError(.network) }
        updateCalls += 1
        guard let index = records.firstIndex(where: { $0.id == id && $0.propertyId == propertyID }) else {
            throw AircncError(.server)
        }
        records[index].unitId = draft.unitID
        records[index].displayName = draft.displayName
        records[index].category = draft.category
        records[index].contactName = draft.contactName
        records[index].contactPhone = draft.contactPhone
        records[index].contactEmail = draft.contactEmail
        records[index].weekdays = draft.weekdays
        records[index].monthlyCount = draft.monthlyCount
        records[index].serviceDetails = draft.serviceDetails
        records[index].notes = draft.notes
        return records[index]
    }

    func setProviderArchived(id: String, propertyID: String, archived: Bool, accessToken: String) async throws -> HouseholdServiceProvider {
        guard let index = records.firstIndex(where: { $0.id == id && $0.propertyId == propertyID }) else {
            throw AircncError(.server)
        }
        records[index].archivedAt = archived ? "2026-12-10T00:00:00Z" : nil
        return records[index]
    }

    func deleteProvider(id: String, propertyID: String, accessToken: String) async throws {
        if launchArguments.contains("-uiHouseholdDeleteFailureOnce"), deleteCalls == 0 {
            deleteCalls += 1
            throw AircncError(.forbidden)
        }
        guard let index = records.firstIndex(where: { $0.id == id && $0.propertyId == propertyID }) else {
            throw AircncError(.server)
        }
        deleteCalls += 1
        records.remove(at: index)
    }
}
#endif
