import XCTest
@testable import Aircnc

final class MaintenancePlanScheduleTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(_ value: String) -> Date {
        MaintenancePlanSchedule.day(value, calendar: calendar)!
    }

    private func string(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    func testMonthAndYearEndBoundariesMatchServer() {
        XCTAssertEqual(string(MaintenancePlanSchedule.nextDue(from: date("2026-01-31"), value: 1, unit: .month, calendar: calendar)!), "2026-02-28")
        XCTAssertEqual(string(MaintenancePlanSchedule.nextDue(from: date("2024-02-29"), value: 1, unit: .year, calendar: calendar)!), "2025-02-28")
        XCTAssertEqual(string(MaintenancePlanSchedule.nextDue(from: date("2026-12-08"), value: 2, unit: .week, calendar: calendar)!), "2026-12-22")
        XCTAssertNil(MaintenancePlanSchedule.nextDue(from: date("2026-01-01"), value: 0, unit: .month, calendar: calendar))
    }

    func testDueStatesUseCalendarDaysAndReminderWindow() {
        let now = date("2026-12-08")
        XCTAssertEqual(MaintenancePlanSchedule.dueState(nextDueOn: "2026-12-01", remindDaysBefore: 3, isActive: true, now: now, calendar: calendar), .overdue(days: 7))
        XCTAssertEqual(MaintenancePlanSchedule.dueState(nextDueOn: "2026-12-20", remindDaysBefore: 14, isActive: true, now: now, calendar: calendar), .dueSoon(days: 12))
        XCTAssertEqual(MaintenancePlanSchedule.dueState(nextDueOn: "2027-01-20", remindDaysBefore: 14, isActive: true, now: now, calendar: calendar), .scheduled(days: 43))
        XCTAssertEqual(MaintenancePlanSchedule.dueState(nextDueOn: "2026-12-01", remindDaysBefore: 3, isActive: false, now: now, calendar: calendar), .inactive)
        XCTAssertEqual(MaintenancePlanSchedule.dueState(nextDueOn: "not-a-date", remindDaysBefore: 3, isActive: true, now: now, calendar: calendar), .inactive)
    }

    func testPlanDecodesWithoutOptionalAssetOrCompletion() throws {
        let json = """
        {"id":"p1","property_id":"pr1","unit_id":"u1","asset_id":null,"title":"Roof","description":"","category":"roof","interval_value":1,"interval_unit":"year","last_completed_on":null,"next_due_on":"2027-01-01","remind_days_before":30,"is_active":true}
        """
        let plan = try JSONDecoder().decode(MaintenancePlan.self, from: Data(json.utf8))
        XCTAssertNil(plan.assetId)
        XCTAssertEqual(plan.intervalUnit, .year)
    }
}
