import XCTest
@testable import Aircnc

final class MaintenancePlanModelTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(_ value: String) -> Date {
        if let nominal = MaintenancePlanDate.date(value) { return nominal }
        return ISO8601DateFormatter().date(from: value)!
    }

    private func string(_ date: Date) -> String {
        MaintenancePlanDate.string(from: date, calendar: calendar)
    }

    private func makePlan(
        id: String = "plan-1",
        propertyID: String = "property-1",
        unitID: String? = "unit-1",
        lastCompletedOn: String? = nil,
        nextDueOn: String = "2027-01-15",
        remindDaysBefore: Int = 14,
        isActive: Bool = true
    ) -> MaintenancePlan {
        MaintenancePlan(
            id: id,
            propertyId: propertyID,
            unitId: unitID,
            assetId: nil,
            title: "HVAC check",
            description: "",
            category: MaintenancePlanCategory.hvac.rawValue,
            intervalValue: 3,
            intervalUnit: .month,
            lastCompletedOn: lastCompletedOn,
            nextDueOn: nextDueOn,
            remindDaysBefore: remindDaysBefore,
            isActive: isActive
        )
    }

    // MARK: Recurrence and nominal calendar dates

    func testLeapYearAndMonthEndRecurrence() {
        XCTAssertEqual(string(MaintenancePlanSchedule.nextDue(
            from: date("2024-01-31"), value: 1, unit: .month, calendar: calendar
        )!), "2024-02-29")
        XCTAssertEqual(string(MaintenancePlanSchedule.nextDue(
            from: date("2026-01-31"), value: 1, unit: .month, calendar: calendar
        )!), "2026-02-28")
        XCTAssertEqual(string(MaintenancePlanSchedule.nextDue(
            from: date("2024-02-29"), value: 1, unit: .year, calendar: calendar
        )!), "2025-02-28")
        XCTAssertEqual(string(MaintenancePlanSchedule.nextDue(
            from: date("2024-02-29"), value: 4, unit: .year, calendar: calendar
        )!), "2028-02-29")
        XCTAssertEqual(string(MaintenancePlanSchedule.nextDue(
            from: date("2026-12-08"), value: 2, unit: .week, calendar: calendar
        )!), "2026-12-22")
        XCTAssertNil(MaintenancePlanSchedule.nextDue(
            from: date("2026-12-08"), value: 121, unit: .day, calendar: calendar
        ))
    }

    func testStrictDateValidationRejectsNormalizedInvalidDates() {
        XCTAssertTrue(MaintenancePlanDate.isValid("2024-02-29"))
        XCTAssertTrue(MaintenancePlanDate.isValid("2026-12-31"))
        XCTAssertFalse(MaintenancePlanDate.isValid("2026-02-29"))
        XCTAssertFalse(MaintenancePlanDate.isValid("2026-04-31"))
        XCTAssertFalse(MaintenancePlanDate.isValid("2026-13-01"))
        XCTAssertFalse(MaintenancePlanDate.isValid("2026-00-10"))
        XCTAssertFalse(MaintenancePlanDate.isValid("2026-12-00"))
        XCTAssertFalse(MaintenancePlanDate.isValid("2026-12-32"))
        XCTAssertFalse(MaintenancePlanDate.isValid("2026-1-01"))
        XCTAssertFalse(MaintenancePlanDate.isValid(" 2026-12-01"))
        XCTAssertFalse(MaintenancePlanDate.isValid("2026-12-01T00:00:00Z"))
        XCTAssertNil(MaintenancePlanDate.date("2026-02-30"))
    }

    func testDueWindowBoundariesAndPausedState() {
        let now = date("2026-12-08")
        XCTAssertEqual(MaintenancePlanDate.dueState(
            nextDueOn: "2026-12-07", remindDaysBefore: 3, isActive: true, now: now, calendar: calendar
        ), .overdue(days: 1))
        XCTAssertEqual(MaintenancePlanDate.dueState(
            nextDueOn: "2026-12-08", remindDaysBefore: 0, isActive: true, now: now, calendar: calendar
        ), .dueSoon(days: 0))
        XCTAssertEqual(MaintenancePlanDate.dueState(
            nextDueOn: "2026-12-22", remindDaysBefore: 14, isActive: true, now: now, calendar: calendar
        ), .dueSoon(days: 14))
        XCTAssertEqual(MaintenancePlanDate.dueState(
            nextDueOn: "2026-12-23", remindDaysBefore: 14, isActive: true, now: now, calendar: calendar
        ), .scheduled(days: 15))
        XCTAssertEqual(MaintenancePlanDate.dueState(
            nextDueOn: "2026-12-01", remindDaysBefore: 3, isActive: false, now: now, calendar: calendar
        ), .inactive)
        XCTAssertEqual(MaintenancePlanDate.dueState(
            nextDueOn: "2026-02-30", remindDaysBefore: 3, isActive: true, now: now, calendar: calendar
        ), .inactive)
    }

    // MARK: Completion

    func testCompletionValidationRejectsInvalidAndBackdatedDates() throws {
        let plan = makePlan(lastCompletedOn: "2026-12-08")
        XCTAssertThrowsError(try MaintenancePlanCompletionInput.validate(
            plan: plan, completedOn: "2026-12-07", note: ""
        )) { error in
            XCTAssertEqual(error as? MaintenancePlanError, .completionBeforeLatest)
        }
        XCTAssertThrowsError(try MaintenancePlanCompletionInput.validate(
            plan: plan, completedOn: "2026-02-30", note: ""
        )) { error in
            XCTAssertEqual(error as? MaintenancePlanError, .invalidDate)
        }
        let equal = try MaintenancePlanCompletionInput.validate(
            plan: plan, completedOn: "2026-12-08", note: "  replaced filter  "
        )
        XCTAssertEqual(equal, "replaced filter")
        XCTAssertThrowsError(try MaintenancePlanCompletionInput.validate(
            plan: plan, completedOn: "2026-12-09", note: String(repeating: "x", count: 4_001)
        )) { error in
            XCTAssertEqual(error as? MaintenancePlanError, .noteTooLong)
        }
    }

    func testDuplicateCompletionDoesNotAdvanceOrReactivatePlan() throws {
        let plan = makePlan(
            lastCompletedOn: "2026-12-01",
            nextDueOn: "2027-03-01",
            isActive: false
        )
        let duplicate = MaintenancePlanCompletion(
            completionId: "completion-existing",
            nextDueOn: "2027-03-01",
            duplicate: true
        )
        let updated = try XCTUnwrap(plan.applyingCompletion(duplicate, completedOn: "2026-12-08"))
        XCTAssertEqual(updated.lastCompletedOn, "2026-12-01")
        XCTAssertEqual(updated.nextDueOn, "2027-03-01")
        XCTAssertFalse(updated.isActive)

        let first = MaintenancePlanCompletion(
            completionId: "completion-new",
            nextDueOn: "2027-03-08",
            duplicate: false
        )
        let advanced = try XCTUnwrap(plan.applyingCompletion(first, completedOn: "2026-12-08"))
        XCTAssertEqual(advanced.lastCompletedOn, "2026-12-08")
        XCTAssertEqual(advanced.nextDueOn, "2027-03-08")
        XCTAssertTrue(advanced.isActive)
        XCTAssertNil(plan.applyingCompletion(
            MaintenancePlanCompletion(completionId: "", nextDueOn: "bad", duplicate: false),
            completedOn: "2026-12-08"
        ))
    }

    func testDraftValidatesScopeAndLimits() throws {
        let draft = MaintenancePlanDraft(
            propertyId: "property-1",
            unitId: "unit-1",
            title: "  Roof inspection  ",
            intervalValue: 12,
            intervalUnit: .month,
            nextDueOn: "2027-01-01",
            remindDaysBefore: 30
        )
        XCTAssertEqual(try draft.validated().title, "Roof inspection")
        let propertyPublic = MaintenancePlanDraft(
            propertyId: "10000000-0000-0000-0000-000000000001",
            unitId: nil,
            title: "Whole-home HVAC service",
            nextDueOn: "2027-01-01"
        )
        XCTAssertNil(try propertyPublic.validated().unitId)
        XCTAssertNil(try MaintenancePlanDraft(
            propertyId: "10000000-0000-0000-0000-000000000001",
            unitId: "", title: "Normalized blank unit", nextDueOn: "2027-01-01"
        ).validated().unitId)
        XCTAssertThrowsError(try MaintenancePlanDraft(
            propertyId: "../other", unitId: "unit-1", title: "Roof", nextDueOn: "2027-01-01"
        ).validated())
        XCTAssertThrowsError(try MaintenancePlanDraft(
            propertyId: "property-1", unitId: "unit-1", title: "", nextDueOn: "2027-01-01"
        ).validated())
        XCTAssertThrowsError(try MaintenancePlanDraft(
            propertyId: "property-1", unitId: "unit-1", title: "Roof",
            intervalValue: 0, nextDueOn: "2027-01-01"
        ).validated())
    }

    @MainActor
    func testPropertyPublicAndAllUnitsUseDistinctScopes() async throws {
        let property = "10000000-0000-0000-0000-000000000001"
        let unitA = "20000000-0000-0000-0000-000000000001"
        let unitB = "20000000-0000-0000-0000-000000000002"
        let service = PlanDeleteService(plans: [
            makePlan(id: "public", propertyID: property, unitID: nil),
            makePlan(id: "a", propertyID: property, unitID: unitA),
            makePlan(id: "b", propertyID: property, unitID: unitB),
            makePlan(id: "other-property", propertyID: "other", unitID: nil)
        ])

        let publicModel = MaintenancePlanListModel(
            propertyId: property, unitId: nil, language: .en, service: service,
            tokenProvider: { "token" }, nowProvider: { self.date("2026-12-08T12:00:00Z") }, calendar: calendar
        )
        await publicModel.load()
        XCTAssertEqual(publicModel.plans.map(\.id), ["public"])

        let allModel = MaintenancePlanListModel(
            propertyId: property, unitId: nil, includeAllUnits: true,
            language: .en, service: service,
            tokenProvider: { "token" }, nowProvider: { self.date("2026-12-08T12:00:00Z") }, calendar: calendar
        )
        await allModel.load()
        XCTAssertEqual(Set(allModel.plans.map(\.id)), ["public", "a", "b"])

        let unitModel = MaintenancePlanListModel(
            propertyId: property, unitId: unitA, includeAllUnits: true,
            language: .en, service: service,
            tokenProvider: { "token" }, nowProvider: { self.date("2026-12-08T12:00:00Z") }, calendar: calendar
        )
        await unitModel.load()
        XCTAssertEqual(unitModel.plans.map(\.id), ["a"])
    }

    // MARK: Local scheduling with a protocol fake; no UNUserNotificationCenter

    @MainActor
    func testSchedulerUsesStableIDsAndRebuildsOnlyManagedRequests() async throws {
        let center = PlanNotificationCenterFake(status: .authorized)
        center.pending = [
            MaintenancePlanLocalScheduler.identifier(propertyID: "property-1", planID: "stale"),
            MaintenancePlanLocalScheduler.identifier(propertyID: "property-2", planID: "other-property"),
            "aircnc.messages.other"
        ]
        let scheduler = MaintenancePlanLocalScheduler(propertyID: "property-1", center: center, language: "en")
        let future = makePlan(id: "future", nextDueOn: "2027-01-20", remindDaysBefore: 14)
        let paused = makePlan(id: "paused", nextDueOn: "2027-01-20", isActive: false)
        let overdue = makePlan(id: "overdue", nextDueOn: "2026-12-01")
        let invalid = makePlan(id: "invalid", nextDueOn: "2026-02-30")
        let now = date("2026-12-08T12:00:00Z")
        let report = await scheduler.synchronize(propertyId: "property-1", plans: [future, paused, overdue, invalid], now: now, calendar: calendar)

        XCTAssertEqual(report.scheduledCount, 1)
        XCTAssertEqual(report.skippedInactive, 1)
        XCTAssertEqual(report.skippedPastDue, 1)
        XCTAssertEqual(report.skippedInvalid, 1)
        XCTAssertEqual(report.cancelledCount, 1)
        XCTAssertEqual(report.pendingOtherCount, 2)
        XCTAssertEqual(center.removed.first, [MaintenancePlanLocalScheduler.identifier(propertyID: "property-1", planID: "stale")])
        let request = try XCTUnwrap(center.added.first)
        XCTAssertEqual(request.identifier, MaintenancePlanLocalScheduler.identifier(propertyID: "property-1", planID: "future"))
        XCTAssertEqual(request.planID, "future")
        XCTAssertEqual(request.fireDate, date("2027-01-06T09:00:00Z"))
    }

    @MainActor
    func testSchedulerKeepsNearestDueWhenLimitIsExhausted() async {
        let center = PlanNotificationCenterFake(status: .authorized)
        let scheduler = MaintenancePlanLocalScheduler(
            propertyID: "property-1", center: center, language: "zh-Hans", maximumPendingRequests: 2
        )
        let plans = [
            makePlan(id: "later", nextDueOn: "2027-04-01"),
            makePlan(id: "nearest", nextDueOn: "2027-01-01"),
            makePlan(id: "middle", nextDueOn: "2027-02-01")
        ]
        let now = date("2026-12-08T12:00:00Z")
        let report = await scheduler.synchronize(propertyId: "property-1", plans: plans, now: now, calendar: calendar)
        XCTAssertEqual(report.eligibleCount, 3)
        XCTAssertEqual(report.scheduledCount, 2)
        XCTAssertEqual(report.omittedByLimit, 1)
        XCTAssertEqual(Set(center.added.map(\.planID)), ["nearest", "middle"])
        XCTAssertTrue(center.added.allSatisfy { $0.body.contains("到期") })
    }

    @MainActor
    func testSchedulerRequestsAuthorizationAndDeniedCancelsWithoutAdding() async {
        let denied = PlanNotificationCenterFake(status: .notDetermined)
        denied.authorizationResult = false
        let scheduler = MaintenancePlanLocalScheduler(propertyID: "property-1", center: denied)
        let plan = makePlan(nextDueOn: "2027-01-20")
        let now = date("2026-12-08T12:00:00Z")
        let report = await scheduler.synchronize(propertyId: "property-1", plans: [plan], now: now, calendar: calendar)
        XCTAssertEqual(denied.authorizationRequests, 1)
        XCTAssertEqual(report.authorization, .denied)
        XCTAssertEqual(report.scheduledCount, 0)
        XCTAssertTrue(denied.added.isEmpty)

        let authorized = PlanNotificationCenterFake(status: .notDetermined)
        authorized.authorizationResult = true
        let grantedScheduler = MaintenancePlanLocalScheduler(propertyID: "property-1", center: authorized)
        let granted = await grantedScheduler.synchronize(propertyId: "property-1", plans: [plan], now: now, calendar: calendar)
        XCTAssertEqual(granted.authorization, .authorized)
        XCTAssertEqual(granted.scheduledCount, 1)
    }

    func testTriggerFallsBackToDueDateAndNeverSchedulesPastInstant() {
        let now = date("2026-12-08T12:00:00Z")
        // 14-day lead was December 6, but due date is still future.
        XCTAssertEqual(
            MaintenancePlanLocalScheduler.triggerDate(
                dueOn: "2026-12-20", remindDaysBefore: 14, now: now, calendar: calendar
            ),
            date("2026-12-20T09:00:00Z")
        )
        XCTAssertNil(MaintenancePlanLocalScheduler.triggerDate(
            dueOn: "2026-12-08", remindDaysBefore: 14, now: now, calendar: calendar
        ))
        XCTAssertNil(MaintenancePlanLocalScheduler.triggerDate(
            dueOn: "2026-02-30", remindDaysBefore: 1, now: now, calendar: calendar
        ))
    }

    // MARK: List state, completion and pause

    @MainActor
    func testPlanFiltersMatchDueStateAndPausedPlans() async throws {
        let overdue = makePlan(id: "overdue", nextDueOn: "2026-12-01")
        let dueSoon = makePlan(id: "soon", nextDueOn: "2026-12-20", remindDaysBefore: 14)
        let scheduled = makePlan(id: "scheduled", nextDueOn: "2027-03-01")
        let paused = makePlan(id: "paused", nextDueOn: "2026-12-01", isActive: false)
        let service = PlanDeleteService(plans: [overdue, dueSoon, scheduled, paused])
        let model = makeListModel(service: service)
        await model.load()

        XCTAssertEqual(model.visiblePlans.map(\.id), ["overdue", "soon", "scheduled", "paused"])
        model.filter = .overdue
        XCTAssertEqual(model.visiblePlans.map(\.id), ["overdue"])
        model.filter = .dueSoon
        XCTAssertEqual(model.visiblePlans.map(\.id), ["soon"])
        model.filter = .scheduled
        XCTAssertEqual(model.visiblePlans.map(\.id), ["scheduled"])
        model.filter = .inactive
        XCTAssertEqual(model.visiblePlans.map(\.id), ["paused"])
    }

    @MainActor
    func testPauseAndResumeUpdateServerBackedPlanAndSorting() async throws {
        let plan = makePlan(id: "plan-1", nextDueOn: "2026-12-01")
        let service = PlanDeleteService(plans: [plan])
        let model = makeListModel(service: service)
        await model.load()

        let didPause = await model.setActive(plan, isActive: false)
        XCTAssertTrue(didPause)
        XCTAssertEqual(service.activeUpdates, [false])
        XCTAssertFalse(model.plans.first?.isActive ?? true)
        model.filter = .overdue
        XCTAssertEqual(model.visiblePlans.map(\.id), [])
        model.filter = .inactive
        XCTAssertEqual(model.visiblePlans.map(\.id), ["plan-1"])

        let paused = try XCTUnwrap(model.plans.first)
        let didResume = await model.setActive(paused, isActive: true)
        XCTAssertTrue(didResume)
        XCTAssertEqual(service.activeUpdates, [false, true])
        XCTAssertTrue(model.plans.first?.isActive ?? false)
        XCTAssertNil(model.error)
    }

    @MainActor
    func testSaveCreatesThenUpdatesAndUpsertsSavedPlan() async throws {
        let service = PlanDeleteService(plans: [])
        let model = makeListModel(service: service)
        await model.load()
        var editor = MaintenancePlanEditorState(defaultDueOn: "2027-01-15", defaultUnitID: "unit-1")
        editor.title = "Inspect roof"

        let didCreate = await model.save(editor)
        XCTAssertTrue(didCreate)
        XCTAssertEqual(service.createdDrafts.map(\.title), ["Inspect roof"])
        let created = try XCTUnwrap(model.plans.first)
        XCTAssertEqual(created.id, "plan-new")
        XCTAssertEqual(created.nextDueOn, "2027-01-15")

        var update = MaintenancePlanEditorState(plan: created, defaultDueOn: "2027-01-15")
        update.title = "Inspect roof and gutters"
        let didUpdate = await model.save(update)
        XCTAssertTrue(didUpdate)
        XCTAssertEqual(service.updatedPlanIDs, ["plan-new"])
        XCTAssertEqual(model.plans.map(\.title), ["Inspect roof and gutters"])
        XCTAssertNil(model.error)
    }

    @MainActor
    func testCompletionAdvancesPlanAndPrependsHistory() async throws {
        let plan = makePlan(id: "plan-1", lastCompletedOn: "2026-09-01", nextDueOn: "2026-12-01")
        let previous = makeCompletion(id: "completion-old", plan: plan)
        let service = PlanDeleteService(plans: [plan], completions: [plan.id: [previous]])
        service.completionResult = MaintenancePlanCompletion(
            completionId: "completion-new", nextDueOn: "2027-03-01", duplicate: false
        )
        let model = makeListModel(service: service)
        await model.load()
        await model.loadHistory(for: plan)

        let didComplete = await model.complete(
            plan, completedOn: "2026-12-08", note: " Replaced filter ", linkedRequestId: nil
        )
        XCTAssertTrue(didComplete)
        XCTAssertEqual(service.completedDates, ["2026-12-08"])
        XCTAssertEqual(model.plans.first?.lastCompletedOn, "2026-12-08")
        XCTAssertEqual(model.plans.first?.nextDueOn, "2027-03-01")
        XCTAssertEqual(model.completionsByPlan[plan.id]?.map(\.id), ["completion-new", "completion-old"])
        XCTAssertEqual(model.completionsByPlan[plan.id]?.first?.note, "Replaced filter")
        XCTAssertNil(model.error)
    }

    // MARK: Permanent deletion

    @MainActor
    func testDeletePlanRemovesPlanAndOnlyItsCompletionHistory() async throws {
        let target = makePlan(id: "plan-delete")
        let kept = makePlan(id: "plan-kept", nextDueOn: "2027-02-15")
        let targetCompletion = makeCompletion(id: "completion-delete", plan: target)
        let keptCompletion = makeCompletion(id: "completion-kept", plan: kept)
        let service = PlanDeleteService(
            plans: [target, kept],
            completions: [target.id: [targetCompletion], kept.id: [keptCompletion]]
        )
        let model = makeListModel(service: service)
        await model.load()
        await model.loadHistory(for: target)
        await model.loadHistory(for: kept)
        service.historyError = .invalidResponse
        await model.loadHistory(for: target)
        XCTAssertNotNil(model.historyErrorsByPlan[target.id])

        let didDelete = await model.delete(target)

        XCTAssertTrue(didDelete)
        XCTAssertEqual(model.plans.map(\.id), ["plan-kept"])
        XCTAssertEqual(service.deletePlanCallIDs, ["plan-delete"])
        XCTAssertNil(model.completionsByPlan[target.id])
        XCTAssertNil(model.historyErrorsByPlan[target.id])
        XCTAssertEqual(model.completionsByPlan[kept.id], [keptCompletion])
        XCTAssertNil(model.error)
        XCTAssertFalse(model.isSaving)
    }

    @MainActor
    func testDeletePlanFailureKeepsPlanAndCompletionHistoryAndSetsError() async {
        let target = makePlan(id: "plan-delete")
        let completion = makeCompletion(id: "completion-1", plan: target)
        let service = PlanDeleteService(plans: [target], completions: [target.id: [completion]])
        let model = makeListModel(service: service)
        await model.load()
        await model.loadHistory(for: target)
        service.deleteError = .forbidden

        let didDelete = await model.delete(target)

        XCTAssertFalse(didDelete)
        XCTAssertEqual(model.plans.map(\.id), ["plan-delete"])
        XCTAssertEqual(model.completionsByPlan[target.id], [completion])
        XCTAssertEqual(service.deletePlanCallIDs, ["plan-delete"])
        XCTAssertEqual(model.error, .forbidden)
        XCTAssertFalse(model.isSaving)
    }

    @MainActor
    func testDeletePlanIgnoresSecondSubmitWhileDeleting() async throws {
        let target = makePlan(id: "plan-delete")
        let gate = PlanDeleteGate()
        let service = PlanDeleteService(plans: [target], deleteGate: gate)
        let model = makeListModel(service: service)
        await model.load()

        async let first = model.delete(target)
        await gate.waitUntilStarted()
        let second = await model.delete(target)
        XCTAssertFalse(second)
        XCTAssertEqual(service.deletePlanCallIDs, ["plan-delete"])
        await gate.release()
        let firstResult = await first

        XCTAssertTrue(firstResult)
        XCTAssertTrue(model.plans.isEmpty)
        XCTAssertFalse(model.isSaving)
    }

    @MainActor
    private func makeListModel(service: MaintenancePlanDataServicing) -> MaintenancePlanListModel {
        MaintenancePlanListModel(
            propertyId: "property-1",
            unitId: "unit-1",
            language: .en,
            service: service,
            tokenProvider: { "token" },
            nowProvider: { self.date("2026-12-08T12:00:00Z") },
            calendar: calendar
        )
    }

    private func makeCompletion(id: String, plan: MaintenancePlan) -> MaintenancePlanCompletionRecord {
        MaintenancePlanCompletionRecord(
            id: id,
            planId: plan.id,
            propertyId: plan.propertyId,
            unitId: plan.unitId,
            completedOn: "2026-12-01",
            note: "Filter replaced",
            linkedRequestId: nil,
            completedBy: nil,
            createdAt: nil
        )
    }
}

private final class PlanDeleteService: MaintenancePlanDataServicing {
    var plans: [MaintenancePlan]
    var completions: [String: [MaintenancePlanCompletionRecord]]
    var deleteError: MaintenancePlanError?
    var historyError: MaintenancePlanError?
    var completionResult: MaintenancePlanCompletion?
    private let deleteGate: PlanDeleteGate?
    private(set) var deletePlanCallIDs: [String] = []
    private(set) var activeUpdates: [Bool] = []
    private(set) var completedDates: [String] = []
    private(set) var createdDrafts: [MaintenancePlanDraft] = []
    private(set) var updatedPlanIDs: [String] = []

    init(
        plans: [MaintenancePlan],
        completions: [String: [MaintenancePlanCompletionRecord]] = [:],
        deleteGate: PlanDeleteGate? = nil
    ) {
        self.plans = plans
        self.completions = completions
        self.deleteGate = deleteGate
    }

    func listPlans(propertyId: String, unitId: String?, includeAllUnits: Bool = false, accessToken: String) async throws -> [MaintenancePlan] {
        plans.filter {
            $0.propertyId == propertyId && (includeAllUnits || $0.unitId == unitId)
        }
    }

    func createPlan(_ draft: MaintenancePlanDraft, accessToken: String) async throws -> MaintenancePlan {
        createdDrafts.append(draft)
        return MaintenancePlan(
            id: "plan-new", propertyId: draft.propertyId, unitId: draft.unitId, assetId: draft.assetId,
            title: draft.title, description: draft.description, category: draft.category.rawValue,
            intervalValue: draft.intervalValue, intervalUnit: draft.intervalUnit,
            lastCompletedOn: nil, nextDueOn: draft.nextDueOn,
            remindDaysBefore: draft.remindDaysBefore, isActive: draft.isActive
        )
    }

    func updatePlan(_ plan: MaintenancePlan, update: MaintenancePlanUpdate, accessToken: String) async throws -> MaintenancePlan {
        updatedPlanIDs.append(plan.id)
        let updated = MaintenancePlan(
            id: plan.id, propertyId: plan.propertyId, unitId: plan.unitId, assetId: update.assetId,
            title: update.title, description: update.description, category: update.category,
            intervalValue: update.intervalValue,
            intervalUnit: MaintenanceIntervalUnit(rawValue: update.intervalUnit) ?? plan.intervalUnit,
            lastCompletedOn: plan.lastCompletedOn, nextDueOn: update.nextDueOn,
            remindDaysBefore: update.remindDaysBefore, isActive: update.isActive
        )
        if let index = plans.firstIndex(where: { $0.id == plan.id }) { plans[index] = updated }
        return updated
    }

    func setPlanActive(_ plan: MaintenancePlan, isActive: Bool, accessToken: String) async throws -> MaintenancePlan {
        activeUpdates.append(isActive)
        let updated = MaintenancePlan(
            id: plan.id, propertyId: plan.propertyId, unitId: plan.unitId, assetId: plan.assetId,
            title: plan.title, description: plan.description, category: plan.category,
            intervalValue: plan.intervalValue, intervalUnit: plan.intervalUnit,
            lastCompletedOn: plan.lastCompletedOn, nextDueOn: plan.nextDueOn,
            remindDaysBefore: plan.remindDaysBefore, isActive: isActive
        )
        if let index = plans.firstIndex(where: { $0.id == plan.id }) { plans[index] = updated }
        return updated
    }

    func deletePlan(_ plan: MaintenancePlan, accessToken: String) async throws {
        deletePlanCallIDs.append(plan.id)
        if let deleteGate { await deleteGate.waitForRelease() }
        if let deleteError { throw deleteError }
        plans.removeAll { $0.id == plan.id }
    }

    func listCompletions(plan: MaintenancePlan, accessToken: String) async throws -> [MaintenancePlanCompletionRecord] {
        if let historyError { throw historyError }
        return completions[plan.id] ?? []
    }

    func completePlan(
        _ plan: MaintenancePlan,
        completedOn: String,
        note: String,
        linkedRequestId: String?,
        accessToken: String
    ) async throws -> MaintenancePlanCompletion {
        completedDates.append(completedOn)
        guard let completionResult else { throw MaintenancePlanError.invalidInput }
        return completionResult
    }
}

private actor PlanDeleteGate {
    private var didStart = false
    private var started: CheckedContinuation<Void, Never>?
    private var released = false
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func waitUntilStarted() async {
        if didStart { return }
        await withCheckedContinuation { started = $0 }
    }

    func markStarted() {
        didStart = true
        started?.resume()
        started = nil
    }

    func waitForRelease() async {
        markStarted()
        guard !released else { return }
        await withCheckedContinuation { releaseContinuation = $0 }
    }

    func release() {
        released = true
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

@MainActor
private final class PlanNotificationCenterFake: MaintenancePlanNotificationCentering {
    var status: MaintenanceNotificationAuthorization
    var authorizationResult = true
    var authorizationRequests = 0
    var pending: [String] = []
    var added: [MaintenancePlanNotificationRequest] = []
    var removed: [[String]] = []

    init(status: MaintenanceNotificationAuthorization) {
        self.status = status
    }

    func authorizationStatus() async -> MaintenanceNotificationAuthorization { status }

    func requestAuthorization() async throws -> Bool {
        authorizationRequests += 1
        status = authorizationResult ? .authorized : .denied
        return authorizationResult
    }

    func allPendingIdentifiers() async -> [String] { pending }

    func add(_ request: MaintenancePlanNotificationRequest) async throws {
        added.append(request)
        pending.append(request.identifier)
    }

    func removePendingIdentifiers(_ identifiers: [String]) async {
        removed.append(identifiers)
        pending.removeAll { identifiers.contains($0) }
    }
}
