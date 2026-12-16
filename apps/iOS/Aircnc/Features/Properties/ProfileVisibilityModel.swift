import Foundation
import Combine

@MainActor
final class ProfileVisibilityModel: ObservableObject {
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingAudience = false
    @Published private(set) var isWorking = false
    @Published private(set) var error: RentalServiceError?
    @Published private(set) var notice: CopyKey?
    @Published private(set) var tenancies: [VisibilityTenancy] = []
    @Published private(set) var members: [VisibilityMember] = []
    @Published private(set) var items: [VisibilityItem] = []
    @Published private(set) var grants: [ProfileItemGrant] = []
    @Published var selectedTenancyId: String
    @Published var selectedMemberId = ""

    let propertyId: String
    let unitId: String?
    private let service: ProfileVisibilityDataServicing
    private let tokenProvider: () async throws -> String
    private var loadGeneration = UUID()
    private var audienceGeneration = UUID()

    init(
        propertyId: String,
        unitId: String? = nil,
        initialTenancyId: String? = nil,
        service: ProfileVisibilityDataServicing,
        tokenProvider: @escaping () async throws -> String
    ) {
        self.propertyId = propertyId
        self.unitId = unitId?.nilIfEmpty
        self.selectedTenancyId = initialTenancyId ?? ""
        self.service = service
        self.tokenProvider = tokenProvider
    }

    var activeTenancies: [VisibilityTenancy] { tenancies.filter(\.isActive) }
    var hasActiveTenancy: Bool { activeTenancies.contains { $0.id == selectedTenancyId } }
    var scopedMemberId: String? { selectedMemberId.nilIfEmpty }
    var isTenancyWide: Bool { scopedMemberId == nil }

    func load() async {
        guard (try? InvitationQueryScope(propertyId: propertyId, unitId: unitId)) != nil else {
            error = .scope
            return
        }
        let generation = UUID()
        loadGeneration = generation
        isLoading = true
        error = nil
        defer { if generation == loadGeneration { isLoading = false } }
        do {
            let token = try await tokenProvider()
            async let tenancyRows = service.loadVisibilityTenancies(
                propertyId: propertyId, unitId: unitId, accessToken: token
            )
            async let itemRows = service.loadVisibilityItems(
                propertyId: propertyId, unitId: unitId, accessToken: token
            )
            let (loadedTenancies, loadedItems) = try await (tenancyRows, itemRows)
            guard generation == loadGeneration else { return }
            guard loadedTenancies.allSatisfy({
                $0.propertyId == propertyId && $0.unitId == unitId && $0.isActive
            }) else { throw RentalServiceError.scope }
            tenancies = loadedTenancies
            items = loadedItems
            if !selectedTenancyId.isEmpty, !loadedTenancies.contains(where: { $0.id == selectedTenancyId }) {
                selectedTenancyId = ""
            }
            if selectedTenancyId.isEmpty {
                selectedTenancyId = loadedTenancies.first?.id ?? ""
            }
            await loadAudience(token: token)
        } catch {
            guard generation == loadGeneration else { return }
            self.error = RentalServiceError(error)
        }
    }

    /// Foreground synchronization refreshes leases, items and grants without
    /// clearing the selected audience. In-flight writes are never overlapped.
    func refreshWhenActive() async {
        guard !isWorking else { return }
        await load()
    }

    func tenancyChanged() async {
        selectedMemberId = ""
        members = []
        grants = []
        notice = nil
        error = nil
        guard !selectedTenancyId.isEmpty else { return }
        let token: String
        do { token = try await tokenProvider() } catch {
            self.error = RentalServiceError(error)
            return
        }
        await loadAudience(token: token)
    }

    func memberChanged() {
        notice = nil
        error = nil
    }

    func isVisible(_ item: VisibilityItem) -> Bool {
        activeGrants(for: item).contains { grant in
            if let memberId = scopedMemberId {
                return grant.memberId == nil || grant.memberId == memberId
            }
            return grant.memberId == nil
        }
    }

    func hasInheritedTenancyGrant(_ item: VisibilityItem) -> Bool {
        guard scopedMemberId != nil else { return false }
        return grants.contains {
            $0.profileItemId == item.id && $0.tenancyId == selectedTenancyId &&
            $0.memberId == nil && $0.isActive
        }
    }

    func setGrant(_ item: VisibilityItem, enabled: Bool) async {
        guard item.isShareable, let tenancyId = selectedTenancyId.nilIfEmpty else {
            error = .scope
            return
        }
        if enabled == false, hasInheritedTenancyGrant(item) {
            // A member-specific revocation cannot override an active
            // tenancy-wide grant. Direct the landlord to the inherited scope.
            notice = .visibilityInheritedGrant
            return
        }
        guard !isWorking else { return }
        isWorking = true
        error = nil
        notice = nil
        defer { isWorking = false }
        do {
            let token = try await tokenProvider()
            let saved = try await service.setItemGrant(
                item: item,
                tenancyId: tenancyId,
                enabled: enabled,
                memberId: scopedMemberId,
                accessToken: token
            )
            upsert(saved)
            if enabled == false, scopedMemberId == nil {
                // The server revokes every member-specific grant in this
                // tenancy when the inherited switch is turned off.
                for index in grants.indices
                where grants[index].profileItemId == item.id && grants[index].memberId != nil {
                    let old = grants[index]
                    grants[index] = ProfileItemGrant(
                        id: old.id,
                        profileItemId: old.profileItemId,
                        tenancyId: old.tenancyId,
                        memberId: old.memberId,
                        revokedAt: old.revokedAt ?? ISO8601DateFormatter.string(from: Date(), timeZone: .gmt, formatOptions: [.withInternetDateTime])
                    )
                }
            }
            notice = .visibilitySaved
        } catch {
            self.error = RentalServiceError(error)
        }
    }

    func bulkSet(_ mode: ProfileGrantMode) async {
        guard isTenancyWide, let tenancyId = selectedTenancyId.nilIfEmpty, !isWorking else { return }
        isWorking = true
        error = nil
        notice = nil
        defer { isWorking = false }
        do {
            let token = try await tokenProvider()
            _ = try await service.setUnitGrants(
                propertyId: propertyId,
                unitId: unitId,
                tenancyId: tenancyId,
                mode: mode,
                accessToken: token
            )
            let refreshed = try await service.loadGrants(
                propertyId: propertyId, unitId: unitId, tenancyId: tenancyId, accessToken: token
            )
            guard refreshed.allSatisfy({ $0.tenancyId == tenancyId }) else { throw RentalServiceError.scope }
            grants = refreshed
            notice = .visibilityBulkSaved
        } catch {
            self.error = RentalServiceError(error)
        }
    }

    func clearNotice() { notice = nil }
    func clearError() { error = nil }

    private func activeGrants(for item: VisibilityItem) -> [ProfileItemGrant] {
        grants.filter {
            $0.profileItemId == item.id && $0.tenancyId == selectedTenancyId && $0.isActive
        }
    }

    private func loadAudience(token: String) async {
        guard let tenancyId = selectedTenancyId.nilIfEmpty else {
            members = []
            grants = []
            return
        }
        let generation = UUID()
        audienceGeneration = generation
        isLoadingAudience = true
        defer { if generation == audienceGeneration { isLoadingAudience = false } }
        do {
            async let memberRows = service.loadActiveMembers(tenancyId: tenancyId, accessToken: token)
            async let grantRows = service.loadGrants(
                propertyId: propertyId, unitId: unitId, tenancyId: tenancyId, accessToken: token
            )
            let (loadedMembers, loadedGrants) = try await (memberRows, grantRows)
            guard generation == audienceGeneration, tenancyId == selectedTenancyId else { return }
            guard let selectedTenancy = tenancies.first(where: { $0.id == tenancyId }),
                  selectedTenancy.propertyId == propertyId,
                  selectedTenancy.unitId == unitId else { throw RentalServiceError.scope }
            members = loadedMembers
            grants = loadedGrants
            if !selectedMemberId.isEmpty, !loadedMembers.contains(where: { $0.id == selectedMemberId }) {
                selectedMemberId = ""
            }
        } catch {
            guard generation == audienceGeneration else { return }
            self.error = RentalServiceError(error)
        }
    }

    private func upsert(_ grant: ProfileItemGrant) {
        if let index = grants.firstIndex(where: {
            $0.profileItemId == grant.profileItemId &&
            $0.tenancyId == grant.tenancyId &&
            $0.memberId == grant.memberId
        }) {
            grants[index] = grant
        } else {
            grants.append(grant)
        }
    }
}
