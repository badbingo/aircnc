import SwiftUI

/// Standalone owner maintenance-plan surface. It deliberately takes all
/// dependencies as values and never reads AppModel, so the parent can mount it
/// from the existing property/maintenance navigation when ready.
struct MaintenancePlansView: View {
    @StateObject private var model: MaintenancePlanListModel
    private let language: AppLanguage
    private let units: [MaintenancePlanUnitOption]
    private let assets: [MaintenancePlanAssetOption]
    private let assetOptionsLoader: (() async throws -> [MaintenancePlanAssetOption])?
    @State private var loadedAssets: [MaintenancePlanAssetOption] = []
    private let onDone: (() -> Void)?

    @State private var editor: MaintenancePlanEditorState?
    @State private var completion: MaintenancePlanCompletionState?
    @State private var historyPlan: MaintenancePlan?
    @State private var confirmation: PlanConfirmation?
    @State private var planPendingDeletion: MaintenancePlan?
    @Environment(\.dismiss) private var dismiss

    init(
        propertyId: String,
        unitId: String? = nil,
        includeAllUnits: Bool = false,
        units: [MaintenancePlanUnitOption] = [],
        assets: [MaintenancePlanAssetOption] = [],
        assetOptionsLoader: (() async throws -> [MaintenancePlanAssetOption])? = nil,
        language: AppLanguage = .en,
        service: MaintenancePlanDataServicing,
        tokenProvider: @escaping () async throws -> String,
        scheduler: MaintenancePlanLocalScheduling? = nil,
        onDone: (() -> Void)? = nil
    ) {
        self.language = language
        self.units = units
        self.assets = assets
        self.assetOptionsLoader = assetOptionsLoader
        self.onDone = onDone
        _model = StateObject(wrappedValue: MaintenancePlanListModel(
            propertyId: propertyId,
            unitId: unitId,
            includeAllUnits: includeAllUnits,
            language: language,
            service: service,
            tokenProvider: tokenProvider,
            scheduler: scheduler
        ))
    }

    private func copy(_ key: MaintenancePlanCopy.Key) -> String {
        MaintenancePlanCopy.text(key, language: language)
    }

    private var allAssetOptions: [MaintenancePlanAssetOption] {
        var result = assets
        for option in loadedAssets where !result.contains(where: { $0.id == option.id }) {
            result.append(option)
        }
        return result
    }

    private func loadAssetOptions() async {
        guard let assetOptionsLoader else { return }
        loadedAssets = (try? await assetOptionsLoader()) ?? []
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                header
                filterBar

                if model.isLoading && !model.hasLoadedOnce {
                    loadingPanel
                } else if model.hasLoadedOnce && model.visiblePlans.isEmpty && model.error == nil {
                    emptyPanel
                }

                if let error = model.error {
                    errorPanel(error)
                }
                if let notice = model.notice {
                    noticePanel(notice)
                }

                ForEach(model.visiblePlans) { plan in
                    planCard(plan)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("maintenance-plans.scroll")
        .background(Color.hpCanvas)
        .navigationTitle(copy(.title))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(onDone == nil)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if let onDone {
                    Button(MaintenancePlanCopy.text(.close, language: language), action: onDone)
                        .frame(minWidth: 44, minHeight: 44)
                } else {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(HPServiceToolbarIconButtonStyle())
                    .accessibilityLabel(Text(CopyTable.text(.commonBack, language: language)))
                    .accessibilityIdentifier("maintenance-plans.back")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editor = MaintenancePlanEditorState(
                        defaultDueOn: defaultDueDate(),
                        defaultUnitID: model.unitId
                    )
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(HPServiceToolbarIconButtonStyle())
                .disabled(model.isSaving || !canCreate)
                .accessibilityLabel(Text(copy(.newPlan)))
                .accessibilityIdentifier("maintenance-plans.new")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await model.refresh() } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(HPServiceToolbarIconButtonStyle())
                .accessibilityLabel(Text(CopyTable.text(.commonRefresh, language: language)))
                .accessibilityIdentifier("maintenance-plans.refresh")
            }
        }
        .task {
            await model.load()
            await loadAssetOptions()
        }
        .refreshable {
            await model.refresh()
            await loadAssetOptions()
        }
        .sheet(item: $editor) { state in
            MaintenancePlanEditorView(
                state: state,
                language: language,
                propertyId: model.propertyId,
                units: units,
                assets: allAssetOptions,
                fixedUnitId: model.unitId,
                isSaving: model.isSaving,
                onCancel: { editor = nil },
                onSave: { value in
                    Task {
                        if await model.save(value) { editor = nil }
                    }
                }
            )
        }
        .sheet(item: $completion) { state in
            MaintenancePlanCompletionView(
                state: state,
                language: language,
                isSaving: model.isSaving,
                onCancel: { completion = nil },
                onSave: { date, note, requestID in
                    Task {
                        if await model.complete(
                            state.plan,
                            completedOn: date,
                            note: note,
                            linkedRequestId: requestID
                        ) { completion = nil }
                    }
                }
            )
        }
        .sheet(item: $historyPlan) { plan in
            MaintenancePlanHistoryView(
                plan: plan,
                language: language,
                records: model.completionsByPlan[plan.id] ?? [],
                error: model.historyErrorsByPlan[plan.id],
                isLoading: model.loadingHistoryPlanID == plan.id,
                onClose: { historyPlan = nil },
                onRetry: { Task { await model.loadHistory(for: plan) } }
            )
            .task { await model.loadHistory(for: plan) }
        }
        .confirmationDialog(
            confirmation?.title ?? "",
            isPresented: Binding(
                get: { confirmation != nil },
                set: { if !$0 { confirmation = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let value = confirmation {
                Button(value.confirmTitle, role: value.isActiveChange ? .destructive : .none) {
                    let plan = value.plan
                    let active = !plan.isActive
                    confirmation = nil
                    Task { await model.setActive(plan, isActive: active) }
                }
                Button(MaintenancePlanCopy.text(.cancel, language: language), role: .cancel) {
                    confirmation = nil
                }
            }
        } message: {
            Text(confirmation?.message ?? "")
        }
        .alert(
            CopyTable.text(.commonDelete, language: language),
            isPresented: Binding(
                get: { planPendingDeletion != nil },
                set: { if !$0 { planPendingDeletion = nil } }
            )
        ) {
            Button(CopyTable.text(.commonDelete, language: language), role: .destructive) {
                guard let plan = planPendingDeletion else { return }
                planPendingDeletion = nil
                Task { await model.delete(plan) }
            }
            Button(CopyTable.text(.commonCancel, language: language), role: .cancel) { planPendingDeletion = nil }
        } message: {
            Text(CopyTable.text(.maintenancePlansDeleteConfirm, language: language))
        }
        .accessibilityIdentifier("maintenance-plans.list")
    }

    private var canCreate: Bool {
        model.unitId != nil || units.contains { $0.propertyId == model.propertyId }
    }

    private var header: some View {
        HPServicePageIntro(
            icon: "calendar.badge.checkmark",
            title: copy(.title),
            subtitle: copy(.subtitle),
            detail: copy(.localOnly)
        )
        .accessibilityIdentifier("maintenance-plans.intro")
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MaintenancePlanFilter.allCases) { filter in
                    HPServiceFilterChip(
                        title: filterTitle(filter),
                        isSelected: model.filter == filter,
                        action: { model.filter = filter }
                    )
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("maintenance-plans.filter.\(filter.rawValue)")
                }
            }
            .padding(.vertical, 1)
        }
    }

    private var loadingPanel: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
                .tint(Color.hpGreen)
            Text(copy(.loading))
                .font(.footnote)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 190)
        .padding(20)
        .hpCard()
    }

    @ViewBuilder
    private var emptyPanel: some View {
        if model.plans.isEmpty {
            VStack(spacing: 12) {
                HPServiceIcon(systemName: "calendar.badge.plus", tone: .success, size: 58)
                Text(copy(.emptyTitle))
                    .font(.headline)
                    .foregroundStyle(Color.hpInk)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(copy(.emptyBody))
                    .font(.footnote)
                    .foregroundStyle(Color.hpMuted)
                    .lineSpacing(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    editor = MaintenancePlanEditorState(
                        defaultDueOn: defaultDueDate(),
                        defaultUnitID: model.unitId
                    )
                } label: {
                    Label(copy(.newPlan), systemImage: "plus")
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .disabled(model.isSaving || !canCreate)
                .padding(.top, 2)
                .accessibilityIdentifier("maintenance-plans.empty-new")
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 22)
            .padding(.vertical, 26)
            .hpCard()
            .accessibilityIdentifier("maintenance-plans.empty")
        } else {
            HPStatePanel(
                title: filterTitle(model.filter),
                message: copy(.emptyBody),
                icon: "line.3.horizontal.decrease.circle",
                tone: .neutral
            )
            .accessibilityIdentifier("maintenance-plans.filter-empty")
        }
    }

    private func filterTitle(_ filter: MaintenancePlanFilter) -> String {
        let key: MaintenancePlanCopy.Key
        switch filter {
        case .all: key = .filterAll
        case .overdue: key = .filterOverdue
        case .dueSoon: key = .filterSoon
        case .scheduled: key = .filterScheduled
        case .inactive: key = .filterPaused
        }
        let base = MaintenancePlanCopy.text(key, language: language)
        switch filter {
        case .overdue where model.overdueCount > 0: return "\(base) \(model.overdueCount)"
        case .dueSoon where model.dueSoonCount > 0: return "\(base) \(model.dueSoonCount)"
        default: return base
        }
    }

    private func planCard(_ plan: MaintenancePlan) -> some View {
        let state = model.dueState(plan)
        let badgeTone = tone(state)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                HPServiceIcon(
                    systemName: MaintenancePlanCategory(rawValue: plan.category)?.icon ?? "calendar",
                    tone: badgeTone,
                    size: 42
                )
                VStack(alignment: .leading, spacing: 7) {
                    Text(plan.title)
                        .font(.headline)
                        .foregroundStyle(Color.hpInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("maintenance-plans.plan.\(plan.id)")
                    planStatusBadge(state, tone: badgeTone)
                }
                Spacer(minLength: 0)
                planMenu(plan)
            }

            HPServiceMetaRow(icon: "square.grid.2x2", text: categoryAndUnit(plan))

            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        dueDateBlock(plan, state: state)
                        Spacer(minLength: 8)
                        recurrenceBlock(plan)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        dueDateBlock(plan, state: state)
                        recurrenceBlock(plan)
                    }
                }
                if let last = plan.lastCompletedOn {
                    HPServiceMetaRow(
                        icon: "checkmark.circle",
                        text: "\(copy(.lastCompleted)) · \(last)",
                        tone: .success
                    )
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.hpCanvas)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            if !plan.description.isEmpty {
                Text(plan.description)
                    .font(.caption)
                    .foregroundStyle(Color.hpInk)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .center, spacing: 8) {
                Button {
                    completion = MaintenancePlanCompletionState(
                        plan: plan,
                        completedOn: MaintenancePlanDate.today(),
                        note: ""
                    )
                } label: {
                    Label(copy(.completed), systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(plan.isActive ? Color.white : Color.hpMuted)
                .background(plan.isActive ? Color.hpGreen : Color.hpLine)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .disabled(!plan.isActive || model.isSaving)
                .accessibilityIdentifier("maintenance-plans.complete.\(plan.id)")

                Button {
                    historyPlan = plan
                } label: {
                    Label(copy(.completionHistory), systemImage: "clock.arrow.circlepath")
                        .font(.caption.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.hpGreenDark)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.hpLine, lineWidth: 1)
                }
                .accessibilityIdentifier("maintenance-plans.history.\(plan.id)")

                Button {
                    editor = MaintenancePlanEditorState(plan: plan, defaultDueOn: plan.nextDueOn)
                } label: {
                    Image(systemName: "pencil")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.hpGreenDark)
                .background(Color.hpGreenSoft)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel(Text(copy(.editPlan)))
                .accessibilityIdentifier("maintenance-plans.edit.\(plan.id)")
            }
        }
        .hpCard(padding: 15)
        .opacity(plan.isActive ? 1 : 0.78)
    }

    private func planStatusBadge(
        _ state: MaintenancePlanSchedule.DueState,
        tone: HPBadgeTone
    ) -> some View {
        HStack(spacing: 5) {
            Image(systemName: statusIcon(state))
                .font(.caption2.weight(.semibold))
            Text(MaintenancePlanCopy.dueState(state, language: language))
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(tone.foreground)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(tone.background)
        .clipShape(Capsule())
    }

    private func statusIcon(_ state: MaintenancePlanSchedule.DueState) -> String {
        switch state {
        case .overdue: "exclamationmark.triangle.fill"
        case .dueSoon: "clock.fill"
        case .scheduled: "calendar.badge.checkmark"
        case .inactive: "pause.circle.fill"
        }
    }

    private func dueDateBlock(
        _ plan: MaintenancePlan,
        state: MaintenancePlanSchedule.DueState
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HPServiceMetaRow(icon: "calendar", text: copy(.dueOn), tone: tone(state))
            Text(plan.nextDueOn)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(Color.hpInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func recurrenceBlock(_ plan: MaintenancePlan) -> some View {
        HPServiceMetaRow(
            icon: "arrow.triangle.2.circlepath",
            text: MaintenancePlanCopy.interval(
                plan.intervalValue,
                unit: plan.intervalUnit,
                language: language
            )
        )
        .multilineTextAlignment(.trailing)
    }

    private func planMenu(_ plan: MaintenancePlan) -> some View {
        Menu {
            Button(plan.isActive ? copy(.pause) : copy(.resume)) {
                confirmation = PlanConfirmation(plan: plan, language: language)
            }
            Button(CopyTable.text(.commonDelete, language: language), role: .destructive) {
                planPendingDeletion = plan
            }
            .accessibilityIdentifier("maintenance-plans.delete.\(plan.id)")
        } label: {
            Image(systemName: "ellipsis")
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.hpMuted)
        .accessibilityLabel(CopyTable.text(.commonMore, language: language))
        .accessibilityIdentifier("maintenance-plans.menu.\(plan.id)")
        .accessibilityElement(children: .ignore)
    }

    private func categoryAndUnit(_ plan: MaintenancePlan) -> String {
        let category = MaintenancePlanCopy.category(
            MaintenancePlanCategory(rawValue: plan.category) ?? .other,
            language: language
        )
        let unit = plan.unitId.flatMap { id in units.first(where: { $0.id == id })?.name }
            ?? (plan.unitId == nil ? CopyTable.text(.propertyHubPublicScope, language: language) : nil)
        let asset = allAssetOptions.first(where: { $0.id == plan.assetId })?.title
        return [category, unit, asset].compactMap { $0 }.joined(separator: " · ")
    }

    private func tone(_ state: MaintenancePlanSchedule.DueState) -> HPBadgeTone {
        switch state {
        case .overdue: .danger
        case .dueSoon: .warning
        case .scheduled: .info
        case .inactive: .neutral
        }
    }

    private func errorPanel(_ error: MaintenancePlanError) -> some View {
        HStack(alignment: .top, spacing: 11) {
            HPServiceIcon(systemName: "exclamationmark.triangle.fill", tone: .danger, size: 38)
            VStack(alignment: .leading, spacing: 9) {
                Text(MaintenancePlanCopy.error(error, language: language))
                    .font(.caption)
                    .foregroundStyle(Color.hpRed)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Task { await model.load() }
                } label: {
                    Label(copy(.retry), systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.hpGreenDark)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hpRedSoft.opacity(0.7))
        .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                .stroke(Color.hpRed.opacity(0.16), lineWidth: 1)
        }
        .accessibilityIdentifier("maintenance-plans.error")
    }

    private func noticePanel(_ notice: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(.subheadline)
                .padding(.top, 2)
            Text(notice)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 2)
            Button { model.clearNotice() } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(copy(.close)))
        }
        .foregroundStyle(Color.hpGreenDark)
        .padding(.leading, 13)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
        .background(Color.hpGreenSoft)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func defaultDueDate() -> String {
        let next = Calendar.current.date(byAdding: .month, value: 6, to: Date()) ?? Date()
        return MaintenancePlanDate.today(now: next)
    }
}

// MARK: - Editor

private struct MaintenancePlanEditorView: View {
    @State private var state: MaintenancePlanEditorState
    let language: AppLanguage
    let propertyId: String
    let units: [MaintenancePlanUnitOption]
    let assets: [MaintenancePlanAssetOption]
    let fixedUnitId: String?
    let isSaving: Bool
    let onCancel: () -> Void
    let onSave: (MaintenancePlanEditorState) -> Void

    init(
        state: MaintenancePlanEditorState,
        language: AppLanguage,
        propertyId: String,
        units: [MaintenancePlanUnitOption],
        assets: [MaintenancePlanAssetOption],
        fixedUnitId: String?,
        isSaving: Bool,
        onCancel: @escaping () -> Void,
        onSave: @escaping (MaintenancePlanEditorState) -> Void
    ) {
        _state = State(initialValue: state)
        self.language = language
        self.propertyId = propertyId
        self.units = units
        self.assets = assets
        self.fixedUnitId = fixedUnitId
        self.isSaving = isSaving
        self.onCancel = onCancel
        self.onSave = onSave
    }

    private func text(_ key: MaintenancePlanCopy.Key) -> String {
        MaintenancePlanCopy.text(key, language: language)
    }

    private var availableUnits: [MaintenancePlanUnitOption] {
        let scoped = units.filter { $0.propertyId == propertyId }
        if let fixedUnitId { return scoped.filter { $0.id == fixedUnitId } }
        return scoped
    }

    private var availableAssets: [MaintenancePlanAssetOption] {
        assets.filter { $0.unitId == state.unitID || $0.id == state.assetID }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HPServiceSection(
                        title: CopyTable.text(.serviceSectionBasics, language: language),
                        icon: "wrench.and.screwdriver",
                        content: {
                            VStack(alignment: .leading, spacing: 15) {
                                HPServiceField(label: text(.title)) {
                                    TextField(text(.title), text: $state.title)
                                        .textInputAutocapitalization(.sentences)
                                        .padding(.horizontal, 11)
                                        .frame(minHeight: 46)
                                        .background(Color.hpCanvas)
                                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                .stroke(Color.hpLine, lineWidth: 1)
                                        }
                                        .accessibilityIdentifier("maintenance-plans.editor.title")

                                }

                                HPServiceField(label: text(.category)) {
                                    categoryPicker
                                }

                                if fixedUnitId == nil {
                                    HPServiceField(label: text(.unit)) {
                                        unitPicker
                                    }
                                }

                                HPServiceField(label: text(.asset)) {
                                    assetPicker
                                }
                            }
                        }
                    )

                    HPServiceSection(
                        title: CopyTable.text(.serviceSectionSchedule, language: language),
                        icon: "calendar.badge.clock",
                        content: {
                            VStack(alignment: .leading, spacing: 15) {
                                HPServiceField(label: text(.dueOn)) {
                                    DatePicker(
                                        text(.dueOn),
                                        selection: dueDateBinding,
                                        displayedComponents: .date
                                    )
                                    .datePickerStyle(.compact)
                                    .labelsHidden()
                                    .accessibilityLabel(Text(text(.dueOn)))
                                    .accessibilityIdentifier("maintenance-plans.editor.due")
                                    .environment(\.locale, Locale(identifier: language == .zhHans ? "zh_Hans" : "en_US"))
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .padding(.horizontal, 11)
                                    .background(Color.hpCanvas)
                                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .stroke(Color.hpLine, lineWidth: 1)
                                    }
                                }

                                HPServiceField(label: text(.recurrence)) {
                                    VStack(alignment: .leading, spacing: 10) {
                                        Stepper(value: $state.intervalValue, in: 1...120) {
                                            Text("\(text(.recurrence)): \(state.intervalValue)")
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        .accessibilityIdentifier("maintenance-plans.editor.interval-value")

                                        intervalPicker
                                    }
                                }

                                HPServiceField(label: text(.reminder)) {
                                    Stepper(value: $state.remindDaysBefore, in: 0...365) {
                                        Text("\(text(.reminder)): \(state.remindDaysBefore)")
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .accessibilityIdentifier("maintenance-plans.editor.reminder")
                                }

                                Divider().overlay(Color.hpLine)

                                Toggle(text(.active), isOn: $state.isActive)
                                    .accessibilityIdentifier("maintenance-plans.editor.active")
                                    .font(.subheadline.weight(.medium))
                                    .tint(Color.hpGreen)
                                    .frame(minHeight: 44)
                            }
                        },
                        footnote: state.isEditing ? nil : text(.nextDueAfterCompletion)
                    )

                    HPServiceSection(
                        title: CopyTable.text(.serviceSectionNotes, language: language),
                        icon: "note.text",
                        content: {
                            HPServiceField(label: text(.details)) {
                                TextField(text(.details), text: $state.description, axis: .vertical)
                                    .accessibilityIdentifier("maintenance-plans.editor.notes")
                                    .lineLimit(3...7)
                                    .textInputAutocapitalization(.sentences)
                                    .padding(11)
                                    .background(Color.hpCanvas)
                                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .stroke(Color.hpLine, lineWidth: 1)
                                    }
                            }
                        }
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("maintenance-plans.editor.scroll")
            .background(Color.hpCanvas)
            .navigationTitle(text(state.isEditing ? .editPlan : .newPlan))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text(.cancel), action: onCancel)
                        .buttonStyle(HPServiceToolbarButtonStyle())
                        .accessibilityIdentifier("maintenance-plans.editor.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? text(.saving) : text(.save)) { onSave(state) }
                        .buttonStyle(HPServiceToolbarButtonStyle())
                        .accessibilityIdentifier("maintenance-plans.editor.save")
                        .disabled(isSaving || !canSave)
                }
            }
            .onChange(of: state.unitID) { _, next in
                if let asset = state.assetID,
                   !assets.contains(where: { $0.id == asset && $0.unitId == next }) {
                    state.assetID = nil
                }
            }
            .onAppear {
                state.unitID = state.unitID?.nilIfEmpty
            }
        }
    }

    private var categoryPicker: some View {
        Picker(text(.category), selection: $state.category) {
            ForEach(MaintenancePlanCategory.allCases) { category in
                Text(MaintenancePlanCopy.category(category, language: language)).tag(category)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .accessibilityLabel(Text(text(.category)))
        .accessibilityIdentifier("maintenance-plans.editor.category")
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, 11)
        .background(Color.hpCanvas)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.hpLine, lineWidth: 1)
        }
    }

    private var unitPicker: some View {
        Picker(text(.unit), selection: $state.unitID) {
            Text(CopyTable.text(.propertyHubPublicScope, language: language))
                .tag(String?.none)
            ForEach(availableUnits) { unit in
                Text(unit.name).tag(Optional(unit.id))
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .accessibilityLabel(Text(text(.unit)))
        .accessibilityIdentifier("maintenance-plans.editor.unit")
        .disabled(state.isEditing)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, 11)
        .background(Color.hpCanvas)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.hpLine, lineWidth: 1)
        }
    }

    private var assetPicker: some View {
        Picker(text(.asset), selection: $state.assetID) {
            Text(text(.noAsset)).tag(String?.none)
            ForEach(availableAssets) { asset in
                Text(asset.title).tag(Optional(asset.id))
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .accessibilityLabel(Text(text(.asset)))
        .accessibilityIdentifier("maintenance-plans.editor.asset")
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, 11)
        .background(Color.hpCanvas)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.hpLine, lineWidth: 1)
        }
    }

    private var intervalPicker: some View {
        Picker(text(.recurrence), selection: $state.intervalUnit) {
            ForEach(MaintenanceIntervalUnit.allCases) { unit in
                Text(unitTitle(unit)).tag(unit)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel(Text(text(.recurrence)))
        .frame(minHeight: 44)
    }

    private var canSave: Bool {
        !state.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (fixedUnitId != nil || state.unitID == nil || availableUnits.contains(where: { $0.id == state.unitID }))
            && MaintenancePlanDate.isValid(state.nextDueOn)
    }

    private var dueDateBinding: Binding<Date> {
        Binding(
            get: { MaintenancePlanDate.localDate(state.nextDueOn) ?? Date() },
            set: { state.nextDueOn = MaintenancePlanDate.today(now: $0) }
        )
    }

    private func unitTitle(_ unit: MaintenanceIntervalUnit) -> String {
        switch (language, unit) {
        case (.zhHans, .day): "天"
        case (.zhHans, .week): "周"
        case (.zhHans, .month): "月"
        case (.zhHans, .year): "年"
        case (.en, .day): "Days"
        case (.en, .week): "Weeks"
        case (.en, .month): "Months"
        case (.en, .year): "Years"
        }
    }
}

// MARK: - Completion

private struct MaintenancePlanCompletionView: View {
    let state: MaintenancePlanCompletionState
    let language: AppLanguage
    let isSaving: Bool
    let onCancel: () -> Void
    let onSave: (String, String, String?) -> Void

    @State private var completedOn: String
    @State private var note: String
    @State private var linkedRequestID: String

    init(
        state: MaintenancePlanCompletionState,
        language: AppLanguage,
        isSaving: Bool,
        onCancel: @escaping () -> Void,
        onSave: @escaping (String, String, String?) -> Void
    ) {
        self.state = state
        self.language = language
        self.isSaving = isSaving
        self.onCancel = onCancel
        self.onSave = onSave
        _completedOn = State(initialValue: state.completedOn)
        _note = State(initialValue: state.note)
        _linkedRequestID = State(initialValue: state.linkedRequestId ?? "")
    }

    private func text(_ key: MaintenancePlanCopy.Key) -> String {
        MaintenancePlanCopy.text(key, language: language)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        HPServiceIcon(systemName: "checkmark.circle.fill", tone: .success, size: 46)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(state.plan.title)
                                .font(.headline)
                                .foregroundStyle(Color.hpInk)
                                .fixedSize(horizontal: false, vertical: true)
                            HPServiceMetaRow(
                                icon: "calendar",
                                text: "\(text(.dueOn)) · \(state.plan.nextDueOn)"
                            )
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                    .background(
                        LinearGradient(
                            colors: [Color.hpGreenSoft.opacity(0.9), Color.hpPaper],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                            .stroke(Color.hpLine, lineWidth: 1)
                    }

                    HPServiceSection(
                        title: CopyTable.text(.serviceSectionSchedule, language: language),
                        icon: "calendar.badge.checkmark",
                        content: {
                            HPServiceField(label: text(.completionDate)) {
                                DatePicker(
                                    text(.completionDate),
                                    selection: Binding(
                                        get: { MaintenancePlanDate.localDate(completedOn) ?? Date() },
                                        set: { completedOn = MaintenancePlanDate.today(now: $0) }
                                    ),
                                    in: ...MaintenancePlanDate.endOfToday(),
                                    displayedComponents: .date
                                )
                                .datePickerStyle(.compact)
                                .labelsHidden()
                                .accessibilityLabel(Text(text(.completionDate)))
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .padding(.horizontal, 11)
                                .background(Color.hpCanvas)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .stroke(Color.hpLine, lineWidth: 1)
                                }
                            }
                        },
                        footnote: text(.nextDueAfterCompletion)
                    )

                    HPServiceSection(
                        title: CopyTable.text(.serviceSectionNotes, language: language),
                        icon: "note.text",
                        content: {
                            VStack(alignment: .leading, spacing: 15) {
                                HPServiceField(label: text(.completionNote)) {
                                    TextField(text(.completionNote), text: $note, axis: .vertical)
                                        .lineLimit(3...8)
                                        .padding(11)
                                        .background(Color.hpCanvas)
                                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                .stroke(Color.hpLine, lineWidth: 1)
                                        }
                                }

                                HPServiceField(label: text(.linkedRequest)) {
                                    TextField(text(.linkedRequest), text: $linkedRequestID)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .padding(.horizontal, 11)
                                        .frame(minHeight: 46)
                                        .background(Color.hpCanvas)
                                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                .stroke(Color.hpLine, lineWidth: 1)
                                        }
                                }
                            }
                        }
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.hpCanvas)
            .navigationTitle(text(.completed))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text(.cancel), action: onCancel)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("maintenance-plans.completion.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? text(.saving) : text(.complete)) {
                        let request = linkedRequestID.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(completedOn, note, request.isEmpty ? nil : request)
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(isSaving || !MaintenancePlanDate.isValid(completedOn))
                    .accessibilityIdentifier("maintenance-plans.completion.save")
                }
            }
        }
    }
}

// MARK: - History

private struct MaintenancePlanHistoryView: View {
    let plan: MaintenancePlan
    let language: AppLanguage
    let records: [MaintenancePlanCompletionRecord]
    let error: MaintenancePlanError?
    let isLoading: Bool
    let onClose: () -> Void
    let onRetry: () -> Void

    private func text(_ key: MaintenancePlanCopy.Key) -> String {
        MaintenancePlanCopy.text(key, language: language)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    planSummary

                    if let error {
                        historyError(error)
                    } else if isLoading && records.isEmpty {
                        historyLoading
                    } else if records.isEmpty {
                        historyEmpty
                    } else {
                        ForEach(records) { record in
                            recordCard(record)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .background(Color.hpCanvas)
            .navigationTitle(text(.historyTitle))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(text(.close), action: onClose)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("maintenance-plans.history.close")
                }
            }
        }
    }

    private var planSummary: some View {
        HStack(alignment: .top, spacing: 12) {
            HPServiceIcon(systemName: "calendar.badge.checkmark", tone: .success, size: 44)
            VStack(alignment: .leading, spacing: 7) {
                Text(plan.title)
                    .font(.headline)
                    .foregroundStyle(Color.hpInk)
                    .fixedSize(horizontal: false, vertical: true)
                HPServiceMetaRow(
                    icon: "calendar",
                    text: "\(text(.dueOn)) · \(plan.nextDueOn)"
                )
                HPServiceMetaRow(
                    icon: "arrow.triangle.2.circlepath",
                    text: MaintenancePlanCopy.interval(
                        plan.intervalValue,
                        unit: plan.intervalUnit,
                        language: language
                    )
                )
            }
            Spacer(minLength: 0)
        }
        .padding(15)
        .background(
            LinearGradient(
                colors: [Color.hpGreenSoft.opacity(0.9), Color.hpPaper],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                .stroke(Color.hpLine, lineWidth: 1)
        }
    }

    private var historyLoading: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
                .tint(Color.hpGreen)
            Text(text(.loading))
                .font(.footnote)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 180)
        .hpCard()
    }

    private var historyEmpty: some View {
        VStack(spacing: 11) {
            HPServiceIcon(systemName: "clock.arrow.circlepath", tone: .neutral, size: 56)
            Text(text(.noHistory))
                .font(.headline)
                .foregroundStyle(Color.hpInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(plan.title)
                .font(.footnote)
                .foregroundStyle(Color.hpMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 22)
        .padding(.vertical, 25)
        .hpCard()
        .accessibilityIdentifier("maintenance-plans.history-empty")
    }

    private func historyError(_ error: MaintenancePlanError) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color.hpRed)
                    .padding(.top, 2)
                Text(MaintenancePlanCopy.error(error, language: language))
                    .font(.caption)
                    .foregroundStyle(Color.hpRed)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            Button {
                onRetry()
            } label: {
                Label(text(.retry), systemImage: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.hpGreenDark)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hpRedSoft.opacity(0.7))
        .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
        .accessibilityIdentifier("maintenance-plans.history-error")
    }

    private func recordCard(_ record: MaintenancePlanCompletionRecord) -> some View {
        HStack(alignment: .top, spacing: 11) {
            HPServiceIcon(systemName: "checkmark", tone: .success, size: 36)
            VStack(alignment: .leading, spacing: 7) {
                Text(record.completedOn)
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(Color.hpInk)
                    .fixedSize(horizontal: false, vertical: true)
                if !record.note.isEmpty {
                    Text(record.note)
                        .font(.caption)
                        .foregroundStyle(Color.hpInk)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let requestID = record.linkedRequestId {
                    HPServiceMetaRow(
                        icon: "wrench.and.screwdriver",
                        text: "\(text(.linkedRequest)) · \(requestID)"
                    )
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hpCard()
        .accessibilityIdentifier("maintenance-plans.history-record.\(record.id)")
    }
}

// MARK: - Confirmation

private struct PlanConfirmation {
    let plan: MaintenancePlan
    let title: String
    let message: String
    let confirmTitle: String
    let isActiveChange: Bool

    init(plan: MaintenancePlan, language: AppLanguage) {
        self.plan = plan
        isActiveChange = plan.isActive
        title = MaintenancePlanCopy.text(plan.isActive ? .pause : .resume, language: language)
        message = MaintenancePlanCopy.text(plan.isActive ? .pauseConfirm : .resumeConfirm, language: language)
        confirmTitle = title
    }
}
