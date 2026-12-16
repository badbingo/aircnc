import Foundation

enum UnitUsageState: String, Equatable, CaseIterable, Identifiable {
    case rented
    case rentalReady = "rental_ready"
    case ownerOccupied = "owner_occupied"
    case unavailable
    case unknown

    var id: String { rawValue }

    static func resolve(activeTenancyId: String?, usageMode: String?) -> UnitUsageState {
        if let activeTenancyId, !activeTenancyId.isEmpty { return .rented }
        guard let usageMode else { return .unknown }
        switch usageMode {
        case "rental_ready": return .rentalReady
        case "rented": return .rented
        case "owner_occupied": return .ownerOccupied
        case "unavailable": return .unavailable
        default: return .unknown
        }
    }

    var filterKey: String { rawValue }
}

struct PropertyPortfolioGroup: Identifiable, Equatable {
    let propertyId: String
    let propertyName: String
    var city: String?
    var state: String?
    var propertyType: String?
    var layoutMode: PropertyLayoutMode?
    /// Real unit relationships only. A nil-unit row is property scope and must
    /// never be rendered as a blank/fake unit.
    var units: [Membership]
    var propertyLevelMembership: Membership? = nil

    var id: String { propertyId }
    var usageStates: Set<UnitUsageState> {
        Set(units.map { UnitUsageState.resolve(activeTenancyId: $0.activeTenancyId ?? $0.tenancyId, usageMode: $0.usageMode) })
    }
    var primaryUsageState: UnitUsageState {
        if usageStates.count > 1 { return .unknown }
        return usageStates.first ?? .unknown
    }
    var isMixed: Bool { usageStates.count > 1 }
    var locationSummary: String {
        [city, state].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }.joined(separator: ", ")
    }
    var needsFirstUnit: Bool {
        if layoutMode == .wholeHome { return false }
        if layoutMode == .multiUnit { return units.isEmpty }
        // Before owned-property details arrive, a nil-unit membership proves
        // property scope but does not prove that a multi-unit setup is empty.
        return units.isEmpty && propertyLevelMembership == nil
    }
    var isExplicitWholeHome: Bool { layoutMode == .wholeHome }
    var showsPropertyLevelLabel: Bool {
        layoutMode == .wholeHome || (layoutMode == nil && units.isEmpty && propertyLevelMembership != nil)
    }
    var unitSummary: String {
        if units.isEmpty || isExplicitWholeHome { return "" }
        return units.count == 1 ? (units.first?.unitName ?? "") : "\(units.count) units"
    }

    func localizedUnitSummary(language: AppLanguage) -> String {
        guard units.count > 1, !isExplicitWholeHome else { return unitSummary }
        return L10n.text(language, zh: "\(units.count) 个单元", en: "\(units.count) units")
    }

    /// Resolves home shortcuts without treating a nil unit as a real unit ID.
    func membership(forUnitID unitID: String?, selectedKey: MembershipContextKey?) -> Membership? {
        if let unitID = unitID?.nilIfEmpty {
            return units.first { $0.unitId.nilIfEmpty == unitID }
        }
        if let selectedKey,
           let selected = (units + [propertyLevelMembership].compactMap { $0 }).first(where: { $0.contextKey == selectedKey }) {
            return selected
        }
        return propertyLevelMembership
    }
}

struct PropertyNavigationTarget: Equatable {
    let propertyID: String?
    let unitID: String?
}

enum PropertyNavigationResolver {
    /// Parses the small set of iOS property routes. A missing property ID can
    /// only be inferred from a real unit membership or the current context;
    /// a nil unit remains nil and never matches the first blank row.
    static func resolve(
        propertyID: String?,
        unitID: String?,
        memberships: [Membership],
        selectedMembership: Membership?
    ) -> PropertyNavigationTarget {
        let normalizedUnitID = unitID?.nilIfEmpty
        let normalizedPropertyID = propertyID?.nilIfEmpty
        let unitMembership = normalizedUnitID.flatMap { unitID in
            memberships.first { $0.normalizedUnitId == unitID }
        }
        let resolvedPropertyID = normalizedPropertyID
            ?? unitMembership?.propertyId.nilIfEmpty
            ?? (normalizedUnitID == nil ? selectedMembership?.propertyId.nilIfEmpty : nil)
        return PropertyNavigationTarget(propertyID: resolvedPropertyID, unitID: normalizedUnitID)
    }

    static func workspaceMembership(
        for target: PropertyNavigationTarget,
        memberships: [Membership],
        selectedMembership: Membership?
    ) -> Membership? {
        if let unitID = target.unitID {
            if let direct = memberships.first(where: {
                $0.propertyId == target.propertyID && $0.normalizedUnitId == unitID
            }) {
                return direct
            }
            return memberships.first {
                $0.propertyId == target.propertyID
                    && $0.normalizedUnitId == nil
                    && $0.unitSummaries.contains(where: { $0.id == unitID })
            }
        }
        if let propertyID = target.propertyID {
            if let propertyLevel = memberships.first(where: {
                $0.propertyId == propertyID && $0.normalizedUnitId == nil
            }) {
                return propertyLevel
            }
            if selectedMembership?.propertyId == propertyID { return selectedMembership }
            return nil
        }
        return selectedMembership
    }
}

enum PropertyPortfolio {
    static func coverPhotoScopes(unitIDs: [String]) -> [PropertyContentScope] {
        [.propertyPublic] + unitIDs.map(PropertyContentScope.unit)
    }

    static func groups(from memberships: [Membership], ownedProperties: [PropertyRecord] = []) -> [PropertyPortfolioGroup] {
        var order: [String] = []
        var grouped: [String: PropertyPortfolioGroup] = [:]
        for row in memberships where row.appRole == .landlord {
            if grouped[row.propertyId] == nil {
                order.append(row.propertyId)
                grouped[row.propertyId] = PropertyPortfolioGroup(
                    propertyId: row.propertyId,
                    propertyName: row.propertyName,
                    city: row.city,
                    state: row.state,
                    propertyType: row.propertyType,
                    layoutMode: ownedProperties.first(where: { $0.id == row.propertyId })?.layoutMode,
                    units: []
                )
            }
            if row.normalizedUnitId == nil {
                grouped[row.propertyId]?.propertyLevelMembership = row
                let summaries = row.unitSummaries.map { summary in
                    Membership(
                        membershipId: row.membershipId,
                        propertyId: row.propertyId,
                        propertyName: row.propertyName,
                        unitId: summary.id,
                        unitName: summary.name,
                        tenancyId: nil,
                        role: row.role,
                        status: row.status,
                        joinedAt: row.joinedAt,
                        usageMode: summary.usageMode,
                        activeTenancyId: summary.activeTenancyId,
                        bedrooms: summary.bedrooms,
                        bathrooms: summary.bathrooms,
                        squareFeet: summary.squareFeet,
                        unitStatus: summary.status,
                        city: row.city,
                        state: row.state,
                        propertyType: row.propertyType
                    )
                }
                grouped[row.propertyId]?.units.append(contentsOf: summaries)
            } else {
                grouped[row.propertyId]?.units.append(row)
            }
            if grouped[row.propertyId]?.city == nil { grouped[row.propertyId]?.city = row.city }
            if grouped[row.propertyId]?.state == nil { grouped[row.propertyId]?.state = row.state }
            if grouped[row.propertyId]?.propertyType == nil { grouped[row.propertyId]?.propertyType = row.propertyType }
        }
        // A newly created property can legitimately have no units yet. It has
        // no membership row, so supplement memberships with owned properties.
        for property in ownedProperties where !property.isArchived && grouped[property.id] == nil {
            order.append(property.id)
            grouped[property.id] = PropertyPortfolioGroup(
                propertyId: property.id,
                propertyName: property.name,
                city: property.city,
                state: property.state,
                propertyType: property.propertyType,
                layoutMode: property.layoutMode,
                units: []
            )
        }
        return order.compactMap { propertyID -> PropertyPortfolioGroup? in
            guard var group = grouped[propertyID] else { return nil }
            var seen = Set<String>()
            group.units = group.units.filter { row in
                guard let unitID = row.normalizedUnitId else { return false }
                return seen.insert(unitID).inserted
            }
            return group
        }.sorted {
            $0.propertyName.localizedStandardCompare($1.propertyName) == .orderedAscending
        }
    }

    static func filter(_ groups: [PropertyPortfolioGroup], state: UnitUsageState?) -> [PropertyPortfolioGroup] {
        guard let state else { return groups }
        return groups.compactMap { group in
            let matching = group.units.filter {
                UnitUsageState.resolve(activeTenancyId: $0.activeTenancyId ?? $0.tenancyId, usageMode: $0.usageMode) == state
            }
            guard !matching.isEmpty else { return nil }
            var copy = group
            copy.units = matching
            return copy
        }
    }

    static func counts(from groups: [PropertyPortfolioGroup]) -> [UnitUsageState: Int] {
        var result: [UnitUsageState: Int] = [:]
        for group in groups {
            for unit in group.units {
                let state = UnitUsageState.resolve(activeTenancyId: unit.activeTenancyId ?? unit.tenancyId, usageMode: unit.usageMode)
                result[state, default: 0] += 1
            }
        }
        return result
    }
}

@MainActor
enum PropertyPortfolioCover {
    static func load(
        propertyID: String,
        unitIDs: [String],
        service: PropertyV2DataServicing,
        tokenProvider: () async throws -> String
    ) async -> UnitPhotoRecord? {
        guard let token = try? await tokenProvider() else { return nil }
        // nil unitID means property-public, never "all units". Whole-home
        // properties have no Unit rows, so this request is their only source.
        let scopes = PropertyPortfolio.coverPhotoScopes(unitIDs: unitIDs)
        var candidates: [UnitPhotoRecord] = []
        for scope in scopes {
            guard let photos = try? await service.loadPhotos(
                propertyID: propertyID, scope: scope, accessToken: token
            ) else { continue }
            candidates.append(contentsOf: photos.filter { photo in
                !photo.isArchived
                    && photo.propertyId == propertyID
                    && scope.matches(propertyID: photo.propertyId, unitID: photo.unitId)
            })
        }
        return UnitPhotoCover.selection(from: candidates)
    }
}

enum UIOverhaulCopy {
    static func text(_ language: AppLanguage, zh: String, en: String) -> String {
        language == .zhHans ? zh : en
    }

    static func usage(_ state: UnitUsageState, language: AppLanguage) -> String {
        switch state {
        case .rented: return text(language, zh: "出租中", en: "Rented")
        case .rentalReady: return text(language, zh: "待出租", en: "For rent")
        case .ownerOccupied: return text(language, zh: "自住", en: "Owner occupied")
        case .unavailable: return text(language, zh: "暂停使用", en: "Unavailable")
        case .unknown: return text(language, zh: "状态待确认", en: "Status unknown")
        }
    }

    static func listing(_ status: String, language: AppLanguage) -> String {
        switch status {
        case "draft": return text(language, zh: "草稿", en: "Draft")
        case "published": return text(language, zh: "已发布", en: "Published")
        case "paused": return text(language, zh: "已暂停", en: "Paused")
        case "rented": return text(language, zh: "已租出", en: "Rented")
        case "closed": return text(language, zh: "已关闭", en: "Closed")
        default: return text(language, zh: "未发布", en: "Not listed")
        }
    }
}
