import Foundation
import Combine

struct MaintenancePlanAssetOption: Equatable, Identifiable {
    let id: String
    let unitId: String?
    let title: String

    init(id: String, unitId: String?, title: String) {
        self.id = id
        self.unitId = unitId
        self.title = title
    }

    /// Only assets already loaded by the property workspace are offered.
    init?(asset: PropertyAssetRecord, language: AppLanguage) {
        guard !asset.id.isEmpty else { return nil }
        let parts = [asset.brand, asset.model]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let category = MaintenancePlanCategory(rawValue: asset.category)
        let categoryTitle = MaintenancePlanCopy.category(category ?? .other, language: language)
        self.init(
            id: asset.id,
            unitId: asset.unitId,
            title: parts.isEmpty ? categoryTitle : parts.joined(separator: " · ")
        )
    }
}

struct MaintenancePlanUnitOption: Equatable, Identifiable {
    let id: String
    let propertyId: String
    let name: String
}

struct MaintenancePlanEditorState: Equatable, Identifiable {
    let id = UUID()
    var planID: String?
    var unitID: String?
    var title: String
    var description: String
    var category: MaintenancePlanCategory
    var intervalValue: Int
    var intervalUnit: MaintenanceIntervalUnit
    var nextDueOn: String
    var remindDaysBefore: Int
    var isActive: Bool
    var assetID: String?

    init(plan: MaintenancePlan? = nil, defaultDueOn: String, defaultUnitID: String? = nil) {
        planID = plan?.id
        unitID = (plan?.unitId ?? defaultUnitID)?.nilIfEmpty
        title = plan?.title ?? ""
        description = plan?.description ?? ""
        category = plan.flatMap { MaintenancePlanCategory(rawValue: $0.category) } ?? .other
        intervalValue = plan?.intervalValue ?? 6
        intervalUnit = plan?.intervalUnit ?? .month
        nextDueOn = plan?.nextDueOn ?? defaultDueOn
        remindDaysBefore = plan?.remindDaysBefore ?? 14
        isActive = plan?.isActive ?? true
        assetID = plan?.assetId
    }

    var isEditing: Bool { planID != nil }

    func draft(propertyId: String) -> MaintenancePlanDraft {
        MaintenancePlanDraft(
            propertyId: propertyId,
            unitId: unitID,
            assetId: assetID,
            title: title,
            description: description,
            category: category,
            intervalValue: intervalValue,
            intervalUnit: intervalUnit,
            nextDueOn: nextDueOn,
            remindDaysBefore: remindDaysBefore,
            isActive: isActive
        )
    }

    func update(for plan: MaintenancePlan) -> MaintenancePlanUpdate {
        MaintenancePlanUpdate(
            assetId: assetID,
            title: title,
            description: description,
            category: category,
            intervalValue: intervalValue,
            intervalUnit: intervalUnit,
            nextDueOn: nextDueOn,
            remindDaysBefore: remindDaysBefore,
            isActive: isActive
        )
    }
}

struct MaintenancePlanCompletionState: Equatable, Identifiable {
    let plan: MaintenancePlan
    var completedOn: String
    var note: String
    var linkedRequestId: String?
    var id: String { plan.id }
}

enum MaintenancePlanFilter: String, CaseIterable, Identifiable {
    case all
    case overdue
    case dueSoon
    case scheduled
    case inactive

    var id: String { rawValue }
}

@MainActor
final class MaintenancePlanListModel: ObservableObject {
    @Published private(set) var plans: [MaintenancePlan] = []
    @Published private(set) var completionsByPlan: [String: [MaintenancePlanCompletionRecord]] = [:]
    @Published private(set) var historyErrorsByPlan: [String: MaintenancePlanError] = [:]
    @Published private(set) var loadingHistoryPlanID: String?
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published private(set) var hasLoadedOnce = false
    @Published var error: MaintenancePlanError?
    @Published var notice: String?
    @Published var filter: MaintenancePlanFilter = .all
    @Published var language: AppLanguage

    let propertyId: String
    let unitId: String?
    let includeAllUnits: Bool
    private let service: MaintenancePlanDataServicing
    private let tokenProvider: () async throws -> String
    private let scheduler: MaintenancePlanLocalScheduling?
    private let nowProvider: () -> Date
    private let calendar: Calendar
    private var generation = UUID()

    init(
        propertyId: String,
        unitId: String? = nil,
        includeAllUnits: Bool = false,
        language: AppLanguage = .en,
        service: MaintenancePlanDataServicing,
        tokenProvider: @escaping () async throws -> String,
        scheduler: MaintenancePlanLocalScheduling? = nil,
        nowProvider: @escaping () -> Date = Date.init,
        calendar: Calendar = .current
    ) {
        let normalizedUnitID = unitId?.nilIfEmpty
        self.propertyId = propertyId
        self.unitId = normalizedUnitID
        self.includeAllUnits = includeAllUnits && normalizedUnitID == nil
        self.language = language
        self.service = service
        self.tokenProvider = tokenProvider
        self.scheduler = scheduler
        self.nowProvider = nowProvider
        self.calendar = calendar
    }

    var visiblePlans: [MaintenancePlan] {
        let filtered: [MaintenancePlan]
        switch filter {
        case .all: filtered = plans
        case .overdue: filtered = plans.filter { dueState($0) == .overdue(days: overdueDays($0) ?? 0) }
        case .dueSoon:
            filtered = plans.filter {
                if case .dueSoon = dueState($0) { return true }
                return false
            }
        case .scheduled:
            filtered = plans.filter {
                if case .scheduled = dueState($0) { return true }
                return false
            }
        case .inactive: filtered = plans.filter { !$0.isActive }
        }
        return filtered.sorted { lhs, rhs in
            Self.sort(lhs: lhs, rhs: rhs, now: nowProvider(), calendar: calendar)
        }
    }

    var overdueCount: Int {
        plans.filter { if case .overdue = dueState($0) { return true }; return false }.count
    }

    var dueSoonCount: Int {
        plans.filter { if case .dueSoon = dueState($0) { return true }; return false }.count
    }

    func dueState(_ plan: MaintenancePlan) -> MaintenancePlanSchedule.DueState {
        MaintenancePlanDate.dueState(
            nextDueOn: plan.nextDueOn,
            remindDaysBefore: plan.remindDaysBefore,
            isActive: plan.isActive,
            now: nowProvider(),
            calendar: calendar
        )
    }

    func dueDays(_ plan: MaintenancePlan) -> Int? {
        MaintenancePlanDate.days(
            from: MaintenancePlanDate.today(now: nowProvider(), calendar: calendar),
            to: plan.nextDueOn
        )
    }

    private func overdueDays(_ plan: MaintenancePlan) -> Int? {
        guard let days = dueDays(plan), days < 0 else { return nil }
        return -days
    }

    func load() async {
        let current = UUID()
        generation = current
        if plans.isEmpty { isLoading = true }
        error = nil
        defer { if generation == current { isLoading = false } }
        guard SupabaseAPIClient.isSafeIdentifier(propertyId),
              unitId == nil || SupabaseAPIClient.isSafeIdentifier(unitId ?? "") else {
            error = .invalidScope
            hasLoadedOnce = true
            return
        }
        do {
            let token = try await tokenProvider()
            let rows = try await service.listPlans(
                propertyId: propertyId,
                unitId: unitId,
                includeAllUnits: includeAllUnits,
                accessToken: token
            )
            guard generation == current else { return }
            plans = rows.sorted { Self.sort(lhs: $0, rhs: $1, now: nowProvider(), calendar: calendar) }
            hasLoadedOnce = true
            await synchronizeNotifications()
        } catch is CancellationError {
            return
        } catch {
            guard generation == current,
                  (error as? AircncError)?.kind != .cancelled else { return }
            self.error = MaintenancePlanError(error)
        }
    }

    func refresh() async { await load() }

    @discardableResult
    func save(_ state: MaintenancePlanEditorState) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        error = nil
        defer { isSaving = false }
        do {
            let token = try await tokenProvider()
            let saved: MaintenancePlan
            if let planID = state.planID, let existing = plans.first(where: { $0.id == planID }) {
                saved = try await service.updatePlan(existing, update: state.update(for: existing), accessToken: token)
            } else {
                saved = try await service.createPlan(state.draft(propertyId: propertyId), accessToken: token)
            }
            upsert(saved)
            await synchronizeNotifications()
            return true
        } catch {
            self.error = MaintenancePlanError(error)
            return false
        }
    }

    @discardableResult
    func setActive(_ plan: MaintenancePlan, isActive: Bool) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        error = nil
        defer { isSaving = false }
        do {
            let token = try await tokenProvider()
            let updated = try await service.setPlanActive(plan, isActive: isActive, accessToken: token)
            upsert(updated)
            await synchronizeNotifications()
            return true
        } catch {
            self.error = MaintenancePlanError(error)
            return false
        }
    }

    @discardableResult
    func delete(_ plan: MaintenancePlan) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        error = nil
        defer { isSaving = false }
        do {
            let token = try await tokenProvider()
            try await service.deletePlan(plan, accessToken: token)
            plans.removeAll { $0.id == plan.id }
            completionsByPlan.removeValue(forKey: plan.id)
            historyErrorsByPlan.removeValue(forKey: plan.id)
            NotificationCenter.default.post(name: .propertyServiceDataDidChange, object: nil)
            await synchronizeNotifications()
            return true
        } catch {
            self.error = MaintenancePlanError(error)
            return false
        }
    }

    @discardableResult
    func complete(_ plan: MaintenancePlan, completedOn: String, note: String, linkedRequestId: String?) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        error = nil
        defer { isSaving = false }
        do {
            let trimmed = try MaintenancePlanCompletionInput.validate(
                plan: plan, completedOn: completedOn, note: note
            )
            let token = try await tokenProvider()
            let result = try await service.completePlan(
                plan,
                completedOn: completedOn,
                note: trimmed,
                linkedRequestId: linkedRequestId,
                accessToken: token
            )
            guard let updated = plan.applyingCompletion(result, completedOn: completedOn) else {
                throw MaintenancePlanError.invalidResponse
            }
            upsert(updated)
            var history = completionsByPlan[plan.id] ?? []
            if !result.duplicate {
                history.insert(
                    MaintenancePlanCompletionRecord(
                        id: result.completionId,
                        planId: plan.id,
                        propertyId: plan.propertyId,
                        unitId: plan.unitId,
                        completedOn: completedOn,
                        note: trimmed,
                        linkedRequestId: linkedRequestId,
                        completedBy: nil,
                        createdAt: nil
                    ),
                    at: 0
                )
            }
            completionsByPlan[plan.id] = history
            let activeLanguage = language
            notice = result.duplicate
                ? MaintenancePlanCopy.completionDuplicate(language: activeLanguage)
                : MaintenancePlanCopy.completionSaved(nextDue: result.nextDueOn, language: activeLanguage)
            await synchronizeNotifications()
            return true
        } catch {
            self.error = MaintenancePlanError(error)
            return false
        }
    }

    func loadHistory(for plan: MaintenancePlan) async {
        loadingHistoryPlanID = plan.id
        historyErrorsByPlan[plan.id] = nil
        defer {
            if loadingHistoryPlanID == plan.id { loadingHistoryPlanID = nil }
        }
        do {
            let token = try await tokenProvider()
            let rows = try await service.listCompletions(plan: plan, accessToken: token)
            completionsByPlan[plan.id] = rows
        } catch is CancellationError {
            return
        } catch {
            guard (error as? AircncError)?.kind != .cancelled else { return }
            historyErrorsByPlan[plan.id] = MaintenancePlanError(error)
        }
    }

    func clearError() { error = nil }
    func clearNotice() { notice = nil }

    func synchronizeNotifications() async {
        guard let scheduler else { return }
        let activeLanguage = language
        let report = await scheduler.synchronize(
            propertyId: propertyId,
            plans: plans,
            now: nowProvider(),
            calendar: calendar
        )
        if report.omittedByLimit > 0 {
            notice = MaintenancePlanCopy.notificationLimit(omitted: report.omittedByLimit, language: activeLanguage)
        } else if report.failedCount > 0 {
            notice = MaintenancePlanCopy.notificationFailed(language: activeLanguage)
        } else if !report.authorization.canSchedule && report.authorization != .notDetermined {
            notice = MaintenancePlanCopy.notificationDenied(language: activeLanguage)
        }
    }

    private func upsert(_ plan: MaintenancePlan) {
        if let index = plans.firstIndex(where: { $0.id == plan.id }) {
            plans[index] = plan
        } else {
            plans.append(plan)
        }
        plans.sort { Self.sort(lhs: $0, rhs: $1, now: nowProvider(), calendar: calendar) }
    }

    private static func sort(
        lhs: MaintenancePlan,
        rhs: MaintenancePlan,
        now: Date,
        calendar: Calendar
    ) -> Bool {
        if lhs.isActive != rhs.isActive { return lhs.isActive && !rhs.isActive }
        if lhs.nextDueOn != rhs.nextDueOn { return lhs.nextDueOn < rhs.nextDueOn }
        return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
    }
}

// MARK: - Bilingual local copy

enum MaintenancePlanCopy {
    static func text(_ key: Key, language: AppLanguage) -> String {
        switch language {
        case .zhHans: return key.zh
        case .en: return key.en
        }
    }

    static func category(_ category: MaintenancePlanCategory, language: AppLanguage) -> String {
        switch language {
        case .zhHans:
            switch category {
            case .paint: "油漆"
            case .roof: "屋顶"
            case .waterHeater: "热水器"
            case .hvac: "暖通空调"
            case .smokeDetector: "烟雾报警器"
            case .plumbing: "管道"
            case .electrical: "电路"
            case .appliance: "家电"
            case .pest: "防虫"
            case .landscaping: "园艺"
            case .other: "其他"
            }
        case .en:
            switch category {
            case .paint: "Paint"
            case .roof: "Roof"
            case .waterHeater: "Water heater"
            case .hvac: "HVAC"
            case .smokeDetector: "Smoke detector"
            case .plumbing: "Plumbing"
            case .electrical: "Electrical"
            case .appliance: "Appliance"
            case .pest: "Pest control"
            case .landscaping: "Landscaping"
            case .other: "Other"
            }
        }
    }

    static func interval(_ value: Int, unit: MaintenanceIntervalUnit, language: AppLanguage) -> String {
        switch language {
        case .zhHans:
            let unitText = switch unit {
            case .day: "天"
            case .week: "周"
            case .month: "个月"
            case .year: "年"
            }
            return "每 \(value) \(unitText)"
        case .en:
            let unitText = switch unit {
            case .day: value == 1 ? "day" : "days"
            case .week: value == 1 ? "week" : "weeks"
            case .month: value == 1 ? "month" : "months"
            case .year: value == 1 ? "year" : "years"
            }
            return "Every \(value) \(unitText)"
        }
    }

    static func dueState(_ state: MaintenancePlanSchedule.DueState, language: AppLanguage) -> String {
        switch state {
        case .overdue(let days):
            return language == .zhHans ? "逾期 \(days) 天" : "\(days)d overdue"
        case .dueSoon(let days):
            if days == 0 { return language == .zhHans ? "今天到期" : "Due today" }
            return language == .zhHans ? "\(days) 天后到期" : "Due in \(days)d"
        case .scheduled(let days):
            return language == .zhHans ? "\(days) 天后到期" : "In \(days)d"
        case .inactive:
            return language == .zhHans ? "已停用" : "Paused"
        }
    }

    static func error(_ error: MaintenancePlanError, language: AppLanguage) -> String {
        let key: Key
        switch error {
        case .configuration: key = .errorConfiguration
        case .network: key = .errorNetwork
        case .unauthorized: key = .errorUnauthorized
        case .forbidden: key = .errorForbidden
        case .notFound: key = .errorNotFound
        case .invalidScope: key = .errorScope
        case .invalidResponse: key = .errorResponse
        case .invalidInput: key = .errorInput
        case .titleRequired: key = .errorTitle
        case .invalidDate: key = .errorDate
        case .completionBeforeLatest: key = .errorCompletionOrder
        case .noteTooLong: key = .errorNoteLength
        case .invalidInterval: key = .errorInterval
        case .invalidReminder: key = .errorReminder
        case .conflict: key = .errorConflict
        case .rateLimited: key = .errorRateLimit
        case .server: key = .errorServer
        }
        return text(key, language: language)
    }

    static func completionSaved(nextDue: String, language: AppLanguage) -> String {
        language == .zhHans ? "已完成，下次到期日 \(nextDue)" : "Completion saved. Next due \(nextDue)."
    }

    static func completionDuplicate(language: AppLanguage) -> String {
        language == .zhHans ? "该完成日期已有记录，未重复推进周期。" : "This completion date was already recorded; the cycle was not advanced twice."
    }

    static func notificationLimit(omitted: Int, language: AppLanguage) -> String {
        language == .zhHans
            ? "系统通知名额有限，仅保留最近到期的提醒；另有 \(omitted) 个计划未安排通知。"
            : "Notification limit reached. Only the nearest due plans were scheduled; \(omitted) more were omitted."
    }

    static func notificationFailed(language: AppLanguage) -> String {
        language == .zhHans ? "部分本地提醒未能添加，请稍后重试。" : "Some local reminders could not be added. Try again later."
    }

    static func notificationDenied(language: AppLanguage) -> String {
        language == .zhHans ? "通知权限已关闭，计划仍会在应用内显示。" : "Notifications are off. Your plans remain visible in the app."
    }

    enum Key {
        case title, subtitle, newPlan, editPlan, emptyTitle, emptyBody, loading
        case dueOn, lastCompleted, recurrence, reminder, category, details, asset, noAsset
        case unit, allUnits, active, paused, completed, complete, completionHistory, noHistory
        case completionDate, completionNote, linkedRequest, save, saving, cancel, close, retry
        case pause, resume, pauseConfirm, resumeConfirm, deleteUnavailable
        case filterAll, filterOverdue, filterSoon, filterScheduled, filterPaused
        case overdueSection, soonSection, laterSection, pausedSection
        case errorConfiguration, errorNetwork, errorUnauthorized, errorForbidden, errorNotFound
        case errorScope, errorResponse, errorInput, errorTitle, errorDate, errorCompletionOrder
        case errorNoteLength, errorInterval, errorReminder, errorConflict, errorRateLimit, errorServer
        case historyTitle, nextDueAfterCompletion, localOnly, permissionReason

        var zh: String {
            switch self {
            case .title: "保养计划"
            case .subtitle: "周期性维护与完成记录；仅房东可管理"
            case .newPlan: "新建计划"
            case .editPlan: "编辑计划"
            case .emptyTitle: "还没有保养计划"
            case .emptyBody: "为房屋、设备建立定期检查计划，到期前会在本机提醒。"
            case .loading: "正在加载计划…"
            case .dueOn: "下次到期"
            case .lastCompleted: "上次完成"
            case .recurrence: "重复周期"
            case .reminder: "提前提醒"
            case .category: "类别"
            case .details: "说明"
            case .asset: "关联设备"
            case .noAsset: "不关联设备"
            case .unit: "单元"
            case .allUnits: "全部单元"
            case .active: "启用"
            case .paused: "停用"
            case .completed: "完成保养"
            case .complete: "确认完成"
            case .completionHistory: "完成历史"
            case .noHistory: "尚无完成记录"
            case .completionDate: "完成日期"
            case .completionNote: "完成备注"
            case .linkedRequest: "关联维修单（可选）"
            case .save: "保存"
            case .saving: "保存中…"
            case .cancel: "取消"
            case .close: "关闭"
            case .retry: "重试"
            case .pause: "停用计划"
            case .resume: "重新启用"
            case .pauseConfirm: "停用后不再安排本地提醒，历史记录会保留。"
            case .resumeConfirm: "将按原到期日重新启用并安排提醒。"
            case .deleteUnavailable: "计划不支持删除；可停用并保留历史。"
            case .filterAll: "全部"
            case .filterOverdue: "逾期"
            case .filterSoon: "即将到期"
            case .filterScheduled: "正常"
            case .filterPaused: "停用"
            case .overdueSection: "已逾期"
            case .soonSection: "即将到期"
            case .laterSection: "后续计划"
            case .pausedSection: "已停用"
            case .errorConfiguration: "服务配置不可用，请稍后重试。"
            case .errorNetwork: "网络异常，请检查连接后重试。"
            case .errorUnauthorized: "登录已失效，请重新登录。"
            case .errorForbidden: "你没有管理该房产保养计划的权限。"
            case .errorNotFound: "计划不存在或已不可访问。"
            case .errorScope: "房产、单元或设备的关联范围无效。"
            case .errorResponse: "服务器返回了无法识别的数据。"
            case .errorInput: "输入内容无效，请检查后重试。"
            case .errorTitle: "请输入 1–160 个字符的计划标题。"
            case .errorDate: "请输入有效的 YYYY-MM-DD 日期。"
            case .errorCompletionOrder: "完成日期不能早于最近一次完成日期。"
            case .errorNoteLength: "备注不能超过 4000 个字符。"
            case .errorInterval: "周期间隔必须为 1–120。"
            case .errorReminder: "提前提醒天数必须为 0–365。"
            case .errorConflict: "计划已在其他设备更新，请刷新后重试。"
            case .errorRateLimit: "操作过于频繁，请稍后再试。"
            case .errorServer: "服务暂时不可用，请稍后重试。"
            case .historyTitle: "完成记录"
            case .nextDueAfterCompletion: "保存后由服务器计算下一次到期日。"
            case .localOnly: "提醒仅保存在本机；不会发送远程推送。"
            case .permissionReason: "允许通知后，我们会在计划到期前提醒你。"
            }
        }

        var en: String {
            switch self {
            case .title: "Maintenance plans"
            case .subtitle: "Recurring upkeep and completion history for owners"
            case .newPlan: "New plan"
            case .editPlan: "Edit plan"
            case .emptyTitle: "No maintenance plans yet"
            case .emptyBody: "Create recurring checks for a unit or asset and get local reminders before due dates."
            case .loading: "Loading plans…"
            case .dueOn: "Next due"
            case .lastCompleted: "Last completed"
            case .recurrence: "Repeats"
            case .reminder: "Remind"
            case .category: "Category"
            case .details: "Details"
            case .asset: "Asset"
            case .noAsset: "No linked asset"
            case .unit: "Unit"
            case .allUnits: "All units"
            case .active: "Active"
            case .paused: "Paused"
            case .completed: "Complete maintenance"
            case .complete: "Mark complete"
            case .completionHistory: "Completion history"
            case .noHistory: "No completions yet"
            case .completionDate: "Completion date"
            case .completionNote: "Completion note"
            case .linkedRequest: "Linked request (optional)"
            case .save: "Save"
            case .saving: "Saving…"
            case .cancel: "Cancel"
            case .close: "Close"
            case .retry: "Retry"
            case .pause: "Pause plan"
            case .resume: "Resume plan"
            case .pauseConfirm: "Local reminders stop. Completion history is preserved."
            case .resumeConfirm: "Re-enable this plan and schedule reminders for its current due date."
            case .deleteUnavailable: "Plans cannot be deleted. Pause one to retain its history."
            case .filterAll: "All"
            case .filterOverdue: "Overdue"
            case .filterSoon: "Due soon"
            case .filterScheduled: "Scheduled"
            case .filterPaused: "Paused"
            case .overdueSection: "Overdue"
            case .soonSection: "Due soon"
            case .laterSection: "Upcoming"
            case .pausedSection: "Paused"
            case .errorConfiguration: "Service configuration is unavailable. Try again later."
            case .errorNetwork: "Network error. Check your connection and retry."
            case .errorUnauthorized: "Your session expired. Please sign in again."
            case .errorForbidden: "You cannot manage maintenance plans for this property."
            case .errorNotFound: "This plan no longer exists or is not accessible."
            case .errorScope: "The property, unit, or asset association is outside your access."
            case .errorResponse: "The server returned an unrecognized response."
            case .errorInput: "Some input is invalid. Review it and try again."
            case .errorTitle: "Enter a title between 1 and 160 characters."
            case .errorDate: "Enter a valid YYYY-MM-DD date."
            case .errorCompletionOrder: "Completion date cannot precede the latest completion."
            case .errorNoteLength: "Note must be 4,000 characters or fewer."
            case .errorInterval: "Interval must be between 1 and 120."
            case .errorReminder: "Reminder lead time must be between 0 and 365 days."
            case .errorConflict: "The plan changed on another device. Refresh and retry."
            case .errorRateLimit: "Too many attempts. Try again shortly."
            case .errorServer: "The service is temporarily unavailable. Try again later."
            case .historyTitle: "Completion history"
            case .nextDueAfterCompletion: "The next due date is calculated by the server after saving."
            case .localOnly: "Reminders stay on this device; no remote push is sent."
            case .permissionReason: "Allow notifications to receive reminders before maintenance is due."
            }
        }
    }
}
