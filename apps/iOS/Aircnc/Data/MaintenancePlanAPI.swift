import Foundation

// MARK: - Contract

/// Owner-side preventive maintenance plans. The migration grants direct
/// table access guarded by `authz.can_manage_unit(unit_id)`; there are no CRUD
/// RPCs. Completion is the sole workflow RPC because it inserts history and
/// advances the plan atomically.
protocol MaintenancePlanDataServicing {
    func listPlans(propertyId: String, unitId: String?, includeAllUnits: Bool, accessToken: String) async throws -> [MaintenancePlan]
    func listPlans(propertyId: String, unitId: String?, accessToken: String) async throws -> [MaintenancePlan]
    func createPlan(_ draft: MaintenancePlanDraft, accessToken: String) async throws -> MaintenancePlan
    func updatePlan(_ plan: MaintenancePlan, update: MaintenancePlanUpdate, accessToken: String) async throws -> MaintenancePlan
    func setPlanActive(_ plan: MaintenancePlan, isActive: Bool, accessToken: String) async throws -> MaintenancePlan
    func deletePlan(_ plan: MaintenancePlan, accessToken: String) async throws
    func listCompletions(plan: MaintenancePlan, accessToken: String) async throws -> [MaintenancePlanCompletionRecord]
    func completePlan(
        _ plan: MaintenancePlan,
        completedOn: String,
        note: String,
        linkedRequestId: String?,
        accessToken: String
    ) async throws -> MaintenancePlanCompletion
}

enum MaintenancePlanCategory: String, CaseIterable, Codable, Identifiable {
    case paint
    case roof
    case waterHeater = "water_heater"
    case hvac
    case smokeDetector = "smoke_detector"
    case plumbing
    case electrical
    case appliance
    case pest
    case landscaping
    case other

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .paint: "paintbrush.fill"
        case .roof: "house.lodge.fill"
        case .waterHeater: "thermometer.medium"
        case .hvac: "fan.fill"
        case .smokeDetector: "smoke.fill"
        case .plumbing: "wrench.adjustable.fill"
        case .electrical: "bolt.fill"
        case .appliance: "washer.fill"
        case .pest: "ladybug.fill"
        case .landscaping: "leaf.fill"
        case .other: "calendar.badge.clock"
        }
    }
}

struct MaintenancePlanDraft: Equatable {
    var propertyId: String
    var unitId: String?
    var assetId: String?
    var title: String
    var description: String
    var category: MaintenancePlanCategory
    var intervalValue: Int
    var intervalUnit: MaintenanceIntervalUnit
    var nextDueOn: String
    var remindDaysBefore: Int
    var isActive: Bool

    init(
        propertyId: String,
        unitId: String?,
        assetId: String? = nil,
        title: String,
        description: String = "",
        category: MaintenancePlanCategory = .other,
        intervalValue: Int = 6,
        intervalUnit: MaintenanceIntervalUnit = .month,
        nextDueOn: String,
        remindDaysBefore: Int = 14,
        isActive: Bool = true
    ) {
        self.propertyId = propertyId
        self.unitId = unitId
        self.assetId = assetId
        self.title = title
        self.description = description
        self.category = category
        self.intervalValue = intervalValue
        self.intervalUnit = intervalUnit
        self.nextDueOn = nextDueOn
        self.remindDaysBefore = remindDaysBefore
        self.isActive = isActive
    }

    func validated() throws -> Self {
        let normalizedUnitId = unitId?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        guard SupabaseAPIClient.isSafeIdentifier(propertyId),
              normalizedUnitId == nil || SupabaseAPIClient.isSafeIdentifier(normalizedUnitId ?? ""),
              assetId == nil || SupabaseAPIClient.isSafeIdentifier(assetId ?? "") else {
            throw MaintenancePlanError.invalidScope
        }
        var copy = self
        copy.unitId = normalizedUnitId
        copy.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...160).contains(copy.title.count) else { throw MaintenancePlanError.titleRequired }
        guard copy.description.count <= 4_000 else { throw MaintenancePlanError.noteTooLong }
        guard (1...120).contains(intervalValue) else { throw MaintenancePlanError.invalidInterval }
        guard (0...365).contains(remindDaysBefore) else { throw MaintenancePlanError.invalidReminder }
        guard MaintenancePlanDate.isValid(nextDueOn) else { throw MaintenancePlanError.invalidDate }
        return copy
    }
}

/// Full editable values for the edit form. `assetId = nil` explicitly clears
/// the association; all other fields are always written together.
struct MaintenancePlanUpdate: Equatable, Encodable {
    var assetId: String?
    var title: String
    var description: String
    var category: String
    var intervalValue: Int
    var intervalUnit: String
    var nextDueOn: String
    var remindDaysBefore: Int
    var isActive: Bool

    init(
        assetId: String?,
        title: String,
        description: String,
        category: MaintenancePlanCategory,
        intervalValue: Int,
        intervalUnit: MaintenanceIntervalUnit,
        nextDueOn: String,
        remindDaysBefore: Int,
        isActive: Bool
    ) {
        self.assetId = assetId
        self.title = title
        self.description = description
        self.category = category.rawValue
        self.intervalValue = intervalValue
        self.intervalUnit = intervalUnit.rawValue
        self.nextDueOn = nextDueOn
        self.remindDaysBefore = remindDaysBefore
        self.isActive = isActive
    }

    init(plan: MaintenancePlan) {
        assetId = plan.assetId
        title = plan.title
        description = plan.description
        category = plan.category
        intervalValue = plan.intervalValue
        intervalUnit = plan.intervalUnit.rawValue
        nextDueOn = plan.nextDueOn
        remindDaysBefore = plan.remindDaysBefore
        isActive = plan.isActive
    }

    func validated(for plan: MaintenancePlan) throws -> Self {
        var copy = self
        copy.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...160).contains(copy.title.count) else { throw MaintenancePlanError.titleRequired }
        guard copy.description.count <= 4_000 else { throw MaintenancePlanError.noteTooLong }
        guard MaintenancePlanCategory(rawValue: category) != nil else {
            throw MaintenancePlanError.invalidInput
        }
        guard MaintenanceIntervalUnit(rawValue: intervalUnit) != nil,
              (1...120).contains(intervalValue) else { throw MaintenancePlanError.invalidInterval }
        guard (0...365).contains(remindDaysBefore) else { throw MaintenancePlanError.invalidReminder }
        guard MaintenancePlanDate.isValid(nextDueOn) else { throw MaintenancePlanError.invalidDate }
        if let assetId {
            guard SupabaseAPIClient.isSafeIdentifier(assetId) else {
                throw MaintenancePlanError.invalidScope
            }
        }
        _ = plan
        return copy
    }

    enum CodingKeys: String, CodingKey {
        case title, description, category
        case assetId = "asset_id"
        case intervalValue = "interval_value"
        case intervalUnit = "interval_unit"
        case nextDueOn = "next_due_on"
        case remindDaysBefore = "remind_days_before"
        case isActive = "is_active"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(assetId, forKey: .assetId)
        // nil must clear asset_id rather than mean "leave unchanged".
        if assetId == nil { try c.encodeNil(forKey: .assetId) }
        try c.encode(title, forKey: .title)
        try c.encode(description, forKey: .description)
        try c.encode(category, forKey: .category)
        try c.encode(intervalValue, forKey: .intervalValue)
        try c.encode(intervalUnit, forKey: .intervalUnit)
        try c.encode(nextDueOn, forKey: .nextDueOn)
        try c.encode(remindDaysBefore, forKey: .remindDaysBefore)
        try c.encode(isActive, forKey: .isActive)
    }
}

struct MaintenancePlanCompletionRecord: Codable, Equatable, Identifiable {
    let id: String
    let planId: String
    let propertyId: String
    let unitId: String?
    let completedOn: String
    let note: String
    let linkedRequestId: String?
    let completedBy: String?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, note
        case planId = "plan_id"
        case propertyId = "property_id"
        case unitId = "unit_id"
        case completedOn = "completed_on"
        case linkedRequestId = "linked_request_id"
        case completedBy = "completed_by"
        case createdAt = "created_at"
    }

    init(
        id: String,
        planId: String,
        propertyId: String,
        unitId: String?,
        completedOn: String,
        note: String,
        linkedRequestId: String?,
        completedBy: String?,
        createdAt: String?
    ) {
        self.id = id
        self.planId = planId
        self.propertyId = propertyId
        self.unitId = unitId
        self.completedOn = completedOn
        self.note = note
        self.linkedRequestId = linkedRequestId
        self.completedBy = completedBy
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        planId = try c.decode(String.self, forKey: .planId)
        propertyId = try c.decode(String.self, forKey: .propertyId)
        unitId = try c.decode(String.self, forKey: .unitId)
        completedOn = try c.decode(String.self, forKey: .completedOn)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        linkedRequestId = try c.decodeIfPresent(String.self, forKey: .linkedRequestId)
        completedBy = try c.decodeIfPresent(String.self, forKey: .completedBy)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
    }
}

enum MaintenancePlanError: Error, Equatable {
    case configuration
    case network
    case unauthorized
    case forbidden
    case notFound
    case invalidScope
    case invalidResponse
    case invalidInput
    case titleRequired
    case invalidDate
    case completionBeforeLatest
    case noteTooLong
    case invalidInterval
    case invalidReminder
    case conflict
    case rateLimited
    case server

    init(_ error: Error) {
        if let plan = error as? MaintenancePlanError {
            self = plan
            return
        }
        if error is DecodingError {
            self = .invalidResponse
            return
        }
        guard let aircnc = error as? AircncError else {
            self = .server
            return
        }
        let detail = aircnc.detail?.lowercased() ?? ""
        if detail.contains("completion predates") {
            self = .completionBeforeLatest
        } else if detail.contains("property/unit mismatch")
                    || detail.contains("asset scope mismatch")
                    || detail.contains("completion scope mismatch")
                    || detail.contains("linked maintenance request scope mismatch") {
            self = .invalidScope
        } else if detail.contains("invalid maintenance completion")
                    || detail.contains("invalid maintenance recurrence")
                    || detail.contains("invalid maintenance interval unit")
                    || detail.contains("maintenance_plans_title_length")
                    || detail.contains("maintenance_plans_description_length")
                    || detail.contains("maintenance_plans_interval_valid")
                    || detail.contains("maintenance_plans_interval_unit")
                    || detail.contains("maintenance_plans_remind_valid")
                    || detail.contains("maintenance_plans_category_valid") {
            self = .invalidInput
        } else if detail.contains("duplicate key") || detail.contains("23505") {
            self = .conflict
        } else if detail.contains("maintenance plan not found") {
            self = .notFound
        } else if detail.contains("rate limit") || detail.contains("too many") {
            self = .rateLimited
        } else {
            switch aircnc.kind {
            case .configuration: self = .configuration
            case .network: self = .network
            case .invalidCredentials, .missingSession: self = .unauthorized
            case .forbidden: self = .forbidden
            case .rateLimited: self = .rateLimited
            case .cancelled: self = .network
            default: self = .server
            }
        }
    }
}

// MARK: - Strict calendar-date validation

enum MaintenancePlanDate {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = utc
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()

    static func isValid(_ value: String) -> Bool {
        guard value.count == 10,
              let date = formatter.date(from: value) else { return false }
        return formatter.string(from: date) == value
    }

    static func date(_ value: String) -> Date? {
        guard isValid(value) else { return nil }
        return formatter.date(from: value)
    }

    /// DatePicker renders in the user's time zone. Noon keeps a nominal date
    /// from appearing as the previous day in negative UTC offsets.
    static func localDate(_ value: String, calendar: Calendar = .current) -> Date? {
        guard let utc = date(value) else { return nil }
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: utc)
        var local = DateComponents()
        local.year = parts.year
        local.month = parts.month
        local.day = parts.day
        local.hour = 12
        local.minute = 0
        local.second = 0
        return calendar.date(from: local)
    }

    static func endOfToday(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: now)
        return calendar.date(
            byAdding: DateComponents(day: 1, second: -1), to: start
        ) ?? now
    }

    static func string(from date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    static func today(now: Date = Date(), calendar: Calendar = .current) -> String {
        string(from: now, calendar: calendar)
    }

    /// Calendar-day distance from the user's local today to a stored date.
    /// Both strings are treated as nominal dates so UTC parsing cannot shift
    /// the day for negative UTC offsets.
    static func days(from start: String, to end: String) -> Int? {
        guard let startDate = date(start), let endDate = date(end) else { return nil }
        return utc.dateComponents([.day], from: startDate, to: endDate).day
    }

    static func dueState(
        nextDueOn: String,
        remindDaysBefore: Int,
        isActive: Bool,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> MaintenancePlanSchedule.DueState {
        guard isActive, isValid(nextDueOn) else { return .inactive }
        let today = self.today(now: now, calendar: calendar)
        guard let days = days(from: today, to: nextDueOn) else { return .inactive }
        if days < 0 { return .overdue(days: -days) }
        if days <= remindDaysBefore { return .dueSoon(days: days) }
        return .scheduled(days: days)
    }
}

// MARK: - Completion workflow logic

enum MaintenancePlanCompletionInput {
    static func validate(plan: MaintenancePlan, completedOn: String, note: String) throws -> String {
        guard MaintenancePlanDate.isValid(completedOn) else { throw MaintenancePlanError.invalidDate }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 4_000 else { throw MaintenancePlanError.noteTooLong }
        if let last = plan.lastCompletedOn {
            guard MaintenancePlanDate.isValid(last) else { throw MaintenancePlanError.invalidResponse }
            let order = completedOn.compare(last)
            guard order != .orderedAscending else { throw MaintenancePlanError.completionBeforeLatest }
        }
        return trimmed
    }
}

extension MaintenancePlan {
    /// Applies the server response without recalculating recurrence locally.
    /// A duplicate completion must leave `last_completed_on` untouched and use
    /// the already-advanced `next_due_on` returned by the transaction.
    func applyingCompletion(_ result: MaintenancePlanCompletion, completedOn: String) -> MaintenancePlan? {
        guard !result.completionId.isEmpty,
              MaintenancePlanDate.isValid(result.nextDueOn) else { return nil }
        return MaintenancePlan(
            id: id,
            propertyId: propertyId,
            unitId: unitId,
            assetId: assetId,
            title: title,
            description: description,
            category: category,
            intervalValue: intervalValue,
            intervalUnit: intervalUnit,
            lastCompletedOn: result.duplicate ? lastCompletedOn : completedOn,
            nextDueOn: result.nextDueOn,
            remindDaysBefore: remindDaysBefore,
            isActive: result.duplicate ? isActive : true
        )
    }
}

// MARK: - Supabase implementation

private struct MaintenancePlanCreateBody: Encodable {
    let propertyId: String
    let unitId: String?
    let assetId: String?
    let title: String
    let description: String
    let category: String
    let intervalValue: Int
    let intervalUnit: String
    let nextDueOn: String
    let remindDaysBefore: Int
    let isActive: Bool

    enum CodingKeys: String, CodingKey {
        case title, description, category
        case propertyId = "property_id"
        case unitId = "unit_id"
        case assetId = "asset_id"
        case intervalValue = "interval_value"
        case intervalUnit = "interval_unit"
        case nextDueOn = "next_due_on"
        case remindDaysBefore = "remind_days_before"
        case isActive = "is_active"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(propertyId, forKey: .propertyId)
        try c.encode(unitId, forKey: .unitId)
        try c.encode(assetId, forKey: .assetId)
        try c.encode(title, forKey: .title)
        try c.encode(description, forKey: .description)
        try c.encode(category, forKey: .category)
        try c.encode(intervalValue, forKey: .intervalValue)
        try c.encode(intervalUnit, forKey: .intervalUnit)
        try c.encode(nextDueOn, forKey: .nextDueOn)
        try c.encode(remindDaysBefore, forKey: .remindDaysBefore)
        try c.encode(isActive, forKey: .isActive)
    }
}

private struct MaintenancePlanActiveBody: Encodable {
    let isActive: Bool
    enum CodingKeys: String, CodingKey { case isActive = "is_active" }
}

private struct MaintenancePlanCompleteRPC: Encodable {
    let planId: String
    let completedOn: String
    let note: String
    let linkedRequestId: String?

    enum CodingKeys: String, CodingKey {
        case planId = "p_plan_id"
        case completedOn = "p_completed_on"
        case note = "p_note"
        case linkedRequestId = "p_linked_request_id"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(planId, forKey: .planId)
        try c.encode(completedOn, forKey: .completedOn)
        try c.encode(note, forKey: .note)
        try c.encode(linkedRequestId, forKey: .linkedRequestId)
    }
}

extension MaintenancePlanDataServicing {
    func listPlans(propertyId: String, unitId: String?, accessToken: String) async throws -> [MaintenancePlan] {
        try await listPlans(propertyId: propertyId, unitId: unitId, includeAllUnits: false, accessToken: accessToken)
    }
}

extension SupabaseAPIClient: MaintenancePlanDataServicing {
    func listPlans(propertyId: String, unitId: String?, includeAllUnits: Bool = false, accessToken: String) async throws -> [MaintenancePlan] {
        guard Self.isSafeIdentifier(propertyId),
              unitId == nil || Self.isSafeIdentifier(unitId ?? "") else {
            throw MaintenancePlanError.invalidScope
        }
        var query = [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "property_id", value: "eq.\(propertyId)"),
            URLQueryItem(name: "order", value: "next_due_on.asc,created_at.asc")
        ]
        if let unitId {
            query.append(URLQueryItem(name: "unit_id", value: "eq.\(unitId)"))
        } else if !includeAllUnits {
            query.append(URLQueryItem(name: "unit_id", value: "is.null"))
        }
        do {
            let data = try await send(
                path: "rest/v1/maintenance_plans",
                query: query,
                method: "GET",
                body: Optional<EmptyRequest>.none,
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
            let rows = try JSONDecoder().decode([MaintenancePlan].self, from: data)
            guard rows.allSatisfy({ plan in
                plan.propertyId == propertyId &&
                (includeAllUnits || plan.unitId == unitId)
            }) else { throw MaintenancePlanError.invalidResponse }
            return rows
        } catch {
            throw MaintenancePlanError(error)
        }
    }

    func createPlan(_ draft: MaintenancePlanDraft, accessToken: String) async throws -> MaintenancePlan {
        let value = try draft.validated()
        let body = MaintenancePlanCreateBody(
            propertyId: value.propertyId,
            unitId: value.unitId,
            assetId: value.assetId,
            title: value.title,
            description: value.description,
            category: value.category.rawValue,
            intervalValue: value.intervalValue,
            intervalUnit: value.intervalUnit.rawValue,
            nextDueOn: value.nextDueOn,
            remindDaysBefore: value.remindDaysBefore,
            isActive: value.isActive
        )
        do {
            let data = try await send(
                path: "rest/v1/maintenance_plans",
                method: "POST",
                prefer: "return=representation",
                body: body,
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
            let plan = try decodeSinglePlan(data)
            guard plan.propertyId == value.propertyId, plan.unitId == value.unitId else {
                throw MaintenancePlanError.invalidResponse
            }
            return plan
        } catch {
            throw MaintenancePlanError(error)
        }
    }

    func updatePlan(_ plan: MaintenancePlan, update: MaintenancePlanUpdate, accessToken: String) async throws -> MaintenancePlan {
        let value = try update.validated(for: plan)
        do {
            let data = try await send(
                path: "rest/v1/maintenance_plans",
                query: planScopeQuery(plan),
                method: "PATCH",
                prefer: "return=representation",
                body: value,
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
            let updated = try decodeSinglePlan(data)
            guard updated.id == plan.id,
                  updated.propertyId == plan.propertyId,
                  updated.unitId == plan.unitId else {
                throw MaintenancePlanError.invalidResponse
            }
            return updated
        } catch {
            throw MaintenancePlanError(error)
        }
    }

    func setPlanActive(_ plan: MaintenancePlan, isActive: Bool, accessToken: String) async throws -> MaintenancePlan {
        do {
            let data = try await send(
                path: "rest/v1/maintenance_plans",
                query: planScopeQuery(plan),
                method: "PATCH",
                prefer: "return=representation",
                body: MaintenancePlanActiveBody(isActive: isActive),
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
            let updated = try decodeSinglePlan(data)
            guard updated.id == plan.id, updated.isActive == isActive else {
                throw MaintenancePlanError.invalidResponse
            }
            return updated
        } catch {
            throw MaintenancePlanError(error)
        }
    }

    func deletePlan(_ plan: MaintenancePlan, accessToken: String) async throws {
        do {
            let data = try await send(
                path: "rest/v1/maintenance_plans",
                query: planScopeQuery(plan),
                method: "DELETE",
                prefer: "return=representation",
                body: Optional<EmptyRequest>.none,
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
            let rows = try JSONDecoder().decode([MaintenancePlan].self, from: data)
            guard rows.count == 1, rows[0].id == plan.id,
                  rows[0].propertyId == plan.propertyId,
                  rows[0].unitId == plan.unitId else {
                throw MaintenancePlanError.invalidResponse
            }
        } catch {
            throw MaintenancePlanError(error)
        }
    }

    func listCompletions(plan: MaintenancePlan, accessToken: String) async throws -> [MaintenancePlanCompletionRecord] {
        do {
            let data = try await send(
                path: "rest/v1/maintenance_plan_completions",
                query: [
                    URLQueryItem(name: "plan_id", value: "eq.\(plan.id)"),
                    URLQueryItem(name: "property_id", value: "eq.\(plan.propertyId)"),
                    Self.unitScopeQuery(plan.unitId),
                    URLQueryItem(name: "select", value: "*"),
                    URLQueryItem(name: "order", value: "completed_on.desc,created_at.desc")
                ],
                method: "GET",
                body: Optional<EmptyRequest>.none,
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
            let rows = try JSONDecoder().decode([MaintenancePlanCompletionRecord].self, from: data)
            guard rows.allSatisfy({
                $0.planId == plan.id && $0.propertyId == plan.propertyId && $0.unitId == plan.unitId
            }) else { throw MaintenancePlanError.invalidResponse }
            return rows
        } catch {
            throw MaintenancePlanError(error)
        }
    }

    func completePlan(
        _ plan: MaintenancePlan,
        completedOn: String,
        note: String,
        linkedRequestId: String?,
        accessToken: String
    ) async throws -> MaintenancePlanCompletion {
        let trimmed = try MaintenancePlanCompletionInput.validate(
            plan: plan, completedOn: completedOn, note: note
        )
        if let linkedRequestId {
            guard Self.isSafeIdentifier(linkedRequestId) else { throw MaintenancePlanError.invalidScope }
        }
        let body = MaintenancePlanCompleteRPC(
            planId: plan.id,
            completedOn: completedOn,
            note: trimmed,
            linkedRequestId: linkedRequestId
        )
        do {
            let data = try await send(
                path: "rest/v1/rpc/complete_maintenance_plan",
                method: "POST",
                body: body,
                accessToken: accessToken,
                expectedStatuses: Set(200...299)
            )
            let result: MaintenancePlanCompletion
            if let object = try? JSONDecoder().decode(MaintenancePlanCompletion.self, from: data) {
                result = object
            } else if let rows = try? JSONDecoder().decode([MaintenancePlanCompletion].self, from: data),
                      let first = rows.first {
                result = first
            } else {
                throw MaintenancePlanError.invalidResponse
            }
            guard !result.completionId.isEmpty,
                  MaintenancePlanDate.isValid(result.nextDueOn) else {
                throw MaintenancePlanError.invalidResponse
            }
            return result
        } catch {
            throw MaintenancePlanError(error)
        }
    }

    private func planScopeQuery(_ plan: MaintenancePlan) -> [URLQueryItem] {
        [
            URLQueryItem(name: "id", value: "eq.\(plan.id)"),
            URLQueryItem(name: "property_id", value: "eq.\(plan.propertyId)"),
            Self.unitScopeQuery(plan.unitId)
        ]
    }

    private static func unitScopeQuery(_ unitId: String?) -> URLQueryItem {
        URLQueryItem(name: "unit_id", value: unitId.map { "eq.\($0)" } ?? "is.null")
    }

    private func decodeSinglePlan(_ data: Data) throws -> MaintenancePlan {
        let decoder = JSONDecoder()
        if let rows = try? decoder.decode([MaintenancePlan].self, from: data), let first = rows.first {
            guard rows.count == 1 else { throw MaintenancePlanError.invalidResponse }
            return first
        }
        if let plan = try? decoder.decode(MaintenancePlan.self, from: data) { return plan }
        throw MaintenancePlanError.invalidResponse
    }
}
