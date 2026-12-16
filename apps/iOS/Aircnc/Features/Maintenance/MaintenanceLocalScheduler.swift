import Foundation
import UserNotifications

enum MaintenanceNotificationAuthorization: String, Equatable {
    case notDetermined
    case denied
    case authorized
    case provisional
    case ephemeral
    case unknown

    var canSchedule: Bool {
        switch self {
        case .authorized, .provisional, .ephemeral: true
        case .notDetermined, .denied, .unknown: false
        }
    }
}

struct MaintenancePlanNotificationRequest: Equatable {
    let identifier: String
    let planID: String
    let title: String
    let body: String
    let fireDate: Date
}

/// Small seam used by tests. Implementations must not prompt for permission
/// merely because pending requests are inspected or removed.
@MainActor
protocol MaintenancePlanNotificationCentering: AnyObject {
    func authorizationStatus() async -> MaintenanceNotificationAuthorization
    func requestAuthorization() async throws -> Bool
    func allPendingIdentifiers() async -> [String]
    func add(_ request: MaintenancePlanNotificationRequest) async throws
    func removePendingIdentifiers(_ identifiers: [String]) async
}

@MainActor
protocol MaintenancePlanLocalScheduling: AnyObject {
    func synchronize(
        propertyId: String,
        plans: [MaintenancePlan],
        now: Date,
        calendar: Calendar
    ) async -> MaintenancePlanScheduleReport

    func cancelAllPlanNotifications() async
}

struct MaintenancePlanScheduleReport: Equatable {
    var authorization: MaintenanceNotificationAuthorization
    var eligibleCount: Int = 0
    var scheduledCount: Int = 0
    var skippedPastDue: Int = 0
    var skippedInactive: Int = 0
    var skippedInvalid: Int = 0
    var omittedByLimit: Int = 0
    var failedCount: Int = 0
    var cancelledCount: Int = 0
    var pendingOtherCount: Int = 0
    var limit: Int = MaintenancePlanLocalScheduler.systemPendingRequestLimit

    static let notRequested = MaintenancePlanScheduleReport(authorization: .notDetermined)
}

/// Rebuilds only this feature's pending requests. Identifiers are stable per
/// plan, so repeated synchronization never duplicates reminders.
@MainActor
final class MaintenancePlanLocalScheduler: MaintenancePlanLocalScheduling {
    nonisolated static let identifierPrefix = "aircnc.maintenance-plan.reminder."
    private let propertyID: String
    /// UNUserNotificationCenter's documented ceiling is 64 pending requests
    /// per app. We account for requests owned by other app features and by
    /// other properties; only the current property's IDs are rebuilt.
    nonisolated static let systemPendingRequestLimit = 64
    nonisolated static let reminderHour = 9

    private let center: MaintenancePlanNotificationCentering
    private let language: String
    private let maximumPendingRequests: Int

    init(
        propertyID: String,
        center: MaintenancePlanNotificationCentering,
        language: String = "en",
        maximumPendingRequests: Int = MaintenancePlanLocalScheduler.systemPendingRequestLimit
    ) {
        self.propertyID = propertyID
        self.center = center
        self.language = language
        self.maximumPendingRequests = max(0, min(64, maximumPendingRequests))
    }

    nonisolated static func identifier(propertyID: String, planID: String) -> String {
        identifierPrefix + propertyID + "." + planID
    }

    nonisolated static func isPlanIdentifier(_ identifier: String) -> Bool {
        identifier.hasPrefix(identifierPrefix)
    }

    private func isCurrentPropertyIdentifier(_ identifier: String) -> Bool {
        identifier.hasPrefix(Self.identifierPrefix + propertyID + ".")
    }

    /// Returns nil for inactive, invalid, past-due, or already-elapsed trigger
    /// dates. If the nominal lead date has passed but the due date itself is
    /// still in the future, the due-date reminder is retained.
    nonisolated static func triggerDate(
        dueOn: String,
        remindDaysBefore: Int,
        now: Date,
        calendar: Calendar
    ) -> Date? {
        guard (0...365).contains(remindDaysBefore),
              let due = localDay(dueOn, calendar: calendar) else { return nil }
        let lead = calendar.date(byAdding: .day, value: -remindDaysBefore, to: due) ?? due
        if lead > now { return lead }
        return due > now ? due : nil
    }

    nonisolated static func localDay(_ value: String, calendar: Calendar) -> Date? {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              value.count == 10 else { return nil }
        let calendar = calendar
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = reminderHour
        components.minute = 0
        components.second = 0
        guard let date = calendar.date(from: components) else { return nil }
        // Date-from-components can normalize 2026-02-30 to March. Reject it.
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return date
    }

    func synchronize(
        propertyId: String,
        plans: [MaintenancePlan],
        now: Date = Date(),
        calendar: Calendar = .current
    ) async -> MaintenancePlanScheduleReport {
        guard propertyId == propertyID else {
            return MaintenancePlanScheduleReport(authorization: .unknown)
        }
        var status = await center.authorizationStatus()
        if status == .notDetermined {
            let granted = (try? await center.requestAuthorization()) ?? false
            status = granted ? .authorized : .denied
        }

        let pending = await center.allPendingIdentifiers()
        let managed = pending.filter(isCurrentPropertyIdentifier)
        let otherCount = pending.filter { !isCurrentPropertyIdentifier($0) }.count
        if !managed.isEmpty { await center.removePendingIdentifiers(managed) }

        var report = MaintenancePlanScheduleReport(
            authorization: status,
            cancelledCount: managed.count,
            pendingOtherCount: otherCount,
            limit: maximumPendingRequests
        )
        guard status.canSchedule else { return report }

        var candidates: [(plan: MaintenancePlan, fireDate: Date)] = []
        for plan in plans {
            guard plan.propertyId == propertyID else {
                report.skippedInvalid += 1
                continue
            }
            guard plan.isActive else {
                report.skippedInactive += 1
                continue
            }
            guard MaintenancePlanDate.isValid(plan.nextDueOn) else {
                report.skippedInvalid += 1
                continue
            }
            let days = MaintenancePlanDate.days(
                from: MaintenancePlanDate.today(now: now, calendar: calendar),
                to: plan.nextDueOn
            )
            guard let days else {
                report.skippedInvalid += 1
                continue
            }
            guard days >= 0 else {
                report.skippedPastDue += 1
                continue
            }
            guard let fireDate = Self.triggerDate(
                dueOn: plan.nextDueOn,
                remindDaysBefore: plan.remindDaysBefore,
                now: now,
                calendar: calendar
            ) else {
                report.skippedPastDue += 1
                continue
            }
            candidates.append((plan, fireDate))
        }

        // ISO dates sort chronologically. The nearest obligations get the
        // limited slots, independent of the API's initial result order.
        candidates.sort { lhs, rhs in
            if lhs.plan.nextDueOn != rhs.plan.nextDueOn {
                return lhs.plan.nextDueOn < rhs.plan.nextDueOn
            }
            if lhs.fireDate != rhs.fireDate { return lhs.fireDate < rhs.fireDate }
            return lhs.plan.id < rhs.plan.id
        }
        report.eligibleCount = candidates.count

        let available = max(0, maximumPendingRequests - otherCount)
        let selected = Array(candidates.prefix(available))
        report.omittedByLimit = max(0, candidates.count - selected.count)

        for item in selected {
            let content = Self.content(for: item.plan, language: language)
            let request = MaintenancePlanNotificationRequest(
                identifier: Self.identifier(propertyID: propertyID, planID: item.plan.id),
                planID: item.plan.id,
                title: content.title,
                body: content.body,
                fireDate: item.fireDate
            )
            do {
                try await center.add(request)
                report.scheduledCount += 1
            } catch {
                report.failedCount += 1
            }
        }
        return report
    }

    func cancelAllPlanNotifications() async {
        let pending = await center.allPendingIdentifiers()
        let managed = pending.filter(Self.isPlanIdentifier)
        guard !managed.isEmpty else { return }
        await center.removePendingIdentifiers(managed)
    }

    private static func content(for plan: MaintenancePlan, language: String) -> (title: String, body: String) {
        if language.hasPrefix("zh") {
            return (plan.title, "保养计划将在 \(plan.nextDueOn) 到期，请安排检查或维修。")
        }
        return (plan.title, "Preventive maintenance is due on \(plan.nextDueOn). Plan the next visit.")
    }
}

/// Maps the abstract requests to UNUserNotificationCenter. No authorization
/// request occurs until `synchronize` sees `.notDetermined`.
@MainActor
final class UNMaintenancePlanNotificationCenter: MaintenancePlanNotificationCentering {
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func authorizationStatus() async -> MaintenanceNotificationAuthorization {
        await withCheckedContinuation { continuation in
            center.getNotificationSettings { settings in
                let status: MaintenanceNotificationAuthorization
                switch settings.authorizationStatus {
                case .notDetermined: status = .notDetermined
                case .denied: status = .denied
                case .authorized: status = .authorized
                case .provisional: status = .provisional
                case .ephemeral: status = .ephemeral
                @unknown default: status = .unknown
                }
                continuation.resume(returning: status)
            }
        }
    }

    func requestAuthorization() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound])
    }

    func allPendingIdentifiers() async -> [String] {
        await withCheckedContinuation { continuation in
            center.getPendingNotificationRequests { requests in
                continuation.resume(returning: requests.map(\.identifier))
            }
        }
    }

    func add(_ request: MaintenancePlanNotificationRequest) async throws {
        let content = UNMutableNotificationContent()
        content.title = request.title
        content.body = request.body
        content.sound = .default

        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: request.fireDate
        )
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(
            identifier: request.identifier,
            content: content,
            trigger: trigger
        )
        try await center.add(request)
    }

    func removePendingIdentifiers(_ identifiers: [String]) async {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }
}
