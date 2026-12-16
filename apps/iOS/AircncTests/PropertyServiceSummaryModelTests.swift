import XCTest
@testable import Aircnc

@MainActor
final class PropertyServiceSummaryModelTests: XCTestCase {
    private enum SummaryTestError: Error {
        case loaderFailed
        case tokenFailed
    }

    func testCountsFilterScopeArchiveStateAndDuplicateIDs() async {
        let units = [
            summaryUnit(id: "unit-1", propertyID: "property-1"),
            summaryUnit(id: "unit-2", propertyID: "property-1"),
            summaryUnit(id: "unit-other", propertyID: "property-2")
        ]
        let assets = [
            summaryItem(id: "asset-1", propertyID: "property-1"),
            summaryItem(id: "asset-1", propertyID: "property-1"),
            summaryItem(id: "asset-archived", propertyID: "property-1", isArchived: true),
            summaryItem(id: "asset-other-property", propertyID: "property-2")
        ]
        // Active and paused plans are both counted.
        let plans = [
            summaryItem(id: "plan-active", propertyID: "property-1", planIsActive: true),
            summaryItem(id: "plan-paused", propertyID: "property-1", planIsActive: false),
            summaryItem(id: "plan-active", propertyID: "property-1"),
            summaryItem(id: "plan-other-property", propertyID: "property-2")
        ]
        let providers = [
            summaryItem(id: "provider-1", propertyID: "property-1"),
            summaryItem(id: "provider-1", propertyID: "property-1"),
            summaryItem(id: "provider-archived", propertyID: "property-1", isArchived: true),
            summaryItem(id: "provider-other-property", propertyID: "property-2")
        ]
        let requests = [
            summaryItem(id: "request-1", propertyID: "property-1", unitID: "unit-1"),
            summaryItem(id: "request-1", propertyID: "property-1", unitID: "unit-2"),
            summaryItem(id: "request-2", propertyID: "property-1", unitID: "unit-2"),
            summaryItem(id: "request-other-unit", propertyID: "property-1", unitID: "unit-other"),
            summaryItem(id: "request-without-unit", propertyID: "property-1", unitID: nil),
            summaryItem(id: "request-other-property", propertyID: "property-2", unitID: "unit-1")
        ]

        var loaders = PropertyServiceSummaryLoaders()
        loaders.assets = { propertyID, token in
            XCTAssertEqual(propertyID, "property-1")
            XCTAssertEqual(token, "test-token")
            return assets
        }
        loaders.plans = { propertyID, token in
            XCTAssertEqual(propertyID, "property-1")
            XCTAssertEqual(token, "test-token")
            return plans
        }
        loaders.providers = { propertyID, token in
            XCTAssertEqual(propertyID, "property-1")
            XCTAssertEqual(token, "test-token")
            return providers
        }
        loaders.requests = { token in
            XCTAssertEqual(token, "test-token")
            return requests
        }

        let model = PropertyServiceSummaryModel()
        await model.refresh(
            propertyID: "property-1",
            units: units,
            loaders: loaders,
            tokenProvider: { "test-token" }
        )

        XCTAssertEqual(model.counts, PropertyServiceCounts(
            assets: 1,
            plans: 2,
            providers: 1,
            requests: 3
        ))
        XCTAssertFalse(model.isLoading)
    }

    func testPlansIncludeActiveAndPausedButExcludeOtherProperties() async {
        let active = PropertyServiceSummaryItem(plan: summaryPlan(id: "plan-active", propertyID: "property-1", isActive: true))
        let paused = PropertyServiceSummaryItem(plan: summaryPlan(id: "plan-paused", propertyID: "property-1", isActive: false))
        let other = PropertyServiceSummaryItem(plan: summaryPlan(id: "plan-other-property", propertyID: "property-2", isActive: true))
        XCTAssertEqual(active.planIsActive, true)
        XCTAssertEqual(paused.planIsActive, false)
        let loaders = summaryLoaders(plans: [active, paused, other])
        let model = PropertyServiceSummaryModel()

        await model.refresh(
            propertyID: "property-1",
            units: [summaryUnit(id: "unit-1", propertyID: "property-1")],
            loaders: loaders,
            tokenProvider: { "test-token" }
        )

        XCTAssertEqual(model.counts.plans, 2)
    }

    func testEmptyUnitsCountsPropertyScopedRequestsAndRejectsForgedUnit() async {
        let requests = [
            summaryItem(id: "request-public", propertyID: "property-1", unitID: nil),
            summaryItem(id: "request-whole-home", propertyID: "property-1", unitID: nil),
            summaryItem(id: "request-forged-unit", propertyID: "property-1", unitID: "unit-not-in-property"),
            summaryItem(id: "request-other-property", propertyID: "property-2", unitID: nil)
        ]
        let loaders = PropertyServiceSummaryLoaders(
            assets: { _, _ in [summaryItem(id: "asset-1", propertyID: "property-1")] },
            plans: { _, _ in [summaryItem(id: "plan-1", propertyID: "property-1")] },
            providers: { _, _ in [summaryItem(id: "provider-1", propertyID: "property-1")] },
            requests: { _ in requests }
        )
        let model = PropertyServiceSummaryModel()

        await model.refresh(
            propertyID: "property-1",
            units: [],
            loaders: loaders,
            tokenProvider: { "test-token" }
        )

        XCTAssertEqual(model.counts, PropertyServiceCounts(
            assets: 1,
            plans: 1,
            providers: 1,
            requests: 2
        ))
    }

    func testPropertyRequestCountsIncludePublicAndOnlyCurrentPropertyUnits() async {
        let requests = [
            summaryItem(id: "request-public", propertyID: "property-1", unitID: nil),
            summaryItem(id: "request-a", propertyID: "property-1", unitID: "unit-1"),
            summaryItem(id: "request-b", propertyID: "property-1", unitID: "unit-2"),
            summaryItem(id: "request-foreign-unit", propertyID: "property-1", unitID: "unit-other"),
            summaryItem(id: "request-other-property", propertyID: "property-2", unitID: nil)
        ]
        let model = PropertyServiceSummaryModel()
        await model.refresh(
            propertyID: "property-1",
            units: [
                summaryUnit(id: "unit-1", propertyID: "property-1"),
                summaryUnit(id: "unit-2", propertyID: "property-1"),
                summaryUnit(id: "unit-other", propertyID: "property-2")
            ],
            loaders: summaryLoaders(requests: requests),
            tokenProvider: { "test-token" }
        )
        XCTAssertEqual(model.counts.requests, 3)
    }

    func testOneLoaderFailureNilsOnlyThatItem() async {
        let loaders = PropertyServiceSummaryLoaders(
            assets: { _, _ in throw SummaryTestError.loaderFailed },
            plans: { _, _ in [summaryItem(id: "plan-1", propertyID: "property-1")] },
            providers: { _, _ in
                [
                    summaryItem(id: "provider-1", propertyID: "property-1"),
                    summaryItem(id: "provider-2", propertyID: "property-1")
                ]
            },
            requests: { _ in
                [summaryItem(id: "request-1", propertyID: "property-1", unitID: "unit-1")]
            }
        )
        let model = PropertyServiceSummaryModel()

        await model.refresh(
            propertyID: "property-1",
            units: [summaryUnit(id: "unit-1", propertyID: "property-1")],
            loaders: loaders,
            tokenProvider: { "test-token" }
        )

        XCTAssertEqual(model.counts, PropertyServiceCounts(
            assets: nil,
            plans: 1,
            providers: 2,
            requests: 1
        ))
    }

    func testRequestLoaderFailureNilsOnlyRequests() async {
        let loaders = PropertyServiceSummaryLoaders(
            assets: { _, _ in [summaryItem(id: "asset-1", propertyID: "property-1")] },
            plans: { _, _ in [summaryItem(id: "plan-1", propertyID: "property-1")] },
            providers: { _, _ in [summaryItem(id: "provider-1", propertyID: "property-1")] },
            requests: { _ in throw SummaryTestError.loaderFailed }
        )
        let model = PropertyServiceSummaryModel()

        await model.refresh(
            propertyID: "property-1",
            units: [summaryUnit(id: "unit-1", propertyID: "property-1")],
            loaders: loaders,
            tokenProvider: { "test-token" }
        )

        XCTAssertEqual(model.counts, PropertyServiceCounts(
            assets: 1,
            plans: 1,
            providers: 1,
            requests: nil
        ))
    }

    func testTokenFailureNilsEveryItemInsteadOfShowingZero() async {
        let loaders = PropertyServiceSummaryLoaders(
            assets: { _, _ in
                XCTFail("Asset loader must not run without a token")
                return []
            },
            plans: { _, _ in
                XCTFail("Plan loader must not run without a token")
                return []
            },
            providers: { _, _ in
                XCTFail("Provider loader must not run without a token")
                return []
            },
            requests: { _ in
                XCTFail("Request loader must not run without a token")
                return []
            }
        )
        let model = PropertyServiceSummaryModel()

        await model.refresh(
            propertyID: "property-1",
            units: [summaryUnit(id: "unit-1", propertyID: "property-1")],
            loaders: loaders,
            tokenProvider: { throw SummaryTestError.tokenFailed }
        )

        XCTAssertNil(model.counts.assets)
        XCTAssertNil(model.counts.plans)
        XCTAssertNil(model.counts.providers)
        XCTAssertNil(model.counts.requests)
        XCTAssertEqual(model.counts, .unavailable)
    }

    func testEmptySuccessfulResultsAreZeroNotUnavailable() async {
        let model = PropertyServiceSummaryModel()

        await model.refresh(
            propertyID: "property-1",
            units: [summaryUnit(id: "unit-1", propertyID: "property-1")],
            loaders: summaryLoaders(assets: [], plans: [], providers: [], requests: []),
            tokenProvider: { "test-token" }
        )

        XCTAssertEqual(model.counts, PropertyServiceCounts(
            assets: 0,
            plans: 0,
            providers: 0,
            requests: 0
        ))
    }

    func testOldPropertyResponseCannotOverwriteRefreshedProperty() async {
        let releaseGate = SummaryReleaseGate()
        let oldStarted = XCTestExpectation(description: "Old property asset request started")
        let loaders = PropertyServiceSummaryLoaders(
            assets: { propertyID, _ in
                if propertyID == "property-old" {
                    oldStarted.fulfill()
                    return await releaseGate.waitForRelease()
                }
                return [
                    summaryItem(id: "new-asset-1", propertyID: propertyID),
                    summaryItem(id: "new-asset-2", propertyID: propertyID)
                ]
            },
            plans: { propertyID, _ in
                propertyID == "property-old"
                    ? [summaryItem(id: "old-plan", propertyID: propertyID)]
                    : [
                        summaryItem(id: "new-plan-1", propertyID: propertyID),
                        summaryItem(id: "new-plan-2", propertyID: propertyID)
                    ]
            },
            providers: { propertyID, _ in
                propertyID == "property-old"
                    ? [summaryItem(id: "old-provider", propertyID: propertyID)]
                    : [
                        summaryItem(id: "new-provider-1", propertyID: propertyID),
                        summaryItem(id: "new-provider-2", propertyID: propertyID)
                    ]
            },
            requests: { _ in
                [
                    summaryItem(id: "old-request", propertyID: "property-old", unitID: "old-unit"),
                    summaryItem(id: "new-request-1", propertyID: "property-new", unitID: "new-unit"),
                    summaryItem(id: "new-request-2", propertyID: "property-new", unitID: "new-unit")
                ]
            }
        )
        let model = PropertyServiceSummaryModel()
        let oldUnits = [summaryUnit(id: "old-unit", propertyID: "property-old")]
        let newUnits = [summaryUnit(id: "new-unit", propertyID: "property-new")]

        let oldRefresh = Task {
            await model.refresh(
                propertyID: "property-old",
                units: oldUnits,
                loaders: loaders,
                tokenProvider: { "test-token" }
            )
        }
        await fulfillment(of: [oldStarted], timeout: 2)

        await model.refresh(
            propertyID: "property-new",
            units: newUnits,
            loaders: loaders,
            tokenProvider: { "test-token" }
        )
        let newCounts = PropertyServiceCounts(
            assets: 2,
            plans: 2,
            providers: 2,
            requests: 2
        )
        XCTAssertEqual(model.counts, newCounts)

        await releaseGate.release([
            summaryItem(id: "old-asset", propertyID: "property-old")
        ])
        await oldRefresh.value

        XCTAssertEqual(model.counts, newCounts)
        XCTAssertFalse(model.isLoading)
    }

    func testEmptyPropertyIDClearsPreviouslyLoadedCounts() async {
        let model = PropertyServiceSummaryModel()
        await model.refresh(
            propertyID: "property-1",
            units: [summaryUnit(id: "unit-1", propertyID: "property-1")],
            loaders: summaryLoaders(
                assets: [summaryItem(id: "asset-1", propertyID: "property-1")],
                plans: [summaryItem(id: "plan-1", propertyID: "property-1")],
                providers: [summaryItem(id: "provider-1", propertyID: "property-1")],
                requests: [summaryItem(id: "request-1", propertyID: "property-1", unitID: "unit-1")]
            ),
            tokenProvider: { "test-token" }
        )
        XCTAssertNotEqual(model.counts, .unavailable)

        var emptyLoaders = PropertyServiceSummaryLoaders()
        emptyLoaders.assets = { _, _ in
            XCTFail("Empty property ID must not call loaders")
            return []
        }
        emptyLoaders.requests = { _ in
            XCTFail("Empty property ID must not call loaders")
            return []
        }

        await model.refresh(
            propertyID: "",
            units: [],
            loaders: emptyLoaders,
            tokenProvider: {
                XCTFail("Empty property ID must not request a token")
                throw SummaryTestError.tokenFailed
            }
        )

        XCTAssertEqual(model.counts, .unavailable)
        XCTAssertFalse(model.isLoading)
    }

}

private func summaryUnit(id: String, propertyID: String) -> UnitRecord {
    UnitRecord(
        id: id,
        propertyId: propertyID,
        name: id,
        bedrooms: nil,
        bathrooms: nil,
        squareFeet: nil,
        status: "available",
        archivedAt: nil
    )
}

private func summaryItem(
    id: String,
    propertyID: String,
    unitID: String? = nil,
    isArchived: Bool = false,
    planIsActive: Bool? = nil
) -> PropertyServiceSummaryItem {
    PropertyServiceSummaryItem(
        id: id,
        propertyID: propertyID,
        unitID: unitID,
        isArchived: isArchived,
        planIsActive: planIsActive
    )
}

private func summaryPlan(id: String, propertyID: String, isActive: Bool) -> MaintenancePlan {
    MaintenancePlan(
        id: id,
        propertyId: propertyID,
        unitId: "unit-1",
        assetId: nil,
        title: id,
        description: "",
        category: "hvac",
        intervalValue: 1,
        intervalUnit: .month,
        lastCompletedOn: nil,
        nextDueOn: "2026-12-20",
        remindDaysBefore: 7,
        isActive: isActive
    )
}

private func summaryLoaders(
    assets: [PropertyServiceSummaryItem]? = nil,
    plans: [PropertyServiceSummaryItem]? = nil,
    providers: [PropertyServiceSummaryItem]? = nil,
    requests: [PropertyServiceSummaryItem]? = nil
) -> PropertyServiceSummaryLoaders {
    var loaders = PropertyServiceSummaryLoaders()
    if let assets {
        loaders.assets = { _, _ in assets }
    }
    if let plans {
        loaders.plans = { _, _ in plans }
    }
    if let providers {
        loaders.providers = { _, _ in providers }
    }
    if let requests {
        loaders.requests = { _ in requests }
    }
    return loaders
}

private actor SummaryReleaseGate {
    private var rows: [PropertyServiceSummaryItem]?
    private var continuation: CheckedContinuation<[PropertyServiceSummaryItem], Never>?

    func waitForRelease() async -> [PropertyServiceSummaryItem] {
        if let rows { return rows }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func release(_ rows: [PropertyServiceSummaryItem]) {
        self.rows = rows
        continuation?.resume(returning: rows)
        continuation = nil
    }
}
