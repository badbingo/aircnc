import XCTest
@testable import Aircnc

final class PropertyPortfolioTests: XCTestCase {
    func testUsagePrecedenceAndHistoricalUnknown() {
        XCTAssertEqual(UnitUsageState.resolve(activeTenancyId: "t1", usageMode: "owner_occupied"), .rented)
        XCTAssertEqual(UnitUsageState.resolve(activeTenancyId: nil, usageMode: "rental_ready"), .rentalReady)
        XCTAssertEqual(UnitUsageState.resolve(activeTenancyId: nil, usageMode: "owner_occupied"), .ownerOccupied)
        XCTAssertEqual(UnitUsageState.resolve(activeTenancyId: nil, usageMode: "unavailable"), .unavailable)
        XCTAssertEqual(UnitUsageState.resolve(activeTenancyId: nil, usageMode: "available"), .unknown)
        XCTAssertEqual(UnitUsageState.resolve(activeTenancyId: nil, usageMode: nil), .unknown)
        XCTAssertEqual(UnitUsageState.resolve(activeTenancyId: "", usageMode: nil), .unknown)
    }

    func testGroupsUnitsByPropertyAndFiltersWithoutLeakingOtherUnits() {
        let firstUnit = membership(property: "p1", propertyName: "Maple", unit: "u1", usage: "rental_ready")
        let secondUnit = membership(property: "p1", propertyName: "Maple", unit: "u2", tenancy: "t2", usage: "owner_occupied")
        let other = membership(property: "p2", propertyName: "Lake", unit: "u3", usage: "owner_occupied")
        let tenant = membership(property: "p3", propertyName: "Tenant home", unit: "u4", role: "tenant", tenancy: "t4")

        let groups = PropertyPortfolio.groups(from: [firstUnit, secondUnit, other, tenant])
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups.first(where: { $0.propertyId == "p1" })?.units.count, 2)
        XCTAssertTrue(groups.first(where: { $0.propertyId == "p1" })?.isMixed == true)

        let ready = PropertyPortfolio.filter(groups, state: .rentalReady)
        XCTAssertEqual(ready.count, 1)
        XCTAssertEqual(ready.first?.units.map(\.unitId), ["u1"])
        let occupied = PropertyPortfolio.filter(groups, state: .ownerOccupied)
        XCTAssertEqual(Set(occupied.map(\.propertyId)), ["p2"])
        XCTAssertEqual(occupied.first?.units.map(\.unitId), ["u3"])
        let rented = PropertyPortfolio.filter(groups, state: .rented)
        XCTAssertEqual(rented.first(where: { $0.propertyId == "p1" })?.units.map(\.unitId), ["u2"])

        let counts = PropertyPortfolio.counts(from: groups)
        XCTAssertEqual(counts[.rentalReady], 1)
        XCTAssertEqual(counts[.rented], 1)
        XCTAssertEqual(counts[.ownerOccupied], 1)
    }

    func testOwnedPropertyWithoutUnitsIsVisibleButExcludedFromUsageCounts() {
        let existing = membership(property: "p1", propertyName: "Maple", unit: "u1", usage: "rental_ready")
        let empty = PropertyRecord(
            id: "p2", ownerId: "owner", name: "Genter St.", addressLine1: nil, addressLine2: nil,
            city: "Austin", state: "TX", postalCode: nil, country: "US",
            propertyType: "single_family", archivedAt: nil
        )
        let archived = PropertyRecord(
            id: "p3", ownerId: "owner", name: "Archived", addressLine1: nil, addressLine2: nil,
            city: nil, state: nil, postalCode: nil, country: "US",
            propertyType: "other", archivedAt: "2026-01-01"
        )

        let groups = PropertyPortfolio.groups(from: [existing], ownedProperties: [empty, archived])

        XCTAssertEqual(groups.count, 2)
        let emptyGroup = groups.first { $0.propertyId == "p2" }
        XCTAssertEqual(emptyGroup?.propertyName, "Genter St.")
        XCTAssertTrue(emptyGroup?.units.isEmpty == true)
        XCTAssertTrue(emptyGroup?.needsFirstUnit == true)
        XCTAssertEqual(emptyGroup?.primaryUsageState, .unknown)
        XCTAssertEqual(PropertyPortfolio.counts(from: groups)[.rentalReady], 1)
        XCTAssertEqual(PropertyPortfolio.filter(groups, state: .rentalReady).map(\.propertyId), ["p1"])
    }

    func testConfirmedEmptyMultiUnitStillNeedsFirstUnit() {
        let empty = PropertyRecord(
            id: "p-empty", ownerId: "owner", name: "New duplex", addressLine1: nil, addressLine2: nil,
            city: nil, state: nil, postalCode: nil, country: "US",
            propertyType: "multi_family", layoutMode: .multiUnit, archivedAt: nil
        )
        let groups = PropertyPortfolio.groups(from: [], ownedProperties: [empty])

        XCTAssertEqual(groups.count, 1)
        XCTAssertTrue(groups[0].needsFirstUnit)
        XCTAssertFalse(groups[0].showsPropertyLevelLabel)
    }

    func testNilUnitMembershipStaysPropertyLevelInsteadOfBecomingBlankUnit() throws {
        let propertyLevel = membership(property: "p-home", propertyName: "Maple House", unit: "", unitName: "")
        let otherUnit = membership(property: "p-multi", propertyName: "Duplex", unit: "u1")
        let groups = PropertyPortfolio.groups(from: [propertyLevel, otherUnit])

        let home = try XCTUnwrap(groups.first { $0.propertyId == "p-home" })
        XCTAssertTrue(home.units.isEmpty)
        XCTAssertFalse(home.needsFirstUnit)
        XCTAssertTrue(home.showsPropertyLevelLabel)
        XCTAssertEqual(home.propertyLevelMembership?.normalizedUnitId, nil)
        XCTAssertEqual(home.membership(forUnitID: nil, selectedKey: nil)?.contextKey, propertyLevel.contextKey)

        let target = PropertyNavigationResolver.resolve(
            propertyID: "p-home", unitID: nil,
            memberships: [propertyLevel, otherUnit], selectedMembership: propertyLevel
        )
        XCTAssertEqual(target, PropertyNavigationTarget(propertyID: "p-home", unitID: nil))
        let resolved = PropertyNavigationResolver.workspaceMembership(
            for: target, memberships: [propertyLevel, otherUnit], selectedMembership: otherUnit
        )
        XCTAssertEqual(resolved?.contextKey, propertyLevel.contextKey)
    }

    func testPropertyLevelRowPlusTwoNewUnitsDoesNotShowEmptySetup() throws {
        var propertyLevel = membership(property: "p-la-jolla", propertyName: "La Jolla 海景房", unit: "", unitName: "")
        propertyLevel.unitSummaries = [
            MembershipUnitSummary(id: "u-1", name: "1 bed", usageMode: "rented"),
            MembershipUnitSummary(id: "u-2", name: "2 bed", usageMode: "rental_ready"),
        ]
        let record = PropertyRecord(
            id: "p-la-jolla", ownerId: "owner", name: "La Jolla 海景房", addressLine1: nil,
            addressLine2: nil, city: nil, state: nil, postalCode: nil, country: "US",
            propertyType: "multi_family", layoutMode: .multiUnit, archivedAt: nil
        )
        let groups = PropertyPortfolio.groups(from: [propertyLevel], ownedProperties: [record])
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.units.count, 2)
        XCTAssertFalse(group.needsFirstUnit)
        XCTAssertEqual(group.unitSummary, "2 units")
        XCTAssertNotNil(group.propertyLevelMembership)
        XCTAssertEqual(PropertyPortfolio.filter(groups, state: .rented).flatMap(\.units).map(\.unitId), ["u-1"])
    }

    func testRouteResolutionInfersPropertyOnlyFromRealUnitAndKeepsNilUnitProperty() throws {
        let home = membership(property: "p-home", propertyName: "Maple House", unit: "", unitName: "")
        let unitA = membership(property: "p-multi", propertyName: "Duplex", unit: "u-a")
        let unitB = membership(property: "p-multi", propertyName: "Duplex", unit: "u-b")

        let inferred = PropertyNavigationResolver.resolve(
            propertyID: nil, unitID: "u-b",
            memberships: [home, unitA, unitB], selectedMembership: unitA
        )
        XCTAssertEqual(inferred.propertyID, "p-multi")
        XCTAssertEqual(inferred.unitID, "u-b")
        XCTAssertEqual(PropertyNavigationResolver.workspaceMembership(
            for: inferred, memberships: [home, unitA, unitB], selectedMembership: unitA
        )?.contextKey, unitB.contextKey)

        let propertyOnly = PropertyNavigationResolver.resolve(
            propertyID: "p-home", unitID: "  ",
            memberships: [home, unitA], selectedMembership: unitA
        )
        XCTAssertEqual(propertyOnly, PropertyNavigationTarget(propertyID: "p-home", unitID: nil))
        XCTAssertEqual(PropertyNavigationResolver.workspaceMembership(
            for: propertyOnly, memberships: [home, unitA], selectedMembership: unitA
        )?.contextKey, home.contextKey)

        let currentPropertyOnly = PropertyNavigationResolver.resolve(
            propertyID: nil, unitID: nil,
            memberships: [home, unitA], selectedMembership: home
        )
        XCTAssertEqual(currentPropertyOnly, PropertyNavigationTarget(propertyID: "p-home", unitID: nil))
        XCTAssertEqual(PropertyNavigationResolver.workspaceMembership(
            for: currentPropertyOnly, memberships: [home, unitA], selectedMembership: home
        )?.contextKey, home.contextKey)
    }

    private func membership(property: String, propertyName: String = "Property", unit: String, unitName: String? = nil, role: String = "landlord", tenancy: String? = nil, usage: String? = nil) -> Membership {
        Membership(
            membershipId: property,
            propertyId: property,
            propertyName: propertyName,
            unitId: unit,
            unitName: unitName ?? "Unit \(unit)",
            tenancyId: tenancy,
            role: role,
            status: "active",
            joinedAt: nil,
            usageMode: usage,
            activeTenancyId: tenancy,
            city: "Austin",
            state: "TX"
        )
    }
}
