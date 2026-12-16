import SwiftUI

private func householdCopy(
    _ key: CopyKey,
    language: AppLanguage,
    replacing placeholders: [String: String] = [:]
) -> String {
    var value = CopyTable.text(key, language: language)
    for (name, replacement) in placeholders {
        value = value.replacingOccurrences(of: "{\(name)}", with: replacement)
    }
    return value
}

struct HouseholdServiceView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model: HouseholdServiceModel
    let units: [UnitRecord]
    let onRetryScope: (() async -> Void)?
    let hidesUnitScope: Bool
    @State private var editor: EditorMode?
    @State private var pendingDeletion: HouseholdServiceProvider?

    init(
        propertyID: String,
        unitFilter: String? = nil,
        units: [UnitRecord] = [],
        hidesUnitScope: Bool = false,
        service: HouseholdServiceProviding,
        tokenProvider: @escaping () async throws -> String,
        onRetryScope: (() async -> Void)? = nil
    ) {
        _model = StateObject(wrappedValue: HouseholdServiceModel(
            propertyID: propertyID,
            unitFilter: unitFilter,
            service: service,
            tokenProvider: tokenProvider
        ))
        self.units = units
        self.hidesUnitScope = hidesUnitScope
        self.onRetryScope = onRetryScope
    }

    private var language: AppLanguage { app.language }

    private func reloadInitialScope() async {
        if let onRetryScope { await onRetryScope() }
        await model.load()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                intro

                if let error = model.loadError, !model.didLoad {
                    errorPanel(error)
                } else if model.isLoading && !model.didLoad {
                    loadingPanel
                } else {
                    if model.loadError != nil {
                        refreshErrorPanel
                    }
                    if model.refreshWarning {
                        refreshWarningPanel
                    }
                    rosterContent
                }

                if model.actionError != nil {
                    actionErrorPanel
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(Color.hpCanvas)
        .accessibilityIdentifier("household.roster.scroll")
        .navigationTitle(householdCopy(.householdTitle, language: language))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editor = .new
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(HPServiceToolbarIconButtonStyle())
                .accessibilityLabel(Text(householdCopy(.householdAdd, language: language)))
                .accessibilityIdentifier("household.add")
            }
        }
        .task { if !model.didLoad { await model.load() } }
        .refreshable { await model.load() }
        .sheet(item: $editor) { mode in
            HouseholdServiceEditor(
                propertyID: model.propertyID,
                units: units,
                initialUnitID: model.unitFilter,
                hidesUnitScope: hidesUnitScope,
                provider: mode.provider,
                language: language,
                onSave: { draft, provider in
                    await model.save(draft, editing: provider)
                }
            )
        }
        .alert(
            householdCopy(.householdDeleteTitle, language: language),
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            )
        ) {
            Button(householdCopy(.commonDelete, language: language), role: .destructive) {
                guard let provider = pendingDeletion else { return }
                pendingDeletion = nil
                Task { _ = await model.delete(provider) }
            }
            .accessibilityIdentifier("household.delete-confirm")
            Button(householdCopy(.commonCancel, language: language), role: .cancel) {
                pendingDeletion = nil
            }
            .accessibilityIdentifier("household.delete-cancel")
        } message: {
            Text(householdCopy(
                .householdDeleteConfirm,
                language: language,
                replacing: ["name": pendingDeletion?.displayName ?? ""]
            ))
        }
    }

    private var intro: some View {
        HPServicePageIntro(
            icon: "person.2.fill",
            title: householdCopy(.householdTitle, language: language),
            subtitle: householdCopy(.householdIntro, language: language)
        )
        .accessibilityIdentifier("household.intro")
    }

    private var loadingPanel: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(Color.hpGreen)
            Text(householdCopy(.householdLoading, language: language))
                .font(.footnote)
                .foregroundStyle(Color.hpMuted)
        }
        .frame(maxWidth: .infinity, minHeight: 210)
        .padding(20)
        .hpCard()
    }

    @ViewBuilder
    private var rosterContent: some View {
        if model.activeProviders.isEmpty && model.archivedProviders.isEmpty {
            emptyState
        } else {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(model.activeProviders) { provider in
                    HouseholdServiceCard(
                        provider: provider,
                        unitName: unitName(provider.unitId),
                        language: language,
                        onEdit: { editor = .edit(provider) },
                        onArchive: { Task { await model.setArchived(provider, archived: true) } },
                        onDelete: { pendingDeletion = provider },
                        archiveDisabled: model.isArchiving(provider) || model.isDeleting(provider)
                    )
                }
            }

            if !model.archivedProviders.isEmpty || model.showArchived {
                archivedToggle
            }

            if model.showArchived && !model.archivedProviders.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "archivebox")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.hpMuted)
                        .accessibilityHidden(true)
                    Text(householdCopy(.householdArchivedSection, language: language))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.hpInk)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 3)
                .padding(.top, 4)
                .accessibilityAddTraits(.isHeader)

                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(model.archivedProviders) { provider in
                        HouseholdServiceCard(
                            provider: provider,
                            unitName: unitName(provider.unitId),
                            language: language,
                            onEdit: { editor = .edit(provider) },
                            onArchive: { Task { await model.setArchived(provider, archived: false) } },
                            onDelete: { pendingDeletion = provider },
                            archiveDisabled: model.isArchiving(provider) || model.isDeleting(provider)
                        )
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            HPServiceIcon(
                systemName: "person.crop.circle.badge.plus",
                size: 64
            )

            Text(householdCopy(.householdEmptyTitle, language: language))
                .font(.title3.bold())
                .foregroundStyle(Color.hpInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Text(householdCopy(.householdEmptyBody, language: language))
                .font(.footnote)
                .foregroundStyle(Color.hpMuted)
                .lineSpacing(3)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                editor = .new
            } label: {
                Label(
                    householdCopy(.householdAdd, language: language),
                    systemImage: "plus"
                )
            }
            .buttonStyle(HPPrimaryButtonStyle())
            .padding(.top, 4)
            .accessibilityIdentifier("household.empty-add")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 22)
        .background(
            LinearGradient(
                colors: [Color.hpGreenSoft.opacity(0.55), Color.hpPaper],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                .stroke(Color.hpLine, lineWidth: 1)
        }
    }

    private var archivedToggle: some View {
        Button {
            model.setShowArchived(!model.showArchived)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "archivebox")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.hpGreenDark)
                    .frame(width: 30, height: 30)
                    .background(Color.hpGreenSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .accessibilityHidden(true)

                Text(householdCopy(
                    model.showArchived ? .householdHideArchived : .householdShowArchived,
                    language: language
                ))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.hpInk)
                .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                if !model.archivedProviders.isEmpty {
                    Text(householdCopy(
                        .householdArchivedCount,
                        language: language,
                        replacing: ["count": String(model.archivedProviders.count)]
                    ))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.hpGreenDark)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.hpGreenSoft)
                    .clipShape(Capsule())
                    .fixedSize(horizontal: false, vertical: true)
                }

                Image(systemName: model.showArchived ? "chevron.up" : "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.hpMuted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.hpLine.opacity(0.8), lineWidth: 1)
        }
        .accessibilityIdentifier("household.toggle-archived")
    }

    private var refreshWarningPanel: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(Color.hpAmber)
                .padding(.top, 1)
                .accessibilityHidden(true)

            Text(householdCopy(.householdSavedRefreshWarning, language: language))
                .font(.caption)
                .foregroundStyle(Color.hpAmber)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("household.refresh-warning")
        }
        .padding(13)
        .background(Color.hpAmberSoft.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var actionErrorPanel: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(Color.hpRed)
                .padding(.top, 1)
                .accessibilityHidden(true)

            Text(householdCopy(.householdActionError, language: language))
                .font(.caption)
                .foregroundStyle(Color.hpRed)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                model.dismissMessages()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.hpRed)
            .accessibilityLabel(Text(householdCopy(.commonClose, language: language)))
            .accessibilityIdentifier("household.dismiss-action-error")
        }
        .padding(.leading, 13)
        .padding(.trailing, 4)
        .padding(.vertical, 5)
        .background(Color.hpRedSoft.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("household.action-error")
    }

    private var refreshErrorPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color.hpAmber)
                    .padding(.top, 1)
                    .accessibilityHidden(true)

                Text(householdCopy(.householdRefreshError, language: language))
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Spacer()
                Button(householdCopy(.householdRetry, language: language)) {
                    Task { await model.load() }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.hpGreenDark)
                .frame(minWidth: 72, minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityIdentifier("household.refresh-retry")
            }
        }
        .padding(13)
        .background(Color.hpAmberSoft.opacity(0.62))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("household.refresh-error")
    }

    private func errorPanel(_ error: HouseholdServiceError) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                HPServiceIcon(
                    systemName: "wifi.exclamationmark",
                    tone: .danger,
                    size: 42
                )

                Text(householdCopy(.householdLoadError, language: language))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.hpInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
            }

            Button(householdCopy(.householdRetry, language: language)) {
                Task { await reloadInitialScope() }
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .accessibilityIdentifier("household.retry")
        }
        .padding(16)
        .background(Color.hpRedSoft.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                .stroke(Color.hpRed.opacity(0.12), lineWidth: 1)
        }
    }

    private func unitName(_ id: String?) -> String? {
        guard let id else { return nil }
        return units.first(where: {
            $0.id == id && $0.propertyId.lowercased() == model.propertyID.lowercased()
        })?.name
    }
}

private enum EditorMode: Identifiable {
    case new
    case edit(HouseholdServiceProvider)

    var id: String {
        switch self {
        case .new: "new"
        case let .edit(provider): provider.id
        }
    }

    var provider: HouseholdServiceProvider? {
        if case let .edit(provider) = self { return provider }
        return nil
    }
}

private struct HouseholdServiceCard: View {
    let provider: HouseholdServiceProvider
    let unitName: String?
    let language: AppLanguage
    let onEdit: () -> Void
    let onArchive: () -> Void
    let onDelete: () -> Void
    var archiveDisabled = false
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 11) {
                if !dynamicTypeSize.isAccessibilitySize {
                    HPServiceIcon(systemName: categoryIcon, size: 44)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(provider.displayName)
                        .font(.headline)
                        .foregroundStyle(Color.hpInk)
                        .lineSpacing(1)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HPBadge(text: categoryTitle, tone: .success)

                    if provider.isArchived {
                        HPBadge(
                            text: householdCopy(.householdArchived, language: language),
                            tone: .neutral
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(householdCopy(.commonEdit, language: language)))
                .accessibilityIdentifier("household.edit.\(provider.id)")
                .accessibilityElement()

                Menu {
                    Button(action: onArchive) {
                        Label(
                            householdCopy(
                                provider.isArchived ? .householdRestore : .householdArchive,
                                language: language
                            ),
                            systemImage: provider.isArchived ? "arrow.uturn.backward" : "archivebox"
                        )
                    }
                    .disabled(archiveDisabled)

                    Divider()

                    Button(role: .destructive, action: onDelete) {
                        Label(
                            householdCopy(.householdDelete, language: language),
                            systemImage: "trash"
                        )
                    }
                    .accessibilityIdentifier("household.delete.\(provider.id)")
                } label: {
                    ZStack {
                        if archiveDisabled {
                            ProgressView()
                                .tint(Color.hpMuted)
                        } else {
                            Image(systemName: "ellipsis")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.hpGreenDark)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .background(Color.hpCanvas)
                    .clipShape(Circle())
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(CopyTable.text(.commonMore, language: language))
                .accessibilityIdentifier("household.provider-menu.\(provider.id)")
                .accessibilityElement(children: .ignore)
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: provider.unitId == nil ? "house" : "door.left.hand.open")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.hpGreen)
                        .frame(width: 16)
                        .padding(.top, 1)
                        .accessibilityHidden(true)

                    Text(displayedScope)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.hpInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                HPServiceMetaRow(
                    icon: "calendar",
                    text: frequencyText,
                    tone: provider.hasFrequency ? .success : .neutral
                )

                if let contactName = provider.contactName, !contactName.isEmpty {
                    HPServiceMetaRow(icon: "person", text: contactName)
                }

                if let phone = provider.trimmedContactPhone {
                    HPServiceMetaRow(icon: "phone", text: phone)
                }

                if let email = provider.trimmedContactEmail {
                    HPServiceMetaRow(icon: "envelope", text: email)
                }
            }

            if !provider.serviceDetails.isEmpty || !provider.notes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if !provider.serviceDetails.isEmpty {
                        detailBlock(
                            title: householdCopy(.householdDetails, language: language),
                            text: provider.serviceDetails,
                            icon: "doc.text"
                        )
                    }

                    if !provider.notes.isEmpty {
                        detailBlock(
                            title: householdCopy(.householdNotes, language: language),
                            text: provider.notes,
                            icon: "note.text"
                        )
                    }
                }
            }

            if hasContactActions {
                contactActions
                    .padding(.top, 1)
            }
        }
        .padding(15)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                .stroke(Color.hpLine, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("household.provider.\(provider.id)")
    }

    private var hasContactActions: Bool {
        provider.phoneURL != nil || provider.emailURL != nil
    }

    @ViewBuilder
    private var contactActions: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                contactActionButtons
            }
        } else {
            HStack(spacing: 9) {
                contactActionButtons
            }
        }
    }

    @ViewBuilder
    private var contactActionButtons: some View {
        if let url = provider.phoneURL {
            contactButton(
                title: householdCopy(.householdCall, language: language),
                icon: "phone.fill",
                url: url,
                prominent: true,
                identifier: "household.call.\(provider.id)"
            )
        }
        if let url = provider.emailURL {
            contactButton(
                title: householdCopy(.householdSendEmail, language: language),
                icon: "envelope",
                url: url,
                prominent: provider.phoneURL == nil,
                identifier: "household.email.\(provider.id)"
            )
        }
    }

    private func detailBlock(title: String, text: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.hpMuted)
                .frame(width: 16)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.hpMuted)
                    .accessibilityAddTraits(.isHeader)

                Text(text)
                    .font(.caption)
                    .foregroundStyle(Color.hpInk)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var categoryTitle: String {
        householdCopy(Self.categoryKey(provider.categoryValue), language: language)
    }

    static func categoryKey(_ category: HouseholdServiceCategory) -> CopyKey {
        switch category {
        case .landscaping: .householdCategoryGardening
        case .cleaning: .householdCategoryCleaning
        case .pool: .householdCategoryPool
        case .pestControl: .householdCategoryPest
        case .hvac: .householdCategoryHvac
        case .plumbing: .householdCategoryPlumbing
        case .electrical: .householdCategoryElectrical
        case .appliance: .householdCategoryAppliance
        case .handyman: .householdCategoryHandyman
        case .childcare: .householdCategoryChildcare
        case .other: .householdCategoryOther
        }
    }

    private var categoryIcon: String {
        switch provider.categoryValue {
        case .landscaping: "leaf"
        case .cleaning: "sparkles"
        case .pool: "water.waves"
        case .pestControl: "cross.case"
        case .hvac: "fan"
        case .plumbing: "wrench.adjustable"
        case .electrical: "bolt"
        case .appliance: "refrigerator"
        case .handyman: "hammer"
        case .childcare: "heart"
        case .other: "person.2"
        }
    }

    private var frequencyText: String {
        var parts: [String] = []
        if provider.hasWeeklySchedule {
            let names = provider.scheduledWeekdays.map { weekdayName($0, short: true) }
            let separator = language == .zhHans ? "、" : ", "
            parts.append(householdCopy(.householdWeeklyDays, language: language, replacing: ["days": names.joined(separator: separator)]))
        }
        if let count = provider.monthlyCount {
            parts.append(householdCopy(.householdMonthlyTimes, language: language, replacing: ["count": String(count)]))
        }
        return parts.isEmpty
            ? householdCopy(.householdNoFrequency, language: language)
            : parts.joined(separator: " · ")
    }

    private func weekdayName(_ weekday: Int, short: Bool = false) -> String {
        householdCopy(Self.weekdayKey(weekday, short: short), language: language)
    }

    static func weekdayKey(_ weekday: Int, short: Bool = false) -> CopyKey {
        if short {
            return [.householdWeeklyMonday, .householdWeeklyTuesday, .householdWeeklyWednesday, .householdWeeklyThursday, .householdWeeklyFriday, .householdWeeklySaturday, .householdWeeklySunday][weekday - 1]
        }
        return [.householdMonday, .householdTuesday, .householdWednesday, .householdThursday, .householdFriday, .householdSaturday, .householdSunday][weekday - 1]
    }

    private var displayedScope: String {
        if let unitName { return unitName }
        return householdCopy(provider.unitId == nil ? .householdEntireProperty : .householdUnknownUnit, language: language)
    }

    private func contactButton(
        title: String,
        icon: String,
        url: URL,
        prominent: Bool,
        identifier: String
    ) -> some View {
        Button { openURL(url) } label: {
            Label(title, systemImage: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(prominent ? Color.white : Color.hpGreenDark)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 46)
                .padding(.horizontal, 12)
                .background(prominent ? Color.hpGreen : Color.hpGreenSoft)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    if !prominent {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.hpGreen.opacity(0.16), lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityIdentifier(identifier)
        .accessibilityElement(children: .ignore)
    }
}

private struct HouseholdFormSection<Content: View>: View {
    let title: String?
    let systemImage: String?
    let help: String?
    let content: Content

    init(
        title: String? = nil,
        systemImage: String? = nil,
        help: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.help = help
        self.content = content()
    }

    var body: some View {
        Group {
            if let title, let systemImage {
                HPServiceSection(
                    title: title,
                    icon: systemImage,
                    content: { content },
                    footnote: help
                )
            } else {
                VStack(alignment: .leading, spacing: 15) {
                    content
                }
                .padding(16)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                        .stroke(Color.hpLine, lineWidth: 1)
                }
            }
        }
    }
}

private extension View {
    func householdInputSurface(minHeight: CGFloat = 46) -> some View {
        font(.subheadline)
            .foregroundStyle(Color.hpInk)
            .tint(Color.hpGreen)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .background(Color.hpCanvas.opacity(0.82))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.hpLine.opacity(0.9), lineWidth: 1)
            }
    }
}

private struct HouseholdServiceEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var app: AppModel
    let propertyID: String
    let units: [UnitRecord]
    let initialUnitID: String?
    let hidesUnitScope: Bool
    let provider: HouseholdServiceProvider?
    let language: AppLanguage
    let onSave: (HouseholdServiceDraft, HouseholdServiceProvider?) async -> Bool

    @State private var draft: HouseholdServiceDraft
    @State private var monthlyText: String
    @State private var isSaving = false
    @State private var validationMessage: String?
    @State private var saveMessage: String?
    @State private var closeGuard = UnsavedFormCloseGuard()
    @FocusState private var focusedField: Field?
    private let initialDraft: HouseholdServiceDraft
    private let initialMonthlyText: String

    private var hasUnsavedChanges: Bool {
        draft != initialDraft || monthlyText != initialMonthlyText
    }

    enum Field: Hashable {
        case name, contactName, phone, email, monthlyCount, details, notes
    }

    init(
        propertyID: String,
        units: [UnitRecord],
        initialUnitID: String?,
        hidesUnitScope: Bool = false,
        provider: HouseholdServiceProvider?,
        language: AppLanguage,
        onSave: @escaping (HouseholdServiceDraft, HouseholdServiceProvider?) async -> Bool
    ) {
        self.propertyID = propertyID
        self.units = units
        self.initialUnitID = initialUnitID
        self.hidesUnitScope = hidesUnitScope
        self.provider = provider
        self.language = language
        self.onSave = onSave
        var initial = provider.map(HouseholdServiceDraft.init(provider:))
            ?? HouseholdServiceDraft(unitID: initialUnitID)
        if hidesUnitScope, provider == nil {
            initial.unitID = nil
        } else if provider == nil, initial.unitID == nil {
            // Only a newly created draft inherits the unit filter. Editing an
            // existing property-wide provider must not narrow its scope silently.
            initial.unitID = initialUnitID
        }
        initialDraft = initial
        initialMonthlyText = initial.monthlyCount.map(String.init) ?? ""
        _draft = State(initialValue: initial)
        _monthlyText = State(initialValue: initial.monthlyCount.map(String.init) ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 17) {
                        VStack(spacing: 10) {
                            if let validationMessage {
                                formMessage(
                                    validationMessage,
                                    icon: "exclamationmark.circle.fill",
                                    identifier: "household.form.validation"
                                )
                            }

                            if let saveMessage {
                                formMessage(
                                    saveMessage,
                                    icon: "wifi.exclamationmark",
                                    identifier: "household.form.save-error"
                                )
                            }
                        }
                        .id("household.form.messages")

                        HouseholdFormSection(
                            title: CopyTable.text(.serviceSectionBasics, language: language),
                            systemImage: "person.text.rectangle"
                        ) {
                            VStack(alignment: .leading, spacing: 15) {
                                nameField
                                categoryField
                            }
                        }

                        if !hidesUnitScope {
                            HouseholdFormSection(
                                title: CopyTable.text(.serviceSectionScope, language: language),
                                systemImage: "house"
                            ) {
                                unitField
                            }
                        } else if provider != nil {
                            HouseholdFormSection(
                                title: CopyTable.text(.serviceSectionScope, language: language),
                                systemImage: "house"
                            ) {
                                lockedUnitField
                            }
                        }

                        HouseholdFormSection(
                            title: CopyTable.text(.serviceSectionContact, language: language),
                            systemImage: "person.crop.circle"
                        ) {
                            contactFields
                        }

                        HouseholdFormSection(
                            title: householdCopy(.householdFrequency, language: language),
                            systemImage: "calendar",
                            help: householdCopy(.householdFrequencyHelp, language: language)
                        ) {
                            frequencyFields
                        }

                        HouseholdFormSection(
                            title: householdCopy(.householdServiceDetailsSection, language: language),
                            systemImage: "doc.text"
                        ) {
                            detailsField
                        }

                        HouseholdFormSection(
                            title: CopyTable.text(.serviceSectionNotes, language: language),
                            systemImage: "note.text"
                        ) {
                            notesField
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                    .frame(maxWidth: 620)
                    .frame(maxWidth: .infinity)
                }
                .background(Color.hpCanvas)
                .scrollDismissesKeyboard(.interactively)
                .accessibilityIdentifier("household.form.scroll")
                .navigationTitle(householdCopy(provider == nil ? .householdNewTitle : .householdEditTitle, language: language))
                .navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) {
                        Button {
                            Task { await save() }
                        } label: {
                            HStack(spacing: 8) {
                                if isSaving {
                                    ProgressView()
                                        .tint(Color.white)
                                } else {
                                    Image(systemName: "checkmark")
                                        .font(.subheadline.weight(.semibold))
                                        .accessibilityHidden(true)
                                }
                                Text(isSaving
                                    ? householdCopy(.commonSaving, language: language)
                                    : householdCopy(.commonSave, language: language)
                                )
                            }
                        }
                        .buttonStyle(HPPrimaryButtonStyle())
                        .disabled(isSaving)
                        .opacity(isSaving ? 0.72 : 1)
                        .accessibilityIdentifier("household.form.save")
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                    .background(.ultraThinMaterial)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(Color.hpLine.opacity(0.8))
                            .frame(height: 1)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(householdCopy(.commonCancel, language: language)) {
                            closeGuard.requestClose(isDirty: hasUnsavedChanges, isSaving: isSaving) { dismiss() }
                        }
                            .buttonStyle(HPServiceToolbarButtonStyle())
                            .accessibilityIdentifier("household.form.cancel")
                    }
                }
                .interactiveDismissDisabled(isSaving || hasUnsavedChanges)
                .unsavedFormCloseAlert($closeGuard, language: language)
                .onChange(of: validationMessage) { _, message in
                    guard message != nil else { return }
                    revealMessages(proxy)
                }
                .onChange(of: saveMessage) { _, message in
                    guard message != nil else { return }
                    revealMessages(proxy)
                }
            }
        }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 7) {
            fieldTitle(householdCopy(.householdName, language: language))

            TextField(
                householdCopy(.householdNamePlaceholder, language: language),
                text: $draft.displayName
            )
            .textContentType(.organizationName)
            .focused($focusedField, equals: .name)
            .submitLabel(.next)
            .onSubmit { focusedField = .contactName }
            .householdInputSurface()
            .accessibilityIdentifier("household.form.name")
            .accessibilityLabel(Text(householdCopy(.householdName, language: language)))
        }
    }

    private var categoryField: some View {
        VStack(alignment: .leading, spacing: 7) {
            fieldTitle(householdCopy(.householdCategory, language: language))

            Picker(selection: $draft.category) {
                if let provider,
                   HouseholdServiceCategory(rawValue: provider.category) == nil {
                    Text(categoryTitle(provider.categoryValue)).tag(provider.category)
                }
                ForEach(HouseholdServiceCategory.allCases) { category in
                    Text(categoryTitle(category)).tag(category.rawValue)
                }
            } label: {
                HStack(spacing: 8) {
                    Text(selectedCategoryTitle)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.hpMuted)
                        .accessibilityHidden(true)
                }
                .householdInputSurface()
            }
            .pickerStyle(.menu)
            .tint(Color.hpInk)
            .accessibilityIdentifier("household.form.category")
            .accessibilityLabel(Text(householdCopy(.householdCategory, language: language)))
            .accessibilityValue(Text(selectedCategoryTitle))
        }
    }

    private var unitField: some View {
        VStack(alignment: .leading, spacing: 7) {
            fieldTitle(householdCopy(.householdScope, language: language))

            Picker(selection: $draft.unitID) {
                Text(householdCopy(.householdEntireProperty, language: language))
                    .tag(String?.none)

                if let selectedUnitID = draft.unitID,
                   !selectableUnits.contains(where: { $0.id == selectedUnitID }) {
                    Text(unavailableUnitTitle(selectedUnitID))
                        .tag(Optional(selectedUnitID))
                }

                ForEach(selectableUnits) { unit in
                    Text(unit.name).tag(String?.some(unit.id))
                }
            } label: {
                HStack(spacing: 8) {
                    Text(selectedUnitTitle)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.hpMuted)
                        .accessibilityHidden(true)
                }
                .householdInputSurface()
            }
            .pickerStyle(.menu)
            .tint(Color.hpInk)
            .accessibilityIdentifier("household.form.unit")
            .accessibilityLabel(Text(householdCopy(.householdScope, language: language)))
            .accessibilityValue(Text(selectedUnitTitle))
        }
    }

    private var lockedUnitField: some View {
        VStack(alignment: .leading, spacing: 7) {
            fieldTitle(householdCopy(.householdScope, language: language))
            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.hpMuted)
                    .accessibilityHidden(true)
                Text(selectedUnitTitle)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
            }
            .householdInputSurface()
            .accessibilityIdentifier("household.form.locked-unit")
            .accessibilityLabel(Text(householdCopy(.householdScope, language: language)))
            .accessibilityValue(Text(selectedUnitTitle))
            .accessibilityAddTraits(.isStaticText)
        }
    }

    private var contactFields: some View {
        Group {
            VStack(alignment: .leading, spacing: 7) {
                fieldTitle(householdCopy(.householdContactName, language: language))
                TextField(
                    householdCopy(.householdContactNamePlaceholder, language: language),
                    text: contactNameBinding
                )
                .textContentType(.name)
                .focused($focusedField, equals: .contactName)
                .submitLabel(.next)
                .onSubmit { focusedField = .phone }
                .householdInputSurface()
                .accessibilityIdentifier("household.form.contact-name")
                .accessibilityLabel(Text(householdCopy(.householdContactName, language: language)))
            }

            VStack(alignment: .leading, spacing: 7) {
                fieldTitle(householdCopy(.householdPhone, language: language))
                TextField(
                    householdCopy(.householdPhoneOptional, language: language),
                    text: phoneBinding
                )
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .focused($focusedField, equals: .phone)
                .householdInputSurface()
                .accessibilityIdentifier("household.form.phone")
                .accessibilityLabel(Text(householdCopy(.householdPhone, language: language)))
            }

            VStack(alignment: .leading, spacing: 7) {
                fieldTitle(householdCopy(.householdEmail, language: language))
                TextField(
                    householdCopy(.householdEmailOptional, language: language),
                    text: emailBinding
                )
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.emailAddress)
                .focused($focusedField, equals: .email)
                .submitLabel(.done)
                .onSubmit { focusedField = nil }
                .householdInputSurface()
                .accessibilityIdentifier("household.form.email")
                .accessibilityLabel(Text(householdCopy(.householdEmail, language: language)))
            }
        }
    }

    private var frequencyFields: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(householdCopy(.householdWeekdays, language: language))
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.hpMuted)

            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(weekdayRows, id: \.self) { weekdays in
                    GridRow {
                        ForEach(weekdays, id: \.self) { weekday in
                            let selected = draft.weekdays.contains(weekday)
                            Button {
                                toggleWeekday(weekday)
                            } label: {
                                Text(weekdayName(weekday, short: true))
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .foregroundStyle(selected ? Color.hpPaper : Color.hpGreenDark)
                                    .background(selected ? Color.hpGreen : Color.hpCanvas)
                                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .stroke(selected ? Color.clear : Color.hpLine, lineWidth: 1)
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(weekdayName(weekday)))
                            .accessibilityIdentifier("household.form.weekday.\(weekday)")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }

            Divider()
                .overlay(Color.hpLine)
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 7) {
                fieldTitle(householdCopy(.householdMonthlyCount, language: language))
                TextField(
                    householdCopy(.householdMonthlyCountPlaceholder, language: language),
                    text: $monthlyText
                )
                .keyboardType(.numberPad)
                .focused($focusedField, equals: .monthlyCount)
                .householdInputSurface()
                .accessibilityIdentifier("household.form.monthly-count")
                .accessibilityLabel(Text(householdCopy(.householdMonthlyCount, language: language)))
            }
        }
    }

    private var detailsField: some View {
        VStack(alignment: .leading, spacing: 7) {
            fieldTitle(householdCopy(.householdDetails, language: language))
            TextField(
                householdCopy(.householdDetailsPlaceholder, language: language),
                text: $draft.serviceDetails,
                axis: .vertical
            )
            .lineLimit(3...6)
            .focused($focusedField, equals: .details)
            .householdInputSurface(minHeight: 82)
            .accessibilityIdentifier("household.form.details")
            .accessibilityLabel(Text(householdCopy(.householdDetails, language: language)))
        }
    }

    private var notesField: some View {
        VStack(alignment: .leading, spacing: 7) {
            fieldTitle(householdCopy(.householdNotes, language: language))
            TextField(
                householdCopy(.householdNotesPlaceholder, language: language),
                text: $draft.notes,
                axis: .vertical
            )
            .lineLimit(2...5)
            .focused($focusedField, equals: .notes)
            .householdInputSurface(minHeight: 64)
            .accessibilityIdentifier("household.form.notes")
            .accessibilityLabel(Text(householdCopy(.householdNotes, language: language)))
        }
    }

    private var weekdayRows: [[Int]] {
        let count = dynamicTypeSize.isAccessibilitySize ? 4 : 7
        return stride(from: 1, through: 7, by: count).map { start in
            Array(start..<min(start + count, 8))
        }
    }

    private var selectableUnits: [UnitRecord] {
        units.filter { $0.propertyId == propertyID && !$0.isArchived }
    }

    private var selectedCategoryTitle: String {
        let category = HouseholdServiceCategory(rawValue: draft.category)
            ?? provider?.categoryValue
            ?? .other
        return categoryTitle(category)
    }

    private var selectedUnitTitle: String {
        guard let unitID = draft.unitID else {
            return householdCopy(.householdEntireProperty, language: language)
        }
        return unavailableUnitTitle(unitID)
    }

    private func unavailableUnitTitle(_ unitID: String) -> String {
        if let unit = units.first(where: { $0.id == unitID }) {
            return unit.name
        }
        return householdCopy(.householdUnknownUnit, language: language)
    }

    private func fieldTitle(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.hpMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func formMessage(_ text: String, icon: String, identifier: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(Color.hpRed)
                .padding(.top, 1)
                .accessibilityHidden(true)

            Text(text)
                .font(.caption)
                .foregroundStyle(Color.hpRed)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier(identifier)
        }
        .padding(13)
        .background(Color.hpRedSoft.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.hpRed.opacity(0.12), lineWidth: 1)
        }
    }

    private func revealMessages(_ proxy: ScrollViewProxy) {
        Task { @MainActor in
            await Task.yield()
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo("household.form.messages", anchor: .top)
            }
        }
    }

    private var contactNameBinding: Binding<String> {
        Binding(get: { draft.contactName ?? "" }, set: { draft.contactName = $0 })
    }
    private var phoneBinding: Binding<String> {
        Binding(get: { draft.contactPhone ?? "" }, set: { draft.contactPhone = $0 })
    }
    private var emailBinding: Binding<String> {
        Binding(get: { draft.contactEmail ?? "" }, set: { draft.contactEmail = $0 })
    }

    private func toggleWeekday(_ weekday: Int) {
        if let index = draft.weekdays.firstIndex(of: weekday) {
            draft.weekdays.remove(at: index)
        } else {
            draft.weekdays.append(weekday)
        }
    }

    private func save() async {
        guard !isSaving else { return }
        validationMessage = nil
        saveMessage = nil
        if hidesUnitScope, provider == nil {
            draft.unitID = nil
        }
        let trimmedMonthly = monthlyText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedMonthly.isEmpty {
            draft.monthlyCount = nil
        } else if let count = Int(trimmedMonthly), (1...31).contains(count) {
            draft.monthlyCount = count
        } else {
            draft.monthlyCount = -1
        }
        do {
            draft = try draft.validated()
        } catch let error as HouseholdServiceValidationError {
            validationMessage = message(for: error)
            focusedField = focus(for: error)
            return
        } catch {
            validationMessage = householdCopy(.householdInvalidInput, language: language)
            return
        }
        focusedField = nil
        isSaving = true
        let succeeded = await onSave(draft, provider)
        isSaving = false
        if succeeded {
            dismiss()
        } else {
            saveMessage = householdCopy(.householdSaveError, language: language)
        }
    }

    private func focus(for error: HouseholdServiceValidationError) -> Field? {
        switch error {
        case .emptyName, .nameTooLong: .name
        case .categoryTooLong: nil
        case .contactNameTooLong: .contactName
        case .contactPhoneTooLong, .invalidPhone: .phone
        case .contactEmailTooLong, .invalidEmail: .email
        case .serviceDetailsTooLong: .details
        case .notesTooLong: .notes
        case .invalidMonthlyCount: .monthlyCount
        case .frequencyRequired, .invalidWeekday, .invalidUnitScope: nil
        }
    }

    private func message(for error: HouseholdServiceValidationError) -> String {
        let key: CopyKey
        switch error {
        case .emptyName: key = .householdRequiredName
        case .frequencyRequired: key = .householdRequiredFrequency
        case .invalidMonthlyCount: key = .householdInvalidMonthlyCount
        case .invalidPhone: key = .householdInvalidPhone
        case .invalidEmail: key = .householdInvalidEmail
        case .invalidUnitScope: key = .householdInvalidScope
        default: key = .householdTooLong
        }
        return householdCopy(key, language: language)
    }

    private func categoryTitle(_ category: HouseholdServiceCategory) -> String {
        householdCopy(HouseholdServiceCard.categoryKey(category), language: language)
    }

    private func weekdayName(_ weekday: Int, short: Bool = false) -> String {
        householdCopy(HouseholdServiceCard.weekdayKey(weekday, short: short), language: language)
    }
}
