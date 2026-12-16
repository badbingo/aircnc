import Foundation

enum MaintenanceIntervalUnit: String, Codable, CaseIterable, Identifiable {
    case day, week, month, year
    var id: String { rawValue }
}

struct MaintenancePlan: Codable, Equatable, Identifiable {
    let id: String
    let propertyId: String
    let unitId: String?
    let assetId: String?
    let title: String
    let description: String
    let category: String
    let intervalValue: Int
    let intervalUnit: MaintenanceIntervalUnit
    let lastCompletedOn: String?
    let nextDueOn: String
    let remindDaysBefore: Int
    let isActive: Bool

    enum CodingKeys: String, CodingKey {
        case id, title, description, category
        case propertyId = "property_id"
        case unitId = "unit_id"
        case assetId = "asset_id"
        case intervalValue = "interval_value"
        case intervalUnit = "interval_unit"
        case lastCompletedOn = "last_completed_on"
        case nextDueOn = "next_due_on"
        case remindDaysBefore = "remind_days_before"
        case isActive = "is_active"
    }
}

struct MaintenancePlanCompletion: Codable, Equatable {
    let completionId: String
    let nextDueOn: String
    let duplicate: Bool

    enum CodingKeys: String, CodingKey {
        case completionId = "completion_id"
        case nextDueOn = "next_due_on"
        case duplicate
    }
}

enum MaintenancePlanSchedule {
    static func nextDue(
        from date: Date,
        value: Int,
        unit: MaintenanceIntervalUnit,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> Date? {
        guard (1...120).contains(value) else { return nil }
        var calendar = calendar
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        switch unit {
        case .day:
            return calendar.date(byAdding: .day, value: value, to: date)
        case .week:
            return calendar.date(byAdding: .day, value: value * 7, to: date)
        case .month:
            guard let target = calendar.date(byAdding: .month, value: value, to: date) else { return nil }
            let sourceDay = calendar.component(.day, from: date)
            let lastDay = calendar.range(of: .day, in: .month, for: target)?.count ?? sourceDay
            if sourceDay > lastDay {
                var components = calendar.dateComponents([.year, .month], from: target)
                components.day = lastDay
                return calendar.date(from: components)
            }
            return target
        case .year:
            return calendar.date(byAdding: .year, value: value, to: date)
        }
    }

    static func dueState(
        nextDueOn: String,
        remindDaysBefore: Int,
        isActive: Bool,
        now: Date = Date(),
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> DueState {
        guard isActive, let due = day(nextDueOn, calendar: calendar) else { return .inactive }
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: today, to: due).day ?? 0
        if days < 0 { return .overdue(days: -days) }
        if days <= remindDaysBefore { return .dueSoon(days: days) }
        return .scheduled(days: days)
    }

    static func day(_ value: String, calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: value) else { return nil }
        return calendar.startOfDay(for: date)
    }

    enum DueState: Equatable {
        case overdue(days: Int)
        case dueSoon(days: Int)
        case scheduled(days: Int)
        case inactive
    }
}
