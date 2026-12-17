import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import ImageIO
import UIKit

struct PropertyWorkspaceView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: PropertyWorkspaceModel
    @StateObject private var serviceSummary = PropertyServiceSummaryModel()
    @State private var activeSheet: WorkspaceSheet?
    @State private var pendingUnitField: UnitFormField?
    @State private var unitPickerCandidates: [UnitRecord] = []
    @State private var privateDetailTarget: PrivateDetailField?
    @State private var confirmingArchive: ArchiveAction?
    @State private var selectedItemForAttachment: ProfileItemRecord?
    @State private var photoSelection: PhotosPickerItem?
    @State private var showFilePicker = false
    @State private var showAttachmentTypeChoice = false
    @State private var photoPickerVisible = false
    @State private var attachmentError: String?
    @State private var showDetailedRecords = false
    @State private var showAuditTimeline = false
    @State private var selectedSection: WorkspaceSection
    @State private var showUnitHome = false
    @State private var pendingInitialUnitID: String?
    @State private var pendingDeletion: ArchiveAction?
    @State private var privateOverview: PropertyPrivateDetailsRecord?
    @State private var privateOverviewLoadFailed = false
    @State private var overviewPhotosByUnit: [String: [UnitPhotoRecord]] = [:]
    @State private var overviewPhotoRequestGeneration = UUID()
    private let initialPropertyID: String?

    let onMembershipChanged: (MembershipContextKey?) -> Void
    let invitationData: InvitationDataServicing?
    let profileVisibilityData: ProfileVisibilityDataServicing?
    private let propertyData: PropertyDataServicing
    private let initialTenancyId: String?
    private let tokenProvider: () async throws -> String

    enum WorkspaceSection: String, CaseIterable, Identifiable {
        case overview, home, units, maintenance
        var id: String { rawValue }
    }

    enum WorkspaceSheet: Identifiable {
        case property(PropertyRecord?, PropertyFormField?)
        case unit(UnitRecord?, UnitFormField?)
        case item(ProfileItemRecord?)

        var id: String {
            switch self {
            case let .property(property, field): return "property-\(property?.id ?? "new")-\(field?.rawValue ?? "all")"
            case let .unit(unit, field): return "unit-\(unit?.id ?? "new")-\(field?.rawValue ?? "all")"
            case let .item(item): return "item-\(item?.id ?? "new")"
            }
        }
    }

    enum ArchiveAction: Identifiable {
        case property(PropertyRecord)
        case unit(UnitRecord)
        case item(ProfileItemRecord)
        case attachment(AttachmentRecord)

        var id: String {
            switch self {
            case let .property(value): return "property-\(value.id)"
            case let .unit(value): return "unit-\(value.id)"
            case let .item(value): return "item-\(value.id)"
            case let .attachment(value): return "attachment-\(value.id)"
            }
        }
    }

    init(membership: Membership?, initialPropertyID: String? = nil, initialUnitID: String? = nil, initialPropertyLevel: Bool = false, ownerId: String, service: PropertyDataServicing, invitationData: InvitationDataServicing? = nil, profileVisibilityData: ProfileVisibilityDataServicing? = nil, tokenProvider: @escaping () async throws -> String, onMembershipChanged: @escaping (MembershipContextKey?) -> Void) {
        _model = StateObject(wrappedValue: PropertyWorkspaceModel(service: service, tokenProvider: tokenProvider, membership: membership, ownerId: ownerId, initialPropertyID: initialPropertyID, initialUnitID: initialUnitID, initialPropertyLevel: initialPropertyLevel))
        _selectedSection = State(initialValue: .overview)
        _pendingInitialUnitID = State(initialValue: initialUnitID?.nilIfEmpty)
        self.initialPropertyID = initialPropertyID?.nilIfEmpty
        propertyData = service
        self.invitationData = invitationData
        self.profileVisibilityData = profileVisibilityData
        self.initialTenancyId = membership?.tenancyId
        self.tokenProvider = tokenProvider
        self.onMembershipChanged = onMembershipChanged
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let error = model.error {
                        errorPanel(error)
                    }
                    if model.pendingWholeHomePropertyId != nil {
                        Button {
                            Task {
                                if await model.retryPendingWholeHome() {
                                    onMembershipChanged(model.preferredMembershipContextKey)
                                }
                            }
                        } label: {
                            Label(app.text(.commonRetry), systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .disabled(model.isSaving)
                        .accessibilityIdentifier("property.retry-whole-home")
                    }
                    if let notice = model.notice {
                        Label(app.text(notice), systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.hpGreen)
                            .accessibilityIdentifier("property.saved")
                    }

                    workspaceStateContent
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 20)
            }
            .background(Color.hpCanvas)
            .tint(Color.hpGreen)
            .navigationTitle(app.text(.propertyTitle))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(app.text(.commonDone)) { dismiss() }
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        activeSheet = .property(model.selectedProperty, nil)
                    } label: {
                        Image(systemName: "square.and.pencil").frame(width: 44, height: 44)
                    }
                    .disabled(model.selectedProperty == nil)
                    .accessibilityLabel(app.text(.propertyEditProperty))
                    .accessibilityIdentifier("property.edit")
                }
            }
            .refreshable { await loadWorkspaceAndConsumeInitialUnit() }
            .task { await loadWorkspaceAndConsumeInitialUnit() }
            .onChange(of: model.selectedUnitId) { oldID, newID in
                if oldID != newID {
                    showDetailedRecords = false
                    showAuditTimeline = false
                }
                if newID.nilIfEmpty == nil || model.isWholeHomeLayout {
                    showUnitHome = false
                }
            }
            .onChange(of: model.isWholeHomeLayout) { _, isWholeHome in
                if isWholeHome {
                    showUnitHome = false
                    if selectedSection == .units {
                        selectedSection = .overview
                    }
                }
            }
            .onChange(of: selectedSection) { _, section in
                if section == .maintenance || section == .overview {
                    Task { await refreshServiceSummary() }
                }
            }
            .onChange(of: model.selectedPropertyId) { _, _ in
                privateDetailTarget = nil
                pendingUnitField = nil
                unitPickerCandidates = []
                Task { await refreshServiceSummary() }
            }
            .onChange(of: model.didLoadUnits) { _, didLoad in
                guard didLoad else { return }
                Task { await refreshServiceSummary() }
            }
            .onChange(of: showUnitHome) { wasShowing, isShowing in
                guard wasShowing, !isShowing, selectedSection == .overview else { return }
                Task { await loadOverviewPhotos() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .propertyServiceDataDidChange)) { _ in
                Task { await refreshServiceSummary() }
            }
            .navigationDestination(isPresented: $showUnitHome) {
                if let unit = model.selectedUnit {
                    unitHomeView(unit)
                }
            }
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case let .property(property, targetField):
                    propertyFormSheet(property: property, targetField: targetField)
                case let .unit(unit, targetField):
                    UnitFormView(
                        draft: unit.map(UnitDraft.init) ?? UnitDraft(),
                        targetField: targetField,
                        hasActiveLease: unit.flatMap { target in
                            app.session.context.memberships(for: .landlord).first {
                                $0.propertyId == target.propertyId
                            }.flatMap { row in
                                row.unitId == target.id ? row.activeTenancyId : row.unitSummaries.first { $0.id == target.id }?.activeTenancyId
                            }?.isEmpty == false
                        } ?? false,
                        isEditing: unit != nil,
                        isSaving: model.isSaving,
                        serverError: model.error.map { app.text(PropertyWorkspaceView.copyKey(for: $0)) }
                    ) { draft in
                        Task {
                            let result: Bool
                            if let unit { result = await model.updateUnit(unit, draft: draft) }
                            else { result = await model.createUnit(draft: draft) != nil }
                            if result {
                                pendingInitialUnitID = nil
                                activeSheet = nil
                                onMembershipChanged(model.preferredMembershipContextKey)
                            }
                        }
                    }
                case let .item(item):
                    ProfileItemFormView(
                        draft: item.map(ProfileItemDraft.init) ?? ProfileItemDraft(),
                        isEditing: item != nil,
                        isSaving: model.isSaving,
                        serverError: model.error.map { app.text(PropertyWorkspaceView.copyKey(for: $0)) }
                    ) { draft in
                        Task {
                            let success: Bool
                            if let item { success = await model.updateItem(item, draft: draft) }
                            else { success = await model.createItem(draft: draft) }
                            if success { activeSheet = nil }
                        }
                    }
                }
            }
            .confirmationDialog(
                app.text(.propertyR7OpenUnits),
                isPresented: Binding(
                    get: { !unitPickerCandidates.isEmpty },
                    set: { if !$0 { unitPickerCandidates = []; pendingUnitField = nil } }
                ),
                titleVisibility: .visible
            ) {
                ForEach(unitPickerCandidates) { candidate in
                    Button(candidate.name) {
                        let field = pendingUnitField
                        unitPickerCandidates = []
                        pendingUnitField = nil
                        activeSheet = .unit(candidate, field)
                    }
                }
                Button(app.text(.commonCancel), role: .cancel) {
                    unitPickerCandidates = []
                    pendingUnitField = nil
                }
            }
            .navigationDestination(isPresented: Binding(
                get: { privateDetailTarget != nil },
                set: { if !$0 { privateDetailTarget = nil } }
            )) {
                if let property = model.selectedProperty,
                   let service = propertyData as? PropertyV2DataServicing {
                    PrivatePropertyDetailsView(
                        propertyID: property.id,
                        service: service,
                        tokenProvider: tokenProvider,
                        targetField: privateDetailTarget
                    )
                    .environmentObject(app)
                    .onDisappear {
                        // Save and delete can dismiss the editor without a
                        // global notification; refresh on every return.
                        Task { await loadPrivateOverview() }
                    }
                }
            }
            .confirmationDialog(
                app.text(.commonArchive),
                isPresented: Binding(get: { confirmingArchive != nil }, set: { if !$0 { confirmingArchive = nil } }),
                titleVisibility: .visible
            ) {
                if let action = confirmingArchive {
                    Button(archiveButtonTitle(action), role: .destructive) { performArchive(action) }
                    Button(app.text(.commonCancel), role: .cancel) { confirmingArchive = nil }
                }
            } message: {
                Text(archiveMessage)
            }
            .alert(
                app.text(.propertyR7DeleteConfirmTitle),
                isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })
            ) {
                if let action = pendingDeletion {
                    Button(role: .destructive) {
                        Task { await performDeletion(action) }
                    } label: {
                        Text(app.text(.propertyR7DeleteConfirm))
                    }
                    .accessibilityIdentifier("property.delete-confirm")
                    Button(app.text(.commonCancel), role: .cancel) { pendingDeletion = nil }
                        .accessibilityIdentifier("property.delete-cancel")
                }
            } message: {
                Text(deletionMessage)
            }
            .alert(
                app.text(.propertyR7DeleteBlockedTitle),
                isPresented: Binding(get: { model.deletionBlock != nil }, set: { if !$0 { model.deletionBlock = nil } })
            ) {
                Button(app.text(.commonClose), role: .cancel) { model.deletionBlock = nil }
                    .accessibilityIdentifier("property.delete-blocked-ok")
            } message: {
                Text(deletionBlockMessage)
            }
            .confirmationDialog(app.text(.propertyAddAttachment), isPresented: $showAttachmentTypeChoice, titleVisibility: .visible) {
                Button("Photo library") { photoPickerVisible = true }
                Button("Files") { showFilePicker = true }
                Button(app.text(.commonCancel), role: .cancel) { selectedItemForAttachment = nil }
            }
            .photosPicker(isPresented: $photoPickerVisible, selection: $photoSelection, matching: .images)
            .onChange(of: photoSelection) { _, selection in
                guard let selection, let item = selectedItemForAttachment else { return }
                Task { await loadPhoto(selection, item: item) }
            }
            .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.pdf, .jpeg, .png, .webP], allowsMultipleSelection: false) { result in
                guard let item = selectedItemForAttachment else { return }
                Task { await loadPickedFile(result, item: item) }
            }
            .alert(app.text(.galleryErrorTitle), isPresented: Binding(get: { attachmentError != nil }, set: { if !$0 { attachmentError = nil } })) {
                Button(app.text(.commonDone), role: .cancel) {}
            } message: { Text(attachmentError ?? "") }
        }
    }

    // Keep the large conditional view tree out of `body`'s TupleView type.
    // Release builds otherwise recursively demangle this single generic type
    // on the main thread when a real property is opened (stack guard crash).
    @ViewBuilder
    private var workspaceStateContent: some View {
        if model.isLoading && model.properties.isEmpty {
            ProgressView(app.text(.commonLoading))
                .frame(maxWidth: .infinity, minHeight: 160)
        } else if model.properties.isEmpty && !model.didLoadProperties {
            propertyListUnavailableCard
        } else if model.properties.isEmpty {
            firstPropertyCard
        } else {
            LoadedWorkspaceContent(
                propertyCard: AnyView(propertyCard),
                sectionPicker: AnyView(sectionPicker),
                unitsNotice: unitsNotice(for: resolvedSection),
                tabContent: selectedTabContent
            )
        }
    }

    private func unitsNotice(for section: WorkspaceSection) -> AnyView? {
        guard section != .maintenance else { return nil }
        // Layout mode is authoritative: whole-home never requests units and
        // never shows a unit empty/error/retry card. If legacy inference has
        // not completed yet, keep property-level content usable.
        if model.isWholeHomeLayout { return nil }
        if model.selectedProperty?.layoutMode == .wholeHome { return nil }
        if model.didLoadUnits && model.activeUnits.isEmpty && model.archivedUnits.isEmpty {
            return AnyView(emptyUnitsCard)
        }
        if !model.didLoadUnits {
            return AnyView(unitsLoadingOrUnavailableCard)
        }
        return nil
    }

    private var selectedTabContent: AnyView {
        // Erase each tab's independently complex helper type so the parent
        // does not instantiate all four tab trees in one generic TupleView.
        switch resolvedSection {
        case .overview:
            return AnyView(overviewSection)
        case .home:
            return AnyView(homeSection)
        case .units:
            return AnyView(VStack(alignment: .leading, spacing: 12) {
                unitsSection
                archivedUnitsSection
            })
        case .maintenance:
            return AnyView(maintenanceSection)
        }
    }

    private struct LoadedWorkspaceContent: View {
        let propertyCard: AnyView
        let sectionPicker: AnyView
        let unitsNotice: AnyView?
        let tabContent: AnyView

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                propertyCard
                sectionPicker
                unitsNotice
                tabContent
            }
        }
    }

    private func refreshServiceSummary() async {
        guard let propertyID = model.selectedPropertyId.nilIfEmpty else { return }
        let assetService = propertyData as? PropertyV2DataServicing
        let planService = propertyData as? MaintenancePlanDataServicing
        let householdService = app.session.householdServiceData
        let maintenanceService = selectedSection == .overview ? app.session.maintenanceData : nil
        let loaders = PropertyServiceSummaryLoaders(
            assets: assetService.map { service in
                { propertyID, token in
                    try await service.loadAssets(propertyID: propertyID, scope: .propertyAll, accessToken: token).map {
                        PropertyServiceSummaryItem(id: $0.id, propertyID: $0.propertyId, unitID: $0.unitId, isArchived: $0.archivedAt != nil)
                    }
                }
            },
            plans: planService.map { service in
                { propertyID, token in
                    try await service.listPlans(
                        propertyId: propertyID, unitId: nil, includeAllUnits: true, accessToken: token
                    ).map {
                        PropertyServiceSummaryItem(plan: $0)
                    }
                }
            },
            providers: householdService.map { service in
                { propertyID, token in
                    try await service.loadProviders(propertyID: propertyID, includeArchived: true, accessToken: token).map {
                        PropertyServiceSummaryItem(id: $0.id, propertyID: $0.propertyId, unitID: $0.unitId, isArchived: $0.archivedAt != nil)
                    }
                }
            },
            requests: maintenanceService.map { service in
                { token in
                    try await service.listRequests(
                        propertyId: propertyID,
                        scope: .propertyAll,
                        unitId: nil,
                        accessToken: token
                    ).map {
                        PropertyServiceSummaryItem(id: $0.id, propertyID: $0.propertyId, unitID: $0.unitId)
                    }
                }
            }
        )
        await serviceSummary.refresh(
            propertyID: propertyID,
            units: model.units,
            loaders: loaders,
            tokenProvider: tokenProvider
        )
    }

    private func serviceCountText(_ count: Int?) -> String? {
        guard let count else { return nil }
        return app.text(.propertyServiceCount, replacing: ["count": "\(count)"])
    }

    private func serviceCountAccessibility(_ count: Int?) -> String? {
        guard let count else { return nil }
        return app.text(.propertyServiceCountAccessibility, replacing: ["count": "\(count)"])
    }

    private var maintenanceSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(UIOverhaulCopy.text(app.language, zh: "设备、保养计划与家庭服务人员", en: "Assets, maintenance plans and household service contacts"))
                .font(.subheadline)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
            if let propertyV2Data = propertyData as? PropertyV2DataServicing {
                assetsEntry(unit: nil, initialScope: .propertyAll, service: propertyV2Data)
            }
            if let planService = propertyData as? MaintenancePlanDataServicing {
                maintenancePlansEntry(unit: nil, service: planService)
            }
            householdServicesEntry(unit: nil)
        }
        .onAppear {
            guard selectedSection == .maintenance else { return }
            Task { await refreshServiceSummary() }
        }
    }

    private func reloadPropertyMaintenanceScope() async -> MaintenancePropertyScopeReload {
        pendingInitialUnitID = nil
        let loaded = await model.load()
        guard loaded, model.didLoadUnits,
              let propertyID = model.selectedPropertyId.nilIfEmpty else { return .unavailable }
        return .ready(.property(propertyId: propertyID))
    }

    private func propertyFormDraft(for property: PropertyRecord?) -> PropertyDraft {
        var draft = property.map(PropertyDraft.init) ?? PropertyDraft()
        if let property, property.layoutMode == nil, model.didLoadUnits {
            draft.layoutMode = property.isWholeHomeLayout(units: model.units) ? .wholeHome : .multiUnit
        }
        return draft
    }

    private func propertyFormSheet(property: PropertyRecord?, targetField: PropertyFormField? = nil) -> some View {
        PropertyFormView(
            draft: propertyFormDraft(for: property),
            targetField: targetField,
            isEditing: property != nil,
            isSaving: model.isSaving,
            serverError: model.error.map { app.text(PropertyWorkspaceView.copyKey(for: $0)) }
        ) { draft, setup in
            Task {
                var submittedDraft = draft
                submittedDraft.layoutMode = setup
                let success: Bool
                if property == nil {
                    if setup == .wholeHome {
                        success = await model.createWholeHomeProperty(
                            draft: submittedDraft,
                            wholeHomeUnitName: app.text(.propertyWholeUnitName)
                        )
                    } else {
                        success = await model.createProperty(draft: submittedDraft, setup: .multiUnit)
                    }
                } else {
                    success = await model.updateProperty(draft: submittedDraft)
                }
                if success {
                    activeSheet = nil
                    if property == nil {
                        onMembershipChanged(model.preferredMembershipContextKey)
                    }
                }
            }
        }
    }

    private func unitHomeView(_ unit: UnitRecord) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Label(model.selectedProperty?.name ?? unit.propertyId, systemImage: "building.2.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.hpMuted)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .top, spacing: 10) {
                        Text(unit.name)
                            .font(.title2.bold())
                            .foregroundStyle(Color.hpInk)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        usageBadge(unit)
                    }
                    .accessibilityIdentifier("property.unit-home-title")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], alignment: .leading, spacing: 8) {
                        unitMetric(title: app.text(.propertyBedrooms), value: unit.bedrooms.map { $0.formatted() })
                        unitMetric(title: app.text(.propertyBathrooms), value: unit.bathrooms.map { $0.formatted() })
                        unitMetric(title: app.text(.propertySquareFeet), value: unit.squareFeet.map { "\($0)" })
                        unitMetric(title: app.text(.propertyStatus), value: app.text(unitStatusKey(unit)))
                    }
                    Button { activeSheet = .unit(unit, nil) } label: {
                        Label(app.text(.commonEdit), systemImage: "square.and.pencil")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("property.unit-home-edit")
                }
                .hpCard(padding: 17)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("property.unit-home")

                if let messagesData = app.session.messagesData {
                    NavigationLink {
                        MessageListView(
                            unitID: unit.id,
                            service: messagesData,
                            realtime: app.session.messagesRealtime,
                            currentUserID: app.session.userId ?? "",
                            tokenProvider: tokenProvider
                        )
                        .environmentObject(app)
                    } label: {
                        PropertyV2NavigationEntry(
                            title: app.text(.propertyMessagesEntry),
                            subtitle: app.text(.propertyMessagesSubtitle),
                            systemImage: "message.fill"
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("property.unit-messages-entry")
                }

                if invitationData != nil && model.canManageTenantAccess {
                    tenantAccessEntry(unit: unit)
                }
                if let profileVisibilityData, model.canManageTenantAccess {
                    profileVisibilityEntry(unit, service: profileVisibilityData)
                }
                if let propertyV2Data = propertyData as? PropertyV2DataServicing {
                    unitPhotosEntry(unit, service: propertyV2Data)
                    assetsEntry(unit: unit, service: propertyV2Data)
                }
                if let planService = propertyData as? MaintenancePlanDataServicing {
                    maintenancePlansEntry(unit: unit, service: planService)
                }
                householdServicesEntry(unit: model.isWholeHomeLayout ? nil : unit)
                if let maintenanceData = app.session.maintenanceData {
                    maintenanceRequestsEntry(unit: unit, data: maintenanceData)
                }

                Button {
                    showDetailedRecords.toggle()
                } label: {
                    Label(app.text(.propertyHomeDetails), systemImage: "list.bullet.rectangle")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier("property.details-disclosure")
                if showDetailedRecords { itemsSection }
            }
            .padding(18)
        }
        .background(Color.hpCanvas)
        .accessibilityIdentifier("property.unit-home.scroll")
        .navigationTitle(app.text(.propertyUnitHome))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func unitMetric(title: String, value: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).foregroundStyle(Color.hpMuted)
            Text(value ?? "—").font(.subheadline.weight(.semibold)).foregroundStyle(Color.hpInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.hpCanvas)
        .clipShape(RoundedRectangle(cornerRadius: 11))
    }

    private func unitPhotosEntry(_ unit: UnitRecord, service: PropertyV2DataServicing) -> some View {
        NavigationLink {
            UnitPhotosView(propertyID: unit.propertyId, unit: unit, service: service, tokenProvider: tokenProvider)
                .environmentObject(app)
        } label: {
            PropertyV2NavigationEntry(
                title: app.text(.propertyPhotosEntry),
                subtitle: app.text(.propertyPhotosEntrySubtitle),
                systemImage: "photo.stack.fill"
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("property.photos-entry")
    }

    private func assetsEntry(unit: UnitRecord?, initialScope: PropertyContentScope? = nil, service: PropertyV2DataServicing) -> some View {
        NavigationLink {
            PropertyAssetsView(
                propertyID: model.selectedPropertyId,
                units: model.units.filter { $0.propertyId == model.selectedPropertyId },
                initialUnitID: unit?.id,
                initialScope: initialScope,
                service: service,
                tokenProvider: tokenProvider
            )
            .environmentObject(app)
        } label: {
            PropertyV2NavigationEntry(
                title: app.text(.propertyAssetsTitle),
                subtitle: app.text(.propertyAssetsSubtitle),
                systemImage: "wrench.and.screwdriver.fill",
                count: unit == nil ? serviceSummary.counts.assets : nil,
                countText: serviceCountText(unit == nil ? serviceSummary.counts.assets : nil),
                accessibilityValue: serviceCountAccessibility(unit == nil ? serviceSummary.counts.assets : nil)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("property.assets-entry")
    }

    private func maintenancePlansEntry(unit: UnitRecord?, service: MaintenancePlanDataServicing) -> some View {
        NavigationLink {
            let propertyID = model.selectedPropertyId
            let assetService = propertyData as? PropertyV2DataServicing
            MaintenancePlansView(
                propertyId: propertyID,
                unitId: unit?.id,
                includeAllUnits: unit == nil,
                units: model.units
                    .filter { $0.propertyId == propertyID }
                    .map { MaintenancePlanUnitOption(id: $0.id, propertyId: $0.propertyId, name: $0.name) },
                assetOptionsLoader: assetService.map { assetService in
                    {
                        let token = try await tokenProvider()
                        return try await assetService.loadAssets(propertyID: propertyID, scope: .propertyAll, accessToken: token).map { asset in
                            let title = [asset.brand, asset.model]
                                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                .filter { !$0.isEmpty }
                                .joined(separator: " ")
                            return MaintenancePlanAssetOption(
                                id: asset.id,
                                unitId: asset.unitId,
                                title: title.isEmpty ? PropertyV2Copy.category(asset.categoryValue, app: app) : title
                            )
                        }
                    }
                },
                language: app.language,
                service: service,
                tokenProvider: tokenProvider,
                scheduler: MaintenancePlanLocalScheduler(
                    propertyID: model.selectedPropertyId,
                    center: UNMaintenancePlanNotificationCenter(),
                    language: app.language == .zhHans ? "zh-Hans" : "en"
                )
            )
            .environmentObject(app)
        } label: {
            PropertyV2NavigationEntry(
                title: app.language == .zhHans ? "维修保养" : "Maintenance plans",
                subtitle: app.language == .zhHans ? "设备保养、检查与到期提醒" : "Servicing, inspections and due-date reminders",
                systemImage: "calendar.badge.clock",
                count: unit == nil ? serviceSummary.counts.plans : nil,
                countText: serviceCountText(unit == nil ? serviceSummary.counts.plans : nil),
                accessibilityValue: serviceCountAccessibility(unit == nil ? serviceSummary.counts.plans : nil)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("property.maintenance-plans-entry")
    }

    @ViewBuilder
    private func householdServicesEntry(unit: UnitRecord?) -> some View {
        if let service = app.session.householdServiceData,
           let propertyID = unit?.propertyId ?? model.selectedPropertyId.nilIfEmpty {
            NavigationLink {
                HouseholdServiceView(
                    propertyID: propertyID,
                    unitFilter: unit?.id,
                    units: model.units,
                    hidesUnitScope: model.isWholeHomeLayout,
                    service: service,
                    tokenProvider: tokenProvider,
                    onRetryScope: unit == nil ? { _ = await reloadPropertyMaintenanceScope() } : nil
                )
                .environmentObject(app)
            } label: {
                PropertyV2NavigationEntry(
                    title: app.text(.householdTitle),
                    subtitle: app.text(.householdEntrySubtitle),
                    systemImage: "person.2",
                    count: unit == nil ? serviceSummary.counts.providers : nil,
                    countText: serviceCountText(unit == nil ? serviceSummary.counts.providers : nil),
                    accessibilityValue: serviceCountAccessibility(unit == nil ? serviceSummary.counts.providers : nil)
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("property.household-services-entry")
        }
    }

    private func maintenanceRequestsEntry(unit: UnitRecord?, data maintenanceData: MaintenanceDataServicing) -> some View {
        NavigationLink {
            if let unit {
                MaintenanceListView(
                    context: MaintenanceContext(propertyId: unit.propertyId, unitId: unit.id, tenancyId: nil, isLandlord: true),
                    service: maintenanceData,
                    currentUserID: app.session.userId ?? "",
                    tokenProvider: tokenProvider,
                    messagesData: app.session.messagesData,
                    messagesRealtime: app.session.messagesRealtime
                )
                .environmentObject(app)
            } else {
                MaintenanceListView(
                    scope: .property(propertyId: model.selectedPropertyId),
                    service: maintenanceData,
                    currentUserID: app.session.userId ?? "",
                    tokenProvider: tokenProvider,
                    messagesData: app.session.messagesData,
                    messagesRealtime: app.session.messagesRealtime,
                    reloadPropertyUnitScope: reloadPropertyMaintenanceScope
                )
                .environmentObject(app)
            }
        } label: {
            PropertyV2NavigationEntry(
                title: app.mt(MKey.title),
                subtitle: unit == nil
                    ? app.text(.propertyMaintenancePropertySubtitle)
                    : UIOverhaulCopy.text(app.language, zh: "仅显示当前单元的工单、处理进度与沟通", en: "Requests, progress and messages for this unit"),
                systemImage: "wrench.and.screwdriver",
                count: unit == nil ? serviceSummary.counts.requests : nil,
                countText: serviceCountText(unit == nil ? serviceSummary.counts.requests : nil),
                accessibilityValue: serviceCountAccessibility(unit == nil ? serviceSummary.counts.requests : nil)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("property.maintenance-entry")
    }

    private func unitSummary(_ unit: UnitRecord) -> String {
        var parts: [String] = []
        if let bedrooms = unit.bedrooms { parts.append("\(bedrooms.formatted()) \(app.text(.propertyBedrooms))") }
        if let bathrooms = unit.bathrooms { parts.append("\(bathrooms.formatted()) \(app.text(.propertyBathrooms))") }
        if let feet = unit.squareFeet { parts.append("\(feet) \(app.text(.propertySquareFeet))") }
        parts.append(app.text(unit.isArchived ? .propertyArchived : unitStatusKey(unit)))
        return parts.joined(separator: " · ")
    }

    private func unitStatusKey(_ unit: UnitRecord) -> CopyKey {
        switch unit.status {
        case "occupied": .propertyStatusOccupied
        case "unavailable": .propertyStatusUnavailable
        default: .propertyStatusAvailable
        }
    }

    private func usageBadge(_ unit: UnitRecord) -> some View {
        let membership = app.session.context.memberships(for: .landlord).first {
            $0.propertyId == unit.propertyId
        }
        let usage = resolvedUsage(unit, membership: membership)
        return HPBadge(text: UIOverhaulCopy.usage(usage, language: app.language), tone: usageTone(usage))
    }

    private func usageTone(_ usage: UnitUsageState) -> HPBadgeTone {
        switch usage {
        case .rented: .success
        case .rentalReady: .warning
        case .ownerOccupied: .info
        case .unavailable: .danger
        case .unknown: .neutral
        }
    }

    private func missingBasicDetails(_ unit: UnitRecord) -> [String] {
        var missing: [String] = []
        if unit.bedrooms == nil { missing.append(app.text(.propertyBedrooms)) }
        if unit.bathrooms == nil { missing.append(app.text(.propertyBathrooms)) }
        if unit.squareFeet == nil { missing.append(app.text(.propertySquareFeet)) }
        return missing
    }

    private var firstPropertyCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "house.lodge.fill")
                .font(.title2)
                .foregroundStyle(Color.hpGreen)
                .frame(width: 50, height: 50)
                .background(Color.hpGreenSoft)
                .clipShape(RoundedRectangle(cornerRadius: 15))
            Text(app.text(.propertyFirstTitle)).font(.headline)
            Text(app.text(.propertyFirstBody)).font(.caption).foregroundStyle(Color.hpMuted).fixedSize(horizontal: false, vertical: true)
            Button(app.text(.propertyCreateProperty)) {
                pendingInitialUnitID = nil
                model.prepareForNewProperty()
                activeSheet = .property(nil, nil)
            }
                .buttonStyle(HPPrimaryButtonStyle())
                .accessibilityIdentifier("property.create-first")
        }
        .hpCard(padding: 20)
    }

    private var propertyCard: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 7) {
                    Label(app.text(.propertyLayoutHomeLabel), systemImage: "building.2.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.66))
                        .textCase(.uppercase)
                    Text(model.selectedProperty?.name ?? "")
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    if let address = model.selectedProperty?.addressSummary, !address.isEmpty {
                        Text(address)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.72))
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if !model.properties.isEmpty {
                    Menu {
                        ForEach(model.properties) { property in
                            Button {
                                pendingInitialUnitID = nil
                                Task { await model.selectProperty(property) }
                            } label: {
                                Label(property.name, systemImage: property.id == model.selectedPropertyId ? "checkmark" : "building.2")
                            }
                        }
                        Divider()
                        Button(app.text(.propertyNewProperty)) {
                            pendingInitialUnitID = nil
                            model.prepareForNewProperty()
                            activeSheet = .property(nil, nil)
                        }
                        if let property = model.selectedProperty {
                            Button(app.text(.commonEdit)) { activeSheet = .property(property, nil) }
                            if property.isArchived {
                                Button(app.text(.commonRestore)) {
                                    Task { _ = await model.updateProperty(draft: PropertyDraft(record: property), archived: false) }
                                }
                            } else {
                                Button(app.text(.commonArchive)) { confirmingArchive = .property(property) }
                                Button(app.text(.propertyR7DeleteProperty), role: .destructive) {
                                    pendingDeletion = .property(property)
                                }
                                .accessibilityIdentifier("property.delete")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(.white.opacity(0.10))
                            .clipShape(Circle())
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("property.property-menu")
                    .accessibilityLabel(app.text(.propertyTitle))
                }
            }
            HStack(spacing: 8) {
                if let property = model.selectedProperty {
                    propertySummaryChip(
                        text: app.text(property.isArchived ? .propertyArchived : .propertyActive),
                        dot: true
                    )
                    if property.layoutMode != nil || model.didLoadUnits {
                        propertySummaryChip(
                            text: model.isWholeHomeLayout
                                ? app.text(.propertyLayoutWholeHomeBadge)
                                : (model.activeUnits.count == 1
                                    ? app.text(.propertyR7SingleUnit)
                                    : app.text(.propertyLayoutMultiUnitBadge)),
                            dot: false
                        )
                    }
                }
                if !model.isWholeHomeLayout && model.didLoadUnits && model.activeUnits.count > 1 {
                    propertySummaryChip(
                        text: app.text(.propertyR7UnitsCount, replacing: ["count": "\(model.activeUnits.count)"]),
                        dot: false
                    )
                }
                Spacer(minLength: 0)
            }
            if let property = model.selectedProperty, property.isArchived {
                Button(app.text(.propertyRestoreProperty)) {
                    Task { _ = await model.updateProperty(draft: PropertyDraft(record: property), archived: false) }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(.white.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(18)
        .background {
            ZStack(alignment: .topTrailing) {
                LinearGradient(
                    colors: [Color(hex: 0x173E34), Color(hex: 0x235D4C), Color(hex: 0x183B33)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Circle()
                    .fill(Color(hex: 0xD7C7A1).opacity(0.10))
                    .frame(width: 190, height: 190)
                    .offset(x: 78, y: -92)
                Circle()
                    .stroke(Color.white.opacity(0.06), lineWidth: 28)
                    .frame(width: 170, height: 170)
                    .offset(x: 100, y: 42)
            }
            .clipped()
            .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        }
        .shadow(color: Color(hex: 0x183B33).opacity(0.14), radius: 18, y: 9)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("property.summary")
    }

    private func propertySummaryChip(text: String, dot: Bool) -> some View {
        HStack(spacing: 5) {
            if dot {
                Circle().fill(Color(hex: 0xB9E2C9)).frame(width: 5, height: 5)
            }
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.white.opacity(0.90))
        .padding(.horizontal, 9)
        .frame(minHeight: 26)
        .background(.white.opacity(0.10))
        .clipShape(Capsule())
    }

    private var resolvedSection: WorkspaceSection {
        model.isWholeHomeLayout && selectedSection == .units ? .overview : selectedSection
    }

    private var visibleSections: [WorkspaceSection] {
        WorkspaceSection.allCases.filter { $0 != .units || !model.isWholeHomeLayout }
    }

    private var sectionPicker: some View {
        HStack(spacing: 4) {
            ForEach(visibleSections) { section in
                Button {
                    selectSection(section)
                } label: {
                    Text(sectionTitle(section))
                        .font(.subheadline.weight(resolvedSection == section ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(resolvedSection == section ? Color.hpGreenSoft : .clear)
                        .clipShape(Capsule())
                        .contentShape(Rectangle())
                }
                .foregroundStyle(resolvedSection == section ? Color.hpGreenDark : Color.hpMuted)
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .accessibilityIdentifier("property.section.\(section.rawValue)")
                .accessibilityAddTraits(resolvedSection == section ? .isSelected : [])
            }
        }
        .padding(5)
        .background(Color.hpPaper.opacity(0.82))
        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .stroke(Color.hpLine.opacity(0.8), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("property.sections")
    }

    private func sectionTitle(_ section: WorkspaceSection) -> String {
        switch section {
        case .overview: app.text(.propertySectionOverview)
        case .home: app.text(.propertySectionHome)
        case .units: app.text(.propertySectionUnits)
        case .maintenance: app.text(.propertySectionMaintenance)
        }
    }

    private var propertyListUnavailableCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(app.text(.propertyUnitsUnavailableTitle), systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(Color.hpAmber)
            Text(L10n.text(
                app.language,
                zh: "房产列表尚未加载成功。请重试后再添加第一套房产。",
                en: "Your properties could not be loaded. Retry before adding your first property."
            ))
            .font(.subheadline)
            .foregroundStyle(Color.hpMuted)
            .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await loadWorkspaceAndConsumeInitialUnit() }
            } label: {
                Label(app.text(.commonRetry), systemImage: "arrow.clockwise")
                    .frame(minHeight: 44)
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .disabled(model.isLoading)
            .accessibilityIdentifier("property.retry-properties")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.hpLine))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("property.properties-unavailable")
    }

    private var emptyUnitsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(app.text(.propertyUnitEmptyTitle), systemImage: "door.left.hand.open")
                .font(.headline).foregroundStyle(Color.hpInk)
            Text(L10n.text(
                app.language,
                zh: "这套房产还没有单元。添加第一个单元后，即可管理照片、租客和维修记录。",
                en: "This property has no units yet. Add the first unit to manage photos, tenants, and maintenance."
            ))
            .font(.subheadline).foregroundStyle(Color.hpMuted)
            .fixedSize(horizontal: false, vertical: true)
            Button { activeSheet = .unit(nil, nil) } label: {
                Label(app.text(.propertyAddUnit), systemImage: "plus")
            }
            .buttonStyle(HPPrimaryButtonStyle())
            .disabled(model.isSaving || model.selectedProperty?.isArchived == true)
            .accessibilityIdentifier("property.empty-add-unit")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.hpLine))
    }

    private var unitsLoadingOrUnavailableCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.isLoading {
                ProgressView(app.text(.commonLoading))
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                Label(app.text(.propertyUnitsUnavailableTitle), systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(Color.hpAmber)
                Text(app.text(.propertyUnitsUnavailableMessage))
                    .font(.subheadline)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Task { await loadWorkspaceAndConsumeInitialUnit() }
                } label: {
                    Label(app.text(.commonRetry), systemImage: "arrow.clockwise")
                        .frame(minHeight: 44)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .disabled(model.isLoading)
                .accessibilityIdentifier("property.retry-units")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.hpLine))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("property.units-unavailable")
    }

    private var overviewSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            overviewFactsCard
            overviewUsageCard
            if !overviewNextSteps.isEmpty { overviewReadinessCard }
            overviewServicesCard
            if let propertyV2Data = propertyData as? PropertyV2DataServicing,
               let property = model.selectedProperty {
                NavigationLink {
                    PrivatePropertyDetailsView(propertyID: property.id, service: propertyV2Data, tokenProvider: tokenProvider)
                        .environmentObject(app)
                } label: {
                    HStack(spacing: 11) {
                        Image(systemName: "lock.shield.fill")
                            .foregroundStyle(Color.hpGreen)
                            .frame(width: 34, height: 34)
                            .background(Color.hpGreenSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.text(.propertyR7PrivateRecords)).font(.subheadline.weight(.semibold)).foregroundStyle(Color.hpInk)
                            Text(app.text(.propertyR7PrivateHint)).font(.caption2).foregroundStyle(Color.hpMuted)
                        }
                        Spacer()
                        if let purchaseDate = privateOverview?.purchasedOn ?? privateOverview?.purchaseYear.map(String.init) {
                            Text(PropertyDate.display(purchaseDate) ?? purchaseDate).font(.caption.weight(.semibold)).foregroundStyle(Color.hpMuted)
                        } else if privateOverviewLoadFailed {
                            Text(app.text(.propertyR7PrivateLoadFailed))
                                .font(.caption2).foregroundStyle(Color.hpAmber)
                                .multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.hpSubtle)
                    }
                    .padding(13)
                    .background(Color.hpPaper)
                    .clipShape(RoundedRectangle(cornerRadius: 15))
                    .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.hpLine.opacity(0.8)))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("property.private-details-entry")
            }
            Button {
                showAuditTimeline.toggle()
            } label: {
                Label(showAuditTimeline ? app.text(.propertyHideActivity) : app.text(.propertyShowActivity), systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .accessibilityIdentifier("property.activity-disclosure")
            if showAuditTimeline { timelineSection }
        }
        .task(id: "\(model.selectedPropertyId)|\(model.selectedUnitId)|\(model.didLoadUnits)") { await loadOverviewPhotos() }
        .task(id: model.selectedPropertyId) { await loadPrivateOverview() }
        .onReceive(NotificationCenter.default.publisher(for: .propertyPhotosDidChange)) { notification in
            guard let changedPropertyID = notification.userInfo?["propertyId"] as? String,
                  let changedUnitID = notification.userInfo?["unitId"] as? String,
                  changedPropertyID == model.selectedPropertyId,
                  changedUnitID == model.selectedUnitId else { return }
            Task { await loadOverviewPhotos() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .propertyServiceDataDidChange)) { _ in
            Task {
                await refreshServiceSummary()
                await loadPrivateOverview()
                await loadOverviewPhotos()
            }
        }
    }

    private var overviewFactsCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            overviewCardHeader(
                icon: "house.lodge.fill",
                title: app.text(.propertyR7Facts),
                subtitle: model.isWholeHomeLayout
                    ? app.text(.propertyR7FactsSubtitle)
                    : L10n.text(
                        app.language,
                        zh: "各 Unit 的户型汇总，以及房产建造与地块信息",
                        en: "Unit layout totals plus property building and lot details"
                    )
            )
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                if model.isWholeHomeLayout {
                    overviewFactTile(title: app.text(.propertyR7Bedrooms), value: model.selectedProperty?.bedrooms?.formatted(), icon: "bed.double.fill", identifier: "bedrooms") {
                        activeSheet = .property(model.selectedProperty, .bedrooms)
                    }
                    overviewFactTile(title: app.text(.propertyR7Bathrooms), value: model.selectedProperty?.bathrooms?.formatted(), icon: "bathtub.fill", identifier: "bathrooms") {
                        activeSheet = .property(model.selectedProperty, .bathrooms)
                    }
                    overviewFactTile(title: app.text(.propertyR7Area), value: model.selectedProperty?.squareFeet.map { "\($0.formatted()) sq ft" }, icon: "square.fill.text.grid.1x2", identifier: "area") {
                        activeSheet = .property(model.selectedProperty, .squareFeet)
                    }
                } else if !model.activeUnits.isEmpty {
                    overviewFactTile(title: app.text(.propertyR7Bedrooms), value: aggregateUnitNumber(\.bedrooms, format: { $0.formatted() }), icon: "bed.double.fill", identifier: "bedrooms") {
                        openUnitFact(.bedrooms)
                    }
                    overviewFactTile(title: app.text(.propertyR7Bathrooms), value: aggregateUnitNumber(\.bathrooms, format: { $0.formatted() }), icon: "bathtub.fill", identifier: "bathrooms") {
                        openUnitFact(.bathrooms)
                    }
                    overviewFactTile(title: app.text(.propertyR7Area), value: aggregateArea, icon: "square.fill.text.grid.1x2", identifier: "area") {
                        openUnitFact(.squareFeet)
                    }
                }
                overviewFactTile(title: app.text(.propertyR7YearBuilt), value: privateOverview?.yearBuilt.map(String.init), icon: "calendar", identifier: "year-built") {
                    openPrivateFact(.yearBuilt)
                }
                overviewFactTile(title: app.text(.propertyR7YearRenovated), value: privateOverview?.renovatedYear.map(String.init), icon: "paintbrush.fill", identifier: "year-renovated") {
                    openPrivateFact(.renovatedYear)
                }
                overviewFactTile(title: app.text(.propertyR7LotSize), value: privateOverview?.lotSquareFeet.map { "\($0.formatted()) sq ft" }, icon: "ruler.fill", identifier: "lot-size") {
                    openPrivateFact(.lotSize)
                }
            }
            if let address = model.selectedProperty?.addressSummary, !address.isEmpty {
                Label(address, systemImage: "mappin.and.ellipse")
                    .font(.caption).foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .hpCard(padding: 14)
    }

    private var overviewUsageCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 8) {
                overviewCardHeader(
                    icon: "person.2.fill",
                    title: app.text(.propertyR7Usage),
                    subtitle: app.text(model.isWholeHomeLayout ? .propertyR7UsageSubtitleHome : .propertyR7UsageSubtitle)
                )
                Spacer(minLength: 0)
                if !model.isWholeHomeLayout {
                    statusMenu(label: app.text(.propertyR7SetStatus), unit: nil)
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 44)
                }
            }
            if model.isWholeHomeLayout {
                Text(UIOverhaulCopy.text(
                    app.language,
                    zh: "这栋住宅直接以房产作为档案、服务和租赁范围，无需创建单元；租约状态可在“租赁”中查看。",
                    en: "Records, services and leases stay at the property level. No unit is needed; view lease status under Rental."
                ))
                .font(.subheadline)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("property.overview-whole-home-scope")
            } else if !model.isWholeHomeLayout && model.didLoadUnits && model.activeUnits.isEmpty {
                Text(app.text(.propertyR7NoUnits)).font(.subheadline).foregroundStyle(Color.hpMuted)
                Button(app.text(.propertyAddUnit)) { activeSheet = .unit(nil, nil) }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    .accessibilityIdentifier("property.overview-add-unit")
            } else {
                if model.isPropertyLevelScope {
                    Button {
                        selectSection(.maintenance)
                    } label: {
                        Label(
                            L10n.text(app.language, zh: "房产公共 / 全部服务", en: "Property-wide / all services"),
                            systemImage: "square.grid.2x2.fill"
                        )
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(HPSecondaryButtonStyle())
                    .accessibilityIdentifier("property.overview-property-services")
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 7)], spacing: 7) {
                    ForEach(overviewUsageCounts, id: \.0) { item in
                        HStack(alignment: .top, spacing: 5) {
                            Circle().fill(usageColor(item.0)).frame(width: 6, height: 6).padding(.top, 5)
                            Text("\(UIOverhaulCopy.usage(item.0, language: app.language)) \(item.1)")
                                .font(.caption2.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                        }
                        .foregroundStyle(Color.hpInk)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(minHeight: 30)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.hpCanvas)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                if !model.isPropertyLevelScope {
                    Button { selectSection(.units) } label: {
                        Label(app.text(.propertyR7OpenUnits), systemImage: "arrow.right.circle.fill")
                            .font(.caption.weight(.semibold)).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.hpGreen)
                    .accessibilityIdentifier("property.overview-manage-units")
                }
            }
            Text(app.text(.propertyR7StatusTenancyPriority))
                .font(.caption2).foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .hpCard(padding: 14)
    }

    private var overviewReadinessCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            overviewCardHeader(icon: "checklist", title: app.text(.propertyR7Readiness), subtitle: app.text(.propertyR7ReadinessSubtitle))
            ForEach(Array(overviewNextSteps.enumerated()), id: \.offset) { _, step in
                Button { step.action() } label: {
                    HStack(spacing: 9) {
                        Image(systemName: step.icon).foregroundStyle(Color.hpAmber).frame(width: 22)
                        Text(step.title).font(.caption.weight(.semibold)).foregroundStyle(Color.hpInk)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Color.hpSubtle)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .hpCard(padding: 14)
        .accessibilityIdentifier("property.overview-readiness")
    }

    private var overviewServicesCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                overviewCardHeader(icon: "square.grid.2x2.fill", title: app.text(.propertyR7Services), subtitle: app.text(.propertyR7ServicesSubtitle))
                Spacer()
                Button { selectSection(.maintenance) } label: {
                    Image(systemName: "chevron.right.circle.fill").font(.title3).foregroundStyle(Color.hpGreen)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(app.text(.propertyR7OpenServices))
                .accessibilityIdentifier("property.overview-maintenance")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                serviceCountTile(title: app.text(.propertyR7Assets), count: serviceSummary.counts.assets, icon: "wrench.and.screwdriver.fill")
                    .accessibilityIdentifier("property.overview-count.assets")
                serviceCountTile(title: app.text(.propertyR7Plans), count: serviceSummary.counts.plans, icon: "calendar.badge.clock")
                    .accessibilityIdentifier("property.overview-count.plans")
                serviceCountTile(title: app.text(.propertyR7Providers), count: serviceSummary.counts.providers, icon: "person.2.fill")
                    .accessibilityIdentifier("property.overview-count.providers")
                serviceCountTile(title: app.text(.propertyR7Requests), count: serviceSummary.counts.requests, icon: "doc.text.fill")
                    .accessibilityIdentifier("property.overview-count.requests")
            }
        }
        .hpCard(padding: 14)
    }

    private func overviewCardHeader(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).font(.caption.weight(.semibold)).foregroundStyle(Color.hpGreen)
                .frame(width: 30, height: 30).background(Color.hpGreenSoft)
                .clipShape(RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.hpInk)
                Text(subtitle).font(.caption2).foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func overviewFactTile(
        title: String,
        value: String?,
        icon: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Label(title, systemImage: icon)
                        .font(.caption2)
                        .foregroundStyle(Color.hpMuted)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if value == nil {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Color.hpSubtle)
                    }
                }
                Text(value ?? app.text(.propertyR7NotSet))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(value == nil ? Color.hpGreen : Color.hpInk)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
            .padding(10)
            .background(value == nil ? Color.hpGreenSoft.opacity(0.55) : Color.hpCanvas)
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .stroke(value == nil ? Color.hpGreen.opacity(0.18) : Color.clear, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(value ?? app.text(.propertyR7NotSet)), \(app.text(.propertyR7EditFactAccessibility))")
        .accessibilityHint(app.text(.propertyR7EditFactHint))
        .accessibilityIdentifier("property.overview-fact.\(identifier)")
    }

    private func openUnitFact(_ field: UnitFormField) {
        let candidates = model.activeUnits.filter { !$0.isArchived }
        if model.isWholeHomeLayout, let unit = model.selectedUnit ?? candidates.first {
            activeSheet = .unit(unit, field)
        } else if candidates.count == 1, let unit = candidates.first {
            activeSheet = .unit(unit, field)
        } else if !candidates.isEmpty {
            pendingUnitField = field
            unitPickerCandidates = candidates
        } else {
            activeSheet = .unit(nil, field)
        }
    }

    private func openPrivateFact(_ field: PrivateDetailField) {
        guard propertyData is PropertyV2DataServicing, model.selectedProperty != nil else { return }
        privateDetailTarget = field
    }

    private func serviceCountTile(title: String, count: Int?, icon: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.caption).foregroundStyle(Color.hpGreen)
            Text(count.map(String.init) ?? "—").font(.headline.weight(.bold)).foregroundStyle(Color.hpInk)
            Text(title).font(.caption2).foregroundStyle(Color.hpMuted).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, minHeight: 70)
        .background(Color.hpCanvas)
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .accessibilityLabel("\(title), \(count.map(String.init) ?? app.text(.propertyR7UnavailableCount))")
    }

    private func aggregateUnitNumber(_ keyPath: KeyPath<UnitRecord, Double?>, format: (Double) -> String) -> String? {
        let units = model.activeUnits
        return PropertyOverviewMetrics.completeSum(units.map { $0[keyPath: keyPath] }).map(format)
    }

    private var aggregateArea: String? {
        PropertyOverviewMetrics.areaTotal(for: model.activeUnits)
            .map { "\($0.formatted()) sq ft" }
    }

    private var overviewUsageCounts: [(UnitUsageState, Int)] {
        let counts = PropertyOverviewMetrics.usageCounts(for: model.activeUnits, resolve: resolvedUsage)
        return UnitUsageState.allCases.compactMap { state in
            guard let count = counts[state], count > 0 else { return nil }
            return (state, count)
        }
    }

    private func resolvedUsage(_ unit: UnitRecord) -> UnitUsageState {
        let membership = app.session.context.memberships(for: .landlord).first {
            $0.propertyId == unit.propertyId
        }
        return resolvedUsage(unit, membership: membership)
    }

    private func resolvedUsage(_ unit: UnitRecord, membership: Membership?) -> UnitUsageState {
        let activeTenancyID = membership?.unitId == unit.id
            ? (membership?.activeTenancyId ?? membership?.tenancyId)
            : membership?.unitSummaries.first(where: { $0.id == unit.id })?.activeTenancyId
        return UnitUsageState.resolve(
            activeTenancyId: activeTenancyID,
            usageMode: unit.usageMode
        )
    }

    private var usageChoices: [UnitUsageState] {
        [.rented, .rentalReady, .ownerOccupied, .unavailable, .unknown]
    }

    private func usageChoiceTitle(_ usage: UnitUsageState, hasActiveTenancy: Bool) -> String {
        if usage == .rented && hasActiveTenancy {
            return L10n.text(app.language, zh: "出租中（由有效租约管理）", en: "Rented (managed by active lease)")
        }
        return UIOverhaulCopy.usage(usage, language: app.language)
    }

    private func usageColor(_ usage: UnitUsageState) -> Color {
        switch usage {
        case .rented: Color.hpGreen
        case .rentalReady: Color.hpAmber
        case .ownerOccupied: Color.blue
        case .unavailable: Color.red
        case .unknown: Color.hpSubtle
        }
    }

    private struct OverviewNextStep {
        let icon: String
        let title: String
        let action: () -> Void
    }

    private var overviewNextSteps: [OverviewNextStep] {
        var steps: [OverviewNextStep] = []
        let unknown = model.activeUnits.filter { resolvedUsage($0) == .unknown }
        if !unknown.isEmpty {
            steps.append(OverviewNextStep(icon: "questionmark.circle.fill", title: app.text(.propertyR7UnknownStatusAction, replacing: ["count": "\(unknown.count)"])) {
                selectSection(.units)
            })
        }
        if model.isWholeHomeLayout, let property = model.selectedProperty {
            let firstMissing: PropertyFormField? = property.bedrooms == nil ? .bedrooms
                : property.bathrooms == nil ? .bathrooms
                : property.squareFeet == nil ? .squareFeet : nil
            if let firstMissing {
                steps.append(OverviewNextStep(icon: "ruler.fill", title: app.text(.propertyR7CompleteProfileAction)) {
                    activeSheet = .property(property, firstMissing)
                })
            }
        }
        if !model.isWholeHomeLayout,
           let unit = model.activeUnits.first(where: { !missingBasicDetails($0).isEmpty }) {
            let firstMissingField: UnitFormField = unit.bedrooms == nil ? .bedrooms : unit.bathrooms == nil ? .bathrooms : .squareFeet
            steps.append(OverviewNextStep(icon: "ruler.fill", title: app.text(.propertyR7CompleteProfileAction)) {
                if model.isWholeHomeLayout || model.activeUnits.count == 1 {
                    activeSheet = .unit(unit, firstMissingField)
                } else {
                    pendingUnitField = firstMissingField
                    unitPickerCandidates = model.activeUnits.filter { !$0.isArchived }
                }
            })
        }
        if !model.isWholeHomeLayout,
           let unit = model.selectedUnit,
           PropertyOverviewMetrics.shouldShowAddPhotoAction(
               serviceAvailable: propertyData is PropertyV2DataServicing,
               unit: unit,
               photos: overviewPhotosByUnit[unit.id]
           ) {
            steps.append(OverviewNextStep(icon: "photo.stack.fill", title: app.text(.propertyR7AddPhotoAction)) {
                if model.isWholeHomeLayout {
                    selectSection(.home)
                } else {
                    openUnit(unit)
                }
            })
        }
        if privateOverview == nil, !privateOverviewLoadFailed, propertyData is PropertyV2DataServicing {
            steps.append(OverviewNextStep(icon: "lock.shield.fill", title: app.text(.propertyR7PrivateAction)) {
                privateDetailTarget = .purchaseYear
            })
        }
        return Array(steps.prefix(3))
    }

    @ViewBuilder
    private func statusMenu(label: String, unit: UnitRecord?) -> some View {
        Menu {
            if let unit {
                unitStatusButtons(unit)
            } else if model.isWholeHomeLayout, let selected = model.selectedUnit {
                unitStatusButtons(selected)
            } else {
                ForEach(model.activeUnits) { candidate in
                    Menu(candidate.name) { unitStatusButtons(candidate) }
                }
            }
        } label: {
            Label(label, systemImage: "arrow.triangle.2.circlepath")
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier(unit == nil ? "property.overview-status-menu" : "property.unit-status-menu.\(unit!.id)")
        .disabled((unit == nil ? model.activeUnits.first : unit) == nil || model.isSaving)
    }

    @ViewBuilder
    private func unitStatusButtons(_ unit: UnitRecord) -> some View {
        ForEach(usageChoices, id: \.self) { usage in
            let hasActiveTenancy = app.session.context.memberships(for: .landlord).first {
                $0.propertyId == unit.propertyId
            }.flatMap { row in
                row.unitId == unit.id ? row.activeTenancyId : row.unitSummaries.first { $0.id == unit.id }?.activeTenancyId
            }?.isEmpty == false
            Button {
                Task {
                    if await model.setUsageMode(unit, mode: usage) { onMembershipChanged(nil) }
                }
            } label: {
                Label(usageChoiceTitle(usage, hasActiveTenancy: hasActiveTenancy), systemImage: resolvedUsage(unit) == usage ? "checkmark" : "circle")
            }
            .disabled(hasActiveTenancy && usage != .rented)
            .accessibilityIdentifier("property.usage.\(unit.id).\(usage.rawValue)")
        }
    }

    private func loadOverviewPhotos() async {
        guard let service = propertyData as? PropertyV2DataServicing,
              let propertyID = model.selectedPropertyId.nilIfEmpty,
              let unit = model.selectedUnit,
              !unit.isArchived else { return }
        let requestID = UUID()
        overviewPhotoRequestGeneration = requestID
        do {
            let token = try await tokenProvider()
            let rows = try await service.loadPhotos(propertyID: propertyID, unitID: unit.id, accessToken: token)
            guard !Task.isCancelled,
                  overviewPhotoRequestGeneration == requestID,
                  model.selectedPropertyId == propertyID,
                  model.selectedUnitId == unit.id,
                  rows.allSatisfy({ $0.propertyId == propertyID && $0.unitId == unit.id }) else { return }
            overviewPhotosByUnit[unit.id] = rows
        } catch {
            // Keep the last successful photo state. An unavailable photo request
            // must not be presented as proof that the unit has no photos.
        }
    }

    private func loadPrivateOverview() async {
        guard let service = propertyData as? PropertyV2DataServicing,
              let propertyID = model.selectedPropertyId.nilIfEmpty else {
            privateOverview = nil
            privateOverviewLoadFailed = false
            return
        }
        privateOverview = nil
        privateOverviewLoadFailed = false
        do {
            let record = try await service.loadPrivateDetails(propertyID: propertyID, accessToken: tokenProvider())
            guard !Task.isCancelled, model.selectedPropertyId == propertyID else { return }
            privateOverview = record
            privateOverviewLoadFailed = false
        } catch {
            guard !Task.isCancelled, model.selectedPropertyId == propertyID else { return }
            privateOverviewLoadFailed = true
        }
    }

    private var listingsService: (any MarketplaceAPIProviding)? {
        if let service = app.marketplaceService { return service }
        return try? MarketplaceAPI(tokenProvider: tokenProvider)
    }

    @ViewBuilder
    private var propertyListingsEntry: some View {
        if model.canManageTenantAccess,
           let property = model.selectedProperty,
           let service = listingsService {
            NavigationLink {
                LandlordListingsView(
                    service: service,
                    isSignedIn: true,
                    initialPropertyID: property.id,
                    onSignIn: { app.requestMarketplaceSignIn(listingID: nil) }
                )
                .environmentObject(app)
            } label: {
                PropertyV2NavigationEntry(
                    title: UIOverhaulCopy.text(app.language, zh: "招租房源与申请", en: "Listings & applications"),
                    subtitle: model.isWholeHomeLayout
                        ? UIOverhaulCopy.text(app.language, zh: "发布整套房源并查看申请", en: "Publish this whole home and review applications")
                        : UIOverhaulCopy.text(app.language, zh: "管理该房产下真实单元的房源与申请", en: "Manage listings and applications for real units in this property"),
                    systemImage: "megaphone.fill"
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("property.listings-entry")
        }
    }

    private var homeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            propertyListingsEntry

            if invitationData != nil, model.canManageTenantAccess, model.isWholeHomeLayout {
                tenantAccessEntry(unit: nil)
            }

            if let propertyV2Data = propertyData as? PropertyV2DataServicing,
               let property = model.selectedProperty {
                NavigationLink {
                    UnitPhotosView(propertyID: property.id, unit: nil, service: propertyV2Data, tokenProvider: tokenProvider)
                        .environmentObject(app)
                } label: {
                    PropertyV2NavigationEntry(
                        title: app.text(.propertyPhotosEntry),
                        subtitle: model.isWholeHomeLayout
                            ? app.text(.propertyPhotosEntrySubtitle)
                            : UIOverhaulCopy.text(app.language, zh: "仅管理房产公共照片；各 Unit 照片在 Unit 详情中", en: "Manage shared property photos only; Unit photos live in each Unit"),
                        systemImage: "photo.stack.fill"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("property.public-photos-entry")

                NavigationLink {
                    PrivatePropertyDetailsView(propertyID: property.id, service: propertyV2Data, tokenProvider: tokenProvider)
                        .environmentObject(app)
                } label: {
                    PropertyV2NavigationEntry(
                        title: app.text(.propertyPrivateEntry),
                        subtitle: app.text(.propertyPrivateSubtitle),
                        systemImage: "lock.shield.fill"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("property.home-private-details-entry")
            }

            if model.isWholeHomeLayout || model.isPropertyLevelScope {
                // Whole-home and explicit multi-unit public scope both use
                // nil unit_id. Only real Unit rows show unit photos/chips.
                Label(
                    model.isWholeHomeLayout
                        ? L10n.text(app.language, zh: "整套住宅档案", en: "Whole-home records")
                        : L10n.text(app.language, zh: "房产公共 / 全部档案", en: "Property-wide / shared records"),
                    systemImage: "building.2.fill"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.hpMuted)
                .accessibilityIdentifier("property.property-level-scope")
                Button {
                    showDetailedRecords.toggle()
                } label: {
                    Label(showDetailedRecords ? app.text(.propertyHideResidenceRecords) : app.text(.propertyShowResidenceRecords), systemImage: "list.bullet.rectangle")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier("property.details-disclosure")
                if showDetailedRecords { itemsSection }
                if !model.isWholeHomeLayout {
                    Button { selectSection(.units) } label: {
                        Label(app.text(.propertyR7OpenUnits), systemImage: "square.grid.2x2.fill")
                            .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(HPSecondaryButtonStyle())
                    .accessibilityIdentifier("property.home-open-units")
                }
            } else if let unit = model.selectedUnit, !model.isLoading {
                HStack(spacing: 10) {
                    Label(unit.name, systemImage: "key.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.hpInk)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button(app.text(.propertyR7OpenUnits)) { selectSection(.units) }
                        .font(.caption.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("property.home-open-units")
                }
                .padding(.horizontal, 13)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.hpLine))

                if let propertyV2Data = propertyData as? PropertyV2DataServicing {
                    unitPhotosEntry(unit, service: propertyV2Data)
                }
                if let profileVisibilityData, model.canManageTenantAccess {
                    profileVisibilityEntry(unit, service: profileVisibilityData)
                }
                Button {
                    showDetailedRecords.toggle()
                } label: {
                    Label(showDetailedRecords ? app.text(.propertyHideResidenceRecords) : app.text(.propertyShowResidenceRecords), systemImage: "list.bullet.rectangle")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier("property.details-disclosure")
                if showDetailedRecords { itemsSection }
            } else if !model.isLoading && !model.isWholeHomeLayout {
                Button { selectSection(.units) } label: {
                    Label(app.text(.propertyR7OpenUnits), systemImage: "square.grid.2x2.fill")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier("property.home-open-units")
            }

        }
    }

    private var unitsSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.text(.propertyUnits)).font(.headline)
                    if !model.isWholeHomeLayout {
                        Text(model.activeUnits.count == 1
                             ? app.text(.propertyR7SingleUnit)
                             : app.text(.propertyR7UnitsCount, replacing: ["count": "\(model.activeUnits.count)"]))
                            .font(.caption).foregroundStyle(Color.hpMuted)
                    }
                }
                Spacer()
                if !model.isWholeHomeLayout {
                    Button {
                        activeSheet = .unit(nil, nil)
                    } label: {
                        Label(app.text(.propertyAddUnit), systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    .disabled(model.selectedProperty == nil || model.selectedProperty?.isArchived == true || !model.didLoadUnits)
                    .accessibilityIdentifier("property.add-unit")
                }
            }
            ForEach(model.activeUnits) { unit in
                UnitRow(
                    unit: unit,
                    selected: unit.id == model.selectedUnitId,
                    app: app,
                    photoService: propertyData as? PropertyV2DataServicing,
                    tokenProvider: tokenProvider,
                    onSelect: { openUnit(unit) },
                    onEdit: { activeSheet = .unit(unit, nil) },
                    onDelete: { pendingDeletion = .unit(unit) },
                    onStatus: { mode in
                        Task {
                            if await model.setUsageMode(unit, mode: mode) { onMembershipChanged(nil) }
                        }
                    },
                    onArchive: { confirmingArchive = .unit(unit) },
                    onRestore: {
                        Task {
                            var draft = UnitDraft(record: unit)
                            _ = await model.updateUnit(unit, draft: draft, archived: false)
                            onMembershipChanged(nil)
                        }
                    }
                )
            }
            if !model.isWholeHomeLayout {
                Button {
                    Task {
                        await model.selectPropertyLevel()
                        selectSection(.maintenance)
                    }
                } label: {
                    Label(
                        L10n.text(app.language, zh: "房产公共 / 全部服务", en: "Property-wide / all services"),
                        systemImage: "square.grid.2x2.fill"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .disabled(model.selectedProperty == nil || model.isLoading)
                .accessibilityIdentifier("property.open-property-level-services")
            }
        }
    }

    @ViewBuilder
    private var archivedUnitsSection: some View {
        if !model.archivedUnits.isEmpty {
            DisclosureGroup {
                ForEach(model.archivedUnits) { unit in
                    UnitRow(
                        unit: unit,
                        selected: false,
                        app: app,
                        photoService: propertyData as? PropertyV2DataServicing,
                        tokenProvider: tokenProvider,
                        onSelect: {},
                        onEdit: { activeSheet = .unit(unit, nil) },
                        onDelete: { pendingDeletion = .unit(unit) },
                        onStatus: { _ in },
                        onArchive: {},
                        onRestore: {
                            Task {
                                var draft = UnitDraft(record: unit)
                                _ = await model.updateUnit(unit, draft: draft, archived: false)
                                onMembershipChanged(nil)
                            }
                        }
                    )
                }
            } label: {
                Text("\(app.text(.propertyArchivedUnits)) (\(model.archivedUnits.count))")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .tint(Color.hpMuted)
            .accessibilityIdentifier("property.archived-units")
        }
    }

    private func loadWorkspaceAndConsumeInitialUnit() async {
        let loaded = await model.load()
        consumeInitialUnitIfReady(loaded: loaded)
    }

    private func selectSection(_ section: WorkspaceSection) {
        pendingInitialUnitID = nil
        selectedSection = section
        if section != .units { showUnitHome = false }
    }

    private func consumeInitialUnitIfReady(loaded: Bool) {
        guard loaded, pendingInitialUnitID != nil,
              initialPropertyID == nil || initialPropertyID == model.selectedPropertyId else { return }
        if model.isWholeHomeLayout {
            pendingInitialUnitID = nil
            selectedSection = .overview
            showUnitHome = false
            return
        }
        guard let targetUnitID = pendingInitialUnitID,
              let initialUnit = model.selectedUnit,
              initialUnit.id == targetUnitID,
              initialUnit.id == model.selectedUnitId else { return }
        pendingInitialUnitID = nil
        selectedSection = .units
        showUnitHome = true
    }

    private func openUnit(_ unit: UnitRecord) {
        pendingInitialUnitID = nil
        Task {
            if unit.id != model.selectedUnitId { await model.selectUnit(unit) }
            guard model.selectedUnit?.id == unit.id else { return }
            showUnitHome = true
        }
    }

    private func tenantAccessEntry(unit: UnitRecord?) -> some View {
        let isWholeHome = unit == nil && model.isWholeHomeLayout
        let scopeName = unit?.name ?? model.selectedProperty?.name
        return NavigationLink {
            if let invitationData {
                TenantAccessView(
                    propertyId: model.selectedPropertyId,
                    unitId: unit?.id,
                    unitName: scopeName,
                    propertyName: model.selectedProperty?.name ?? "",
                    service: invitationData,
                    auth: app.session.auth,
                    tokenProvider: tokenProvider,
                    onLifecycleChange: { onMembershipChanged(nil) }
                )
                .environmentObject(app)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.badge.key.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color.hpGreen)
                    .frame(width: 38, height: 38)
                    .background(Color.hpGreenSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.text(.invitationTitle))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.hpInk)
                    Text(isWholeHome
                         ? L10n.text(app.language, zh: "整套住宅直接邀请租客，无需创建单元", en: "Invite tenants to the whole home without creating a unit")
                         : app.text(.invitationUnitEntrySubtitle))
                        .font(.caption2)
                        .foregroundStyle(Color.hpMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    if let scopeName {
                        Text(scopeName)
                            .font(.caption2)
                            .foregroundStyle(Color.hpSubtle)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.hpSubtle)
            }
            .padding(15)
            .background(Color.hpPaper)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.hpLine))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("property.tenant-access")
    }

    private func profileVisibilityEntry(_ unit: UnitRecord, service: ProfileVisibilityDataServicing) -> some View {
        NavigationLink {
            ProfileVisibilityView(
                propertyId: unit.propertyId,
                unitId: unit.id,
                unitName: unit.name,
                initialTenancyId: initialTenancyId,
                service: service,
                tokenProvider: tokenProvider
            )
            .environmentObject(app)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "eye.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color.hpGreen)
                    .frame(width: 38, height: 38)
                    .background(Color.hpGreenSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.text(.visibilityTitle))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.hpInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(app.text(.visibilitySubtitle))
                        .font(.caption2)
                        .foregroundStyle(Color.hpMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.hpSubtle)
            }
            .padding(15)
            .background(Color.hpPaper)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.hpLine))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("property.profile-visibility")
    }

    private var itemsSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(app.text(.propertyDetails)).font(.headline)
                Spacer()
                Button {
                    activeSheet = .item(nil)
                } label: {
                    Label(app.text(.propertyAddItem), systemImage: "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                }
                .accessibilityIdentifier("property.add-item")
            }
            Label(app.text(.propertyPrivateSharingNote), systemImage: "lock.shield.fill")
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.hpGreenSoft.opacity(0.55))
                .clipShape(RoundedRectangle(cornerRadius: 11))

            unitContentStatus(
                emptyText: app.text(.propertyNoItems),
                isEmpty: model.visibleItems.isEmpty,
                retryIdentifier: "property.retry-unit-content",
                errorIdentifier: "property.unit-content-error"
            )
            if model.didLoadUnitContent {
                ForEach(model.visibleItems) { item in
                    itemCard(item)
                }
                if !model.archivedItems.isEmpty {
                    DisclosureGroup {
                        ForEach(model.archivedItems) { item in
                            archivedItemRow(item)
                        }
                    } label: {
                        Text("\(app.text(.propertyArchived)) (\(model.archivedItems.count))").font(.caption.weight(.semibold))
                    }
                    .tint(Color.hpMuted)
                }
            }
        }
    }

    @ViewBuilder
    private func unitContentStatus(
        emptyText: String,
        isEmpty: Bool,
        retryIdentifier: String,
        errorIdentifier: String
    ) -> some View {
        let scopeError = (!model.didLoadProperties || !model.didLoadUnits) ? model.error : nil
        if let contentError = model.unitContentError ?? scopeError {
            VStack(alignment: .leading, spacing: 9) {
                Text(PropertyV2Copy.message(for: contentError, app: app))
                    .font(.caption)
                    .foregroundStyle(Color.hpAmber)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Task { await loadWorkspaceAndConsumeInitialUnit() }
                } label: {
                    Label(app.text(.commonRetry), systemImage: "arrow.clockwise")
                        .frame(minHeight: 44)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .disabled(model.isLoading)
                .accessibilityIdentifier(retryIdentifier)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.hpAmber.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(errorIdentifier)
        } else if !model.didLoadUnitContent && !model.isLoading {
            VStack(alignment: .leading, spacing: 9) {
                Text(app.text(.propertyLoadError))
                    .font(.caption)
                    .foregroundStyle(Color.hpAmber)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Task { await loadWorkspaceAndConsumeInitialUnit() }
                } label: {
                    Label(app.text(.commonRetry), systemImage: "arrow.clockwise")
                        .frame(minHeight: 44)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier(retryIdentifier)
            }
            .accessibilityIdentifier(errorIdentifier)
        } else if !model.didLoadUnitContent {
            HStack(spacing: 9) {
                ProgressView()
                Text(app.text(.commonLoading))
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        } else if isEmpty {
            Text(emptyText)
                .font(.caption)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
        }
    }

    private func itemCard(_ item: ProfileItemRecord) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: categoryIcon(item.categoryValue))
                    .foregroundStyle(Color.hpGreen)
                    .frame(width: 30, height: 30)
                    .background(Color.hpGreenSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.text(categoryCopy(item.categoryValue)))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.hpMuted)
                    Text(item.title).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Menu {
                    Button(app.text(.commonEdit)) { activeSheet = .item(item) }
                    Button(app.text(.commonArchive)) { confirmingArchive = .item(item) }
                    Button(app.text(.propertyR7DeleteItem), role: .destructive) { pendingDeletion = .item(item) }
                        .accessibilityIdentifier("property.r7.deleteItem")
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("property.item-menu.\(item.id)")
            }
            if !item.body.isEmpty {
                Text(item.body)
                    .font(.caption)
                    .foregroundStyle(Color.hpInk)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            attachmentsSection(for: item)
        }
        .hpCard(padding: 15)
    }

    private func attachmentsSection(for item: ProfileItemRecord) -> some View {
        let itemAttachments = model.attachments.filter { $0.profileItemId == item.id && !$0.isArchived }
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                Text(app.text(.propertyAttachments)).font(.caption2.weight(.bold))
                Spacer()
                if model.isUploading && selectedItemForAttachment?.id == item.id {
                    ProgressView().controlSize(.small)
                    Text(app.text(.propertyUploading)).font(.caption2).foregroundStyle(Color.hpMuted)
                } else {
                    Button(app.text(.propertyAddAttachment)) {
                        selectedItemForAttachment = item
                        showAttachmentTypeChoice = true
                    }
                    .font(.caption2.weight(.semibold))
                }
            }
            if itemAttachments.isEmpty {
                Text(app.text(.propertyNoAttachments)).font(.caption2).foregroundStyle(Color.hpSubtle)
            }
            ForEach(itemAttachments) { attachment in
                HStack(spacing: 8) {
                    Image(systemName: attachment.isPDF ? "doc.fill" : "photo.fill").foregroundStyle(Color.hpMuted)
                    Text(attachment.originalName).font(.caption2).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(app.text(.propertyOpenAttachment)) { open(attachment) }
                        .font(.caption2.weight(.semibold))
                    Menu {
                        Button(app.text(.commonArchive)) { confirmingArchive = .attachment(attachment) }
                        Button(app.text(.propertyR7DeleteAttachment), role: .destructive) { pendingDeletion = .attachment(attachment) }
                    } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }
                        .font(.caption2)
                        .accessibilityLabel(app.text(.commonMore))
                        .accessibilityIdentifier("property.attachment-menu.\(attachment.id)")
                }
            }
            Text(app.text(.propertyAttachmentHint)).font(.system(size: 9)).foregroundStyle(Color.hpSubtle)
        }
    }

    private func archivedItemRow(_ item: ProfileItemRecord) -> some View {
        HStack {
            Text(item.title).font(.caption).foregroundStyle(Color.hpMuted).lineLimit(1)
            Spacer()
            Button(app.text(.commonRestore)) {
                Task { _ = await model.updateItem(item, draft: ProfileItemDraft(record: item), archived: false) }
            }
            .font(.caption.weight(.semibold))
        }
        .padding(.vertical, 5)
    }

    private var timelineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(app.text(.propertyTimeline)).font(.headline)
            unitContentStatus(
                emptyText: app.text(.propertyTimelineEmpty),
                isEmpty: model.audit.isEmpty,
                retryIdentifier: "property.retry-audit",
                errorIdentifier: "property.audit-content-error"
            )
            if model.didLoadUnitContent {
                ForEach(model.audit.prefix(8)) { event in
                    HStack(alignment: .top, spacing: 9) {
                        Circle().fill(Color.hpGreen.opacity(0.55)).frame(width: 6, height: 6).padding(.top, 5)
                        Text(timelineText(event)).font(.caption2).foregroundStyle(Color.hpMuted).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                    }
                }
            }
        }
        .hpCard(padding: 16)
    }

    private func errorPanel(_ error: PropertyWorkbenchError) -> some View {
        Label(app.text(Self.copyKey(for: error)), systemImage: "exclamationmark.triangle.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color(hex: 0x9b3b32))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: 0xfbecea))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityIdentifier("property.error")
    }

    private var deletionMessage: String {
        switch pendingDeletion {
        case .property: return app.text(.propertyR7DeletePropertyMessage)
        case .unit: return app.text(.propertyR7DeleteUnitMessage)
        case .item: return app.text(.propertyR7DeleteItemMessage)
        case .attachment: return app.text(.propertyR7DeleteAttachmentMessage)
        case .none: return ""
        }
    }

    private var deletionBlockMessage: String {
        guard let result = model.deletionBlock else { return app.text(.propertyR7DeleteBlockedUnknown) }
        if result.isLastUnit { return app.text(.propertyR7DeleteBlockedLastUnit) }
        if result.isBlockedByHistory {
            let names = result.dependencies.map { dependency in
                let key = CopyKey(rawValue: "property.r7.dependency.\(dependency.table)") ?? .propertyR7DependencyOther
                return "\(app.text(key)) (\(dependency.count))"
            }.joined(separator: "、")
            return app.text(.propertyR7DeleteBlockedHistory, replacing: ["items": names])
        }
        return app.text(.propertyR7DeleteBlockedUnknown)
    }

    private func performDeletion(_ action: ArchiveAction) async {
        pendingDeletion = nil
        switch action {
        case let .property(property):
            if await model.deleteProperty(property), model.didDeleteSelectedProperty {
                onMembershipChanged(nil)
                dismiss()
            }
        case let .unit(unit):
            if await model.deleteUnit(unit), model.selectedPropertyId == unit.propertyId {
                onMembershipChanged(nil)
            }
        case let .item(item):
            _ = await model.deleteItem(item)
        case let .attachment(attachment):
            _ = await model.deleteAttachment(attachment)
        }
    }

    private var archiveMessage: String {
        switch confirmingArchive {
        case .property: return app.text(.propertyArchivePropertyBody)
        case .unit: return app.text(.propertyArchiveUnitBody)
        case .item, .attachment: return app.text(.propertyPrivateNote)
        case .none: return ""
        }
    }

    private func archiveButtonTitle(_ action: ArchiveAction) -> String {
        switch action {
        case .property: return app.text(.propertyArchiveProperty)
        case .unit: return app.text(.propertyArchiveUnit)
        case .item: return app.text(.propertyArchiveItem)
        case .attachment: return app.text(.commonArchive)
        }
    }

    private func performArchive(_ action: ArchiveAction) {
        Task {
            switch action {
            case let .property(property):
                _ = await model.updateProperty(draft: PropertyDraft(record: property), archived: true)
            case let .unit(unit):
                var draft = UnitDraft(record: unit)
                _ = await model.updateUnit(unit, draft: draft, archived: true)
                onMembershipChanged(nil)
            case let .item(item):
                _ = await model.updateItem(item, draft: ProfileItemDraft(record: item), archived: true)
            case let .attachment(attachment):
                await model.archiveAttachment(attachment, archived: true)
            }
            confirmingArchive = nil
        }
    }

    private func open(_ attachment: AttachmentRecord) {
        Task {
            do {
                let url = try await model.signedURL(for: attachment)
                await UIApplication.shared.open(url)
            } catch {
                attachmentError = app.text(.propertyLoadError)
            }
        }
    }

    private func loadPhoto(_ selection: PhotosPickerItem, item: ProfileItemRecord) async {
        defer { photoSelection = nil; selectedItemForAttachment = nil }
        do {
            guard let data = try await selection.loadTransferable(type: Data.self) else {
                attachmentError = app.text(.propertyFileUnreadable); return
            }
            let normalized = normalizePhoto(data)
            let file = AttachmentFile(data: normalized.data, originalName: "photo.\(fileExtension(normalized.mime))", mimeType: normalized.mime)
            await upload(file, item: item)
        } catch {
            attachmentError = app.text(.propertyFileUnreadable)
        }
    }

    private func loadPickedFile(_ result: Result<[URL], Error>, item: ProfileItemRecord) async {
        defer { selectedItemForAttachment = nil }
        do {
            guard let url = try result.get().first, url.startAccessingSecurityScopedResource() else {
                attachmentError = app.text(.propertyFileUnreadable); return
            }
            defer { url.stopAccessingSecurityScopedResource() }
            let data = try Data(contentsOf: url)
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            let normalizedMime = AttachmentFile.supportedMIMETypes.contains(mime) ? mime : "application/octet-stream"
            let file = AttachmentFile(data: data, originalName: url.lastPathComponent, mimeType: normalizedMime)
            await upload(file, item: item)
        } catch {
            attachmentError = app.text(.propertyFileUnreadable)
        }
    }

    private func upload(_ file: AttachmentFile, item: ProfileItemRecord) async {
        if let invalid = AttachmentFile.validate(data: file.data, mimeType: file.mimeType) {
            attachmentError = app.text(Self.copyKey(for: .attachment(invalid)))
            return
        }
        let success = await model.addAttachment(to: item, file: file)
        if !success, let error = model.error { attachmentError = app.text(Self.copyKey(for: error)) }
    }

    private func normalizePhoto(_ data: Data) -> (data: Data, mime: String) {
        if preferredImageMIME(data) != "application/octet-stream" {
            return (data, preferredImageMIME(data))
        }
        guard let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.86) else {
            return (data, "application/octet-stream")
        }
        return (jpeg, "image/jpeg")
    }

    private func preferredImageMIME(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4e, 0x47]) { return "image/png" }
        if bytes.starts(with: [0xff, 0xd8, 0xff]) { return "image/jpeg" }
        if data.count >= 12, data.starts(with: Data("RIFF".utf8)), data[8...11] == Data("WEBP".utf8) { return "image/webp" }
        return "application/octet-stream"
    }

    private func fileExtension(_ mime: String) -> String {
        switch mime { case "image/png": return "png"; case "image/webp": return "webp"; default: return "jpg" }
    }

    private func timelineText(_ event: AuditEventRecord) -> String {
        let action: CopyKey
        if event.action.hasSuffix(".created") { action = .propertyActionCreated }
        else if event.action.hasSuffix(".archived") { action = .propertyActionArchived }
        else if event.action.hasSuffix(".updated") { action = .propertyActionUpdated }
        else { action = .propertyActionRestored }
        let entity = event.entityType == "attachment" ? app.text(.propertyEntityAttachment) : app.text(.propertyEntityProfile)
        return "\(entity) · \(app.text(action))"
    }

    private func categoryIcon(_ category: ProfileCategory) -> String {
        switch category {
        case .checkIn: return "door.left.hand.open"
        case .checkOut: return "arrow.right.square"
        case .parkingAccess: return "car.fill"
        case .utilities: return "bolt.fill"
        case .internet: return "wifi"
        case .appliances: return "washer.fill"
        case .instructions: return "list.bullet.rectangle"
        case .warranty: return "checkmark.seal.fill"
        case .maintenance: return "wrench.and.screwdriver.fill"
        case .financial: return "dollarsign.circle.fill"
        case .privateNote: return "eye.slash.fill"
        case .other: return "folder.fill"
        }
    }

    private func categoryCopy(_ category: ProfileCategory) -> CopyKey {
        switch category {
        case .checkIn: return .propertyCategoryCheckIn
        case .checkOut: return .propertyCategoryCheckOut
        case .parkingAccess: return .propertyCategoryParking
        case .utilities: return .propertyCategoryUtilities
        case .internet: return .propertyCategoryInternet
        case .appliances: return .propertyCategoryAppliances
        case .instructions: return .propertyCategoryInstructions
        case .warranty: return .propertyCategoryWarranty
        case .maintenance: return .propertyCategoryMaintenance
        case .financial: return .propertyCategoryFinancial
        case .privateNote: return .propertyCategoryPrivate
        case .other: return .propertyCategoryOther
        }
    }

    static func copyKey(for error: PropertyWorkbenchError) -> CopyKey {
        switch error {
        case .configuration: return .propertyConfigurationError
        case .network: return .propertyNetworkError
        case .server: return .propertyLoadError
        case .invalidResponse: return .propertyServerResponseError
        case .forbidden: return .propertyForbiddenError
        case .scope: return .propertyScopeError
        case .cancelled: return .propertyLoadError
        case .invalidName: return .propertyNameError
        case .invalidAddress: return .propertyAddressError
        case .invalidBedrooms: return .propertyBedroomsError
        case .invalidBathrooms: return .propertyBathroomsError
        case .invalidSquareFeet: return .propertySquareFeetError
        case .invalidItemTitle: return .propertyTitleError
        case .invalidItemBody: return .propertyBodyError
        case .invalidItemSortOrder: return .propertySortOrderError
        case .multipleUnitsPreventWholeHome: return .propertyLayoutMultipleUnitsError
        case .invalid: return .galleryErrorBody
        case .invalidPhoto: return .propertyPhotoLoadError
        case .invalidPrivateDetails: return .propertyPrivateRecords
        case .invalidAsset: return .propertyAssetsTitle
        case let .attachment(reason):
            switch reason {
            case .empty: return .propertyFileEmpty
            case .tooLarge: return .propertyFileTooLarge
            case .unsupportedType: return .propertyFileType
            case .unreadable: return .propertyFileUnreadable
            }
        }
    }
}

private struct UnitRow: View {
    let unit: UnitRecord
    let selected: Bool
    let app: AppModel
    let photoService: PropertyV2DataServicing?
    let tokenProvider: () async throws -> String
    let onSelect: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onStatus: (UnitUsageState) -> Void
    let onArchive: () -> Void
    let onRestore: () -> Void
    @State private var image: UIImage?
    @State private var loadGeneration = 0

    var body: some View {
        HStack(spacing: 11) {
            Button(action: onSelect) {
                HStack(spacing: 11) {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 62, height: 58)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .accessibilityLabel(Text(app.text(.propertyPhotosEntry)))
                            .accessibilityIdentifier("property.unit-photo.\(unit.id)")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            if image == nil {
                                Image(systemName: unit.isArchived ? "archivebox" : "house")
                                    .font(.caption)
                                    .foregroundStyle(selected ? Color.hpGreen : Color.hpMuted)
                            }
                            Text(unit.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.hpInk)
                                .lineLimit(2)
                        }
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(Color.hpMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(unit.isArchived)
            .accessibilityIdentifier("property.unit.\(unit.id)")
            Menu {
                Button(app.text(.commonEdit), action: onEdit)
                if !unit.isArchived {
                    Menu(app.text(.propertyR7SetStatus)) {
                        ForEach([UnitUsageState.rented, .rentalReady, .ownerOccupied, .unavailable, .unknown], id: \.self) { usage in
                            Button(UIOverhaulCopy.usage(usage, language: app.language)) { onStatus(usage) }
                        }
                    }
                }
                if unit.isArchived { Button(app.text(.commonRestore), action: onRestore) }
                else { Button(app.text(.commonArchive), action: onArchive) }
                Button(app.text(.propertyR7DeleteUnit), role: .destructive, action: onDelete)
                    .accessibilityIdentifier("property.r7.deleteUnit")
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.hpMuted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("property.unit-menu.\(unit.id)")
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(selected ? Color.hpGreenSoft.opacity(0.52) : Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(selected ? Color.hpGreen.opacity(0.30) : Color.hpLine.opacity(0.75)))
        .task(id: unit.id) { await loadPhoto() }
        .onReceive(NotificationCenter.default.publisher(for: .propertyPhotosDidChange)) { notification in
            guard let changedUnitID = notification.userInfo?["unitId"] as? String,
                  changedUnitID == unit.id else { return }
            Task { await loadPhoto(force: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .propertyCoverCacheDidClear)) { _ in
            UnitRowImageCache.shared.removeAll()
            Task { await loadPhoto() }
        }
    }

    private func loadPhoto(force: Bool = false) async {
        loadGeneration += 1
        let generation = loadGeneration
        image = nil
        guard !unit.isArchived, let photoService,
              let token = try? await tokenProvider(),
              let photos = try? await photoService.loadPhotos(
                propertyID: unit.propertyId, unitID: unit.id, accessToken: token
              ),
              let cover = UnitPhotoCover.selection(from: photos) else { return }
        if !force, let cached = UnitRowImageCache.shared.image(for: cover.id) {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            image = cached
            return
        }
        guard !Task.isCancelled, generation == loadGeneration else { return }
        guard let data = try? await photoService.downloadPhotoData(
            bucket: "home-photos", storagePath: cover.storagePath,
            unitID: unit.id, accessToken: token
        ), let downloaded = Self.downsample(data: data),
              !Task.isCancelled, generation == loadGeneration else { return }
        UnitRowImageCache.shared.set(downloaded, for: cover.id)
        image = downloaded
    }

    private static func downsample(data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 240,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private var summary: String {
        var parts: [String] = []
        if let bedrooms = unit.bedrooms { parts.append("\(bedrooms.formatted()) bd") }
        if let bathrooms = unit.bathrooms { parts.append("\(bathrooms.formatted()) ba") }
        if let feet = unit.squareFeet { parts.append("\(feet) sq ft") }
        parts.append(app.text(unit.isArchived ? .propertyArchived : statusKey))
        return parts.joined(separator: " · ")
    }

    private var statusKey: CopyKey {
        switch unit.status {
        case "occupied": return .propertyStatusOccupied
        case "unavailable": return .propertyStatusUnavailable
        default: return .propertyStatusAvailable
        }
    }
}

@MainActor
private final class UnitRowImageCache {
    static let shared = UnitRowImageCache()
    private let cache = NSCache<NSString, UIImage>()
    private init() {}

    func image(for id: String) -> UIImage? { cache.object(forKey: id as NSString) }
    func set(_ image: UIImage, for id: String) { cache.setObject(image, forKey: id as NSString) }
    func removeAll() { cache.removeAllObjects() }
}

enum PropertyFormField: String {
    case name, bedrooms, bathrooms, squareFeet
}

private enum PropertyFormFocus: Hashable {
    case name, address1, address2, city, state, postalCode, country, bedrooms, bathrooms, squareFeet
}

struct PropertyFormView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PropertyDraft
    @State private var rentalIntent: PropertyRentalIntent?
    @State private var didAttemptSave = false
    @State private var closeGuard = UnsavedFormCloseGuard()
    @FocusState private var focusedField: PropertyFormFocus?
    private let targetField: PropertyFormField?
    private let initialDraft: PropertyDraft
    private let initialIntent: PropertyRentalIntent?
    let isEditing: Bool
    let isSaving: Bool
    let serverError: String?
    let onSave: (PropertyDraft, PropertyRentalSetup) -> Void

    init(
        draft: PropertyDraft,
        targetField: PropertyFormField? = nil,
        isEditing: Bool,
        isSaving: Bool = false,
        serverError: String? = nil,
        onSave: @escaping (PropertyDraft, PropertyRentalSetup) -> Void
    ) {
        _draft = State(initialValue: draft)
        _rentalIntent = State(initialValue: draft.rentalIntent ?? (isEditing ? nil : .undecided))
        self.targetField = targetField
        initialDraft = draft
        initialIntent = draft.rentalIntent ?? (isEditing ? nil : .undecided)
        self.isEditing = isEditing
        self.isSaving = isSaving
        self.serverError = serverError
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let serverError {
                        Label(serverError, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(Color.hpRed)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.hpRed.opacity(0.07))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .accessibilityIdentifier("property.form.error")
                    }

                    formSection(app.text(.propertySectionEssentials), icon: "house.fill") {
                        VStack(spacing: 11) {
                            formField(app.text(.propertyName), required: true) {
                                TextField(app.text(.propertyNamePlaceholder), text: $draft.name)
                                    .textInputAutocapitalization(.words)
                                    .focused($focusedField, equals: .name)
                                    .accessibilityIdentifier("property.form.name")
                            }
                            if didAttemptSave && draft.validationError == .name {
                                Text(app.text(.propertyNameError))
                                    .font(.caption2)
                                    .foregroundStyle(Color(hex: 0x9b3b32))
                                    .accessibilityIdentifier("property.form.name-error")
                            }
                            formField(app.text(.propertyType)) {
                                Picker(app.text(.propertyType), selection: $draft.propertyType) {
                                    ForEach(propertyTypes, id: \.self) { value in
                                        Text(app.text(typeKey(value))).tag(value)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("property.form.type")
                            }
                        }
                    }

                    formSection(app.text(.propertySectionAddressOptional), icon: "mappin.and.ellipse") {
                        VStack(spacing: 9) {
                            Text(app.text(.propertyAddressOptionalHint))
                                .font(.caption2)
                                .foregroundStyle(Color.hpMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            TextField(app.text(.propertyAddressLine1), text: $draft.addressLine1)
                                .textContentType(.streetAddressLine1)
                                .textInputAutocapitalization(.words)
                                .textFieldStyle(RoundedBorderTextFieldStyle())
                                .focused($focusedField, equals: .address1)
                                .accessibilityIdentifier("property.form.address-line1")
                            TextField(app.text(.propertyAddressLine2), text: $draft.addressLine2)
                                .textContentType(.streetAddressLine2)
                                .textInputAutocapitalization(.words)
                                .textFieldStyle(RoundedBorderTextFieldStyle())
                                .focused($focusedField, equals: .address2)
                            HStack(spacing: 9) {
                                TextField(app.text(.propertyCity), text: $draft.city)
                                    .textContentType(.addressCity)
                                    .textFieldStyle(RoundedBorderTextFieldStyle())
                                    .focused($focusedField, equals: .city)
                                    .accessibilityIdentifier("property.form.city")
                                TextField(app.text(.propertyState), text: $draft.state)
                                    .textContentType(.addressState)
                                    .textFieldStyle(RoundedBorderTextFieldStyle())
                                    .focused($focusedField, equals: .state)
                                    .frame(maxWidth: 110)
                            }
                            HStack(spacing: 9) {
                                TextField(app.text(.propertyPostalCode), text: $draft.postalCode)
                                    .textContentType(.postalCode)
                                    .keyboardType(.numbersAndPunctuation)
                                    .textFieldStyle(RoundedBorderTextFieldStyle())
                                    .focused($focusedField, equals: .postalCode)
                                TextField(app.text(.propertyCountryCode), text: $draft.country)
                                    .textContentType(.countryName)
                                    .textInputAutocapitalization(.characters)
                                    .textFieldStyle(RoundedBorderTextFieldStyle())
                                    .focused($focusedField, equals: .country)
                                    .frame(maxWidth: 80)
                            }
                        }
                    }

                    if draft.layoutMode == .wholeHome {
                        formSection(app.text(.propertyDetails), icon: "house.lodge.fill") {
                            VStack(spacing: 11) {
                                formField(app.text(.propertyBedrooms)) {
                                    TextField(app.text(.propertyR7NotSet), text: $draft.bedrooms)
                                        .keyboardType(.decimalPad)
                                        .focused($focusedField, equals: .bedrooms)
                                        .accessibilityIdentifier("property.form.bedrooms")
                                }
                                formField(app.text(.propertyBathrooms)) {
                                    TextField(app.text(.propertyR7NotSet), text: $draft.bathrooms)
                                        .keyboardType(.decimalPad)
                                        .focused($focusedField, equals: .bathrooms)
                                        .accessibilityIdentifier("property.form.bathrooms")
                                }
                                formField(app.text(.propertySquareFeet)) {
                                    TextField(app.text(.propertyR7NotSet), text: $draft.squareFeet)
                                        .keyboardType(.numberPad)
                                        .focused($focusedField, equals: .squareFeet)
                                        .accessibilityIdentifier("property.form.square-feet")
                                }
                                if didAttemptSave, let message = numericValidationMessage {
                                    Text(message)
                                        .font(.caption2)
                                        .foregroundStyle(Color(hex: 0x9b3b32))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .accessibilityIdentifier("property.form.numeric-error")
                                }
                            }
                        }
                    }

                    formSection(
                        app.text(.propertyRentalSetup),
                        icon: "key.horizontal.fill",
                        badge: app.text(.propertyRentalPlanOptionalBadge)
                    ) {
                        VStack(alignment: .leading, spacing: 9) {
                            // Eagerly instantiate all four choices. LazyVGrid
                            // omits off-screen nodes from the accessibility
                            // hierarchy, making XCUITest/VoiceOver discovery
                            // depend on the owner manually scrolling first.
                            VStack(spacing: 8) {
                                HStack(spacing: 8) {
                                    rentalIntentButton(.undecided)
                                    rentalIntentButton(.wholeHome)
                                }
                                HStack(spacing: 8) {
                                    rentalIntentButton(.multiUnit)
                                    rentalIntentButton(.notRenting)
                                }
                            }
                            Text(rentalIntentHelp)
                                .font(.caption2)
                                .foregroundStyle(Color.hpMuted)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("property.rental-intent-help")
                        }
                    }

                    if rentalIntent?.impliedLayout == nil {
                        formSection(app.text(.propertyLayoutStructureTitle), icon: "square.grid.2x2.fill") {
                            VStack(alignment: .leading, spacing: 8) {
                                Picker(app.text(.propertyLayoutStructureTitle), selection: $draft.layoutMode) {
                                    Text(app.text(.propertyLayoutWholeHomeBadge)).tag(PropertyLayoutMode.wholeHome)
                                    Text(app.text(.propertyLayoutMultiUnitBadge)).tag(PropertyLayoutMode.multiUnit)
                                }
                                .pickerStyle(.segmented)
                                .accessibilityIdentifier("property.rental-setup")
                                Text(app.text(.propertyLayoutStructureHelp))
                                    .font(.caption2)
                                    .foregroundStyle(Color.hpMuted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .background(Color.hpCanvas)
            .safeAreaInset(edge: .bottom) {
                Button {
                    save()
                } label: {
                    Text(app.text(isSaving ? .commonSaving : .commonSave))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .disabled(isSaving)
                .accessibilityIdentifier("property.form.save")
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 8)
                // SwiftUI avoids the keyboard itself, but its keyboard toolbar can
                // still overlap the bottom action by roughly one toolbar height.
                // Keep Save above that assistant view while a field is focused.
                .padding(.bottom, focusedField == nil ? 0 : 44)
                .background(.ultraThinMaterial)
            }
            .interactiveDismissDisabled(isSaving || isDirty)
            .unsavedFormCloseAlert($closeGuard, language: app.language)
            .task {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, let targetField else { return }
                switch targetField {
                case .name: focusedField = .name
                case .bedrooms: focusedField = .bedrooms
                case .bathrooms: focusedField = .bathrooms
                case .squareFeet: focusedField = .squareFeet
                }
            }
            .navigationTitle(app.text(isEditing ? .propertyEditProperty : .propertyCreateProperty))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(app.text(.commonDone)) { focusedField = nil }
                        .accessibilityIdentifier("property.form.keyboard-done")
                    Button(app.text(.commonSave)) { save() }
                        .disabled(isSaving)
                        .accessibilityIdentifier("property.form.keyboard-save")
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(app.text(.commonCancel)) {
                        closeGuard.requestClose(isDirty: isDirty, isSaving: isSaving) { dismiss() }
                    }
                    .disabled(isSaving)
                    .accessibilityIdentifier("property.form.cancel")
                }
            }
        }
    }

    private var isDirty: Bool {
        draft != initialDraft || rentalIntent != initialIntent
    }

    private var rentalIntentHelp: String {
        switch rentalIntent {
        case .none: app.text(.propertyRentalIntentLegacyUnsetHelp)
        case .notRenting: app.text(.propertyRentalIntentNotRentingHelp)
        case .undecided: app.text(.propertyRentalIntentUndecidedHelp)
        case .wholeHome: app.text(.propertyRentalIntentWholeHomeHelpShort)
        case .multiUnit: app.text(.propertyRentalIntentMultiUnitHelpShort)
        }
    }

    private func rentalIntentButton(_ intent: PropertyRentalIntent) -> some View {
        let selected = rentalIntent == Optional(intent)
        return Button {
            rentalIntent = intent
            if let layout = intent.impliedLayout {
                draft.layoutMode = layout
                draft.preservesUnsetLayoutMode = false
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: intentIcon(intent))
                    .font(.caption.weight(.semibold))
                    .frame(width: 18)
                Text(intentTitle(intent))
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill").font(.caption)
                }
            }
            .foregroundStyle(selected ? Color.hpGreenDark : Color.hpMuted)
            .padding(.horizontal, 10)
            .frame(minHeight: 42)
            .background(selected ? Color.hpGreenSoft : Color.hpCanvas)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(selected ? Color.hpGreen.opacity(0.65) : Color.hpLine, lineWidth: selected ? 1.3 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("property.rental-intent.\(intent.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func intentTitle(_ intent: PropertyRentalIntent) -> String {
        switch intent {
        case .undecided: app.text(.propertyRentalIntentUndecided)
        case .notRenting: app.text(.propertyRentalIntentNotRenting)
        case .wholeHome: app.text(.propertyWholeHome)
        case .multiUnit: app.text(.propertyMultiUnit)
        }
    }

    private func intentIcon(_ intent: PropertyRentalIntent) -> String {
        switch intent {
        case .undecided: "questionmark.circle"
        case .notRenting: "house.fill"
        case .wholeHome: "key.fill"
        case .multiUnit: "square.grid.2x2.fill"
        }
    }

    private func formSection<Content: View>(
        _ title: String,
        icon: String,
        badge: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.hpGreen)
                    .frame(width: 22, height: 22)
                    .background(Color.hpGreenSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                Text(title).font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.hpMuted)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.hpCanvas)
                        .clipShape(Capsule())
                }
            }
            content()
        }
        .padding(14)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.hpLine.opacity(0.8)))
    }

    private func formField<Content: View>(
        _ label: String,
        required: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(label).font(.caption.weight(.medium)).foregroundStyle(Color.hpMuted)
                if required {
                    Text("*").font(.caption.weight(.semibold)).foregroundStyle(Color.hpRed)
                }
            }
            content()
        }
    }

    private var numericValidationMessage: String? {
        switch draft.validationError {
        case .bedrooms: return app.text(.propertyBedroomsError)
        case .bathrooms: return app.text(.propertyBathroomsError)
        case .squareFeet: return app.text(.propertySquareFeetError)
        default: return nil
        }
    }

    private func save() {
        didAttemptSave = true
        guard draft.validationError == nil else { return }
        focusedField = nil
        var submittedDraft = draft
        submittedDraft.rentalIntent = rentalIntent
        submittedDraft.preservesUnsetRentalIntent = isEditing && rentalIntent == nil && initialIntent == nil
        if let implied = rentalIntent?.impliedLayout {
            submittedDraft.layoutMode = implied
            submittedDraft.preservesUnsetLayoutMode = false
        } else if !isEditing {
            // A first non-renting/undecided home still gets one residence record.
            submittedDraft.layoutMode = .wholeHome
            submittedDraft.preservesUnsetLayoutMode = false
        } else if submittedDraft.layoutMode != initialDraft.layoutMode {
            submittedDraft.preservesUnsetLayoutMode = false
        }
        onSave(submittedDraft, submittedDraft.layoutMode)
    }

    private let propertyTypes = ["single_family", "multi_family", "condo", "townhouse", "adu", "other"]
    private func typeKey(_ value: String) -> CopyKey {
        switch value {
        case "multi_family": return .propertyTypeMultiFamily
        case "condo": return .propertyTypeCondo
        case "townhouse": return .propertyTypeTownhouse
        case "adu": return .propertyTypeAdu
        case "other": return .propertyTypeOther
        default: return .propertyTypeSingleFamily
        }
    }
}

enum UnitFormField: String {
    case name, bedrooms, bathrooms, squareFeet, usageMode
}

private struct UnitFormView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: UnitDraft
    @State private var didAttemptSave = false
    @State private var closeGuard = UnsavedFormCloseGuard()
    @FocusState private var focusedField: UnitFormField?
    private let initialDraft: UnitDraft
    private let targetField: UnitFormField?
    private let hasActiveLease: Bool
    let isEditing: Bool
    let isSaving: Bool
    let serverError: String?
    let onSave: (UnitDraft) -> Void

    init(
        draft: UnitDraft,
        targetField: UnitFormField? = nil,
        hasActiveLease: Bool = false,
        isEditing: Bool,
        isSaving: Bool = false,
        serverError: String? = nil,
        onSave: @escaping (UnitDraft) -> Void
    ) {
        _draft = State(initialValue: draft)
        initialDraft = draft
        self.targetField = targetField
        self.hasActiveLease = hasActiveLease
        self.isEditing = isEditing
        self.isSaving = isSaving
        self.serverError = serverError
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                if let serverError {
                    Section {
                        Label(serverError, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(Color.hpRed)
                            .accessibilityIdentifier("unit.form.error")
                    }
                }
                Section {
                    TextField(app.text(.propertyUnitNamePlaceholder), text: $draft.name)
                        .accessibilityIdentifier("unit.form.name")
                } header: { Text(app.text(.propertyUnitName)) } footer: {
                    if didAttemptSave && draft.validationError == .name {
                        Text(app.text(.propertyNameError)).foregroundStyle(Color(hex: 0x9b3b32))
                            .accessibilityIdentifier("unit.form.name-error")
                    }
                }
                Section {
                    LabeledContent(app.text(.propertyBedrooms)) {
                        TextField(app.text(.propertyR7NotSet), text: $draft.bedrooms)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focusedField, equals: .bedrooms)
                            .accessibilityIdentifier("unit.form.bedrooms")
                    }
                    LabeledContent(app.text(.propertyBathrooms)) {
                        TextField(app.text(.propertyR7NotSet), text: $draft.bathrooms)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focusedField, equals: .bathrooms)
                            .accessibilityIdentifier("unit.form.bathrooms")
                    }
                    LabeledContent(app.text(.propertySquareFeet)) {
                        TextField(app.text(.propertyR7NotSet), text: $draft.squareFeet)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focusedField, equals: .squareFeet)
                            .accessibilityIdentifier("unit.form.square-feet")
                    }
                } header: { Text(app.text(.propertyDetails)) } footer: {
                    if didAttemptSave, let message = numericValidationMessage {
                        Text(message).foregroundStyle(Color(hex: 0x9b3b32))
                            .accessibilityIdentifier("unit.form.numeric-error")
                    }
                }
                Section {
                    Picker(UIOverhaulCopy.text(app.language, zh: "这个单元目前如何使用？", en: "How is this unit being used?"), selection: Binding(
                        get: { draft.usageMode },
                        set: { newValue in
                            guard !hasActiveLease || newValue == "rented" else { return }
                            draft.setUsageMode(newValue)
                        }
                    )) {
                        ForEach(["rented", "rental_ready", "owner_occupied", "unavailable", "unknown"], id: \.self) { value in
                            Text(unitUsageTitle(value))
                                .tag(value)
                                .disabled(hasActiveLease && value != "rented")
                        }
                    }
                    .accessibilityIdentifier("unit.form.usage-mode")
                } header: {
                    Text(UIOverhaulCopy.text(app.language, zh: "使用与入住状态", en: "Usage & availability"))
                } footer: {
                    Text(hasActiveLease
                         ? UIOverhaulCopy.text(app.language, zh: "该单元已有有效租约，列表会自动显示“出租中”。租约状态请在“租赁”中管理；这里仍可修改其他房屋资料。", en: "This unit has an active lease, so the portfolio shows Rented automatically. Manage the lease in Leasing; other home details remain editable here.")
                         : UIOverhaulCopy.text(app.language, zh: "选择“出租中”表示已有租客实际入住，会同步到房产列表和“出租中”筛选；它不会自动创建租约或租客账号。有效租约仍优先显示。市场发布状态在招租模块单独管理。", en: "Rented means a tenant is currently occupying the unit and updates the portfolio and Rented filter; it does not create a lease or tenant account. An active lease still takes precedence. Market publishing is managed separately in leasing."))
                }
            }
            .interactiveDismissDisabled(isSaving || draft != initialDraft)
            .unsavedFormCloseAlert($closeGuard, language: app.language)
            .task {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                focusedField = targetField
            }
            .navigationTitle(app.text(isEditing ? .propertyEditUnit : .propertyNewUnit))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(app.text(.commonCancel)) {
                        closeGuard.requestClose(isDirty: draft != initialDraft, isSaving: isSaving) { dismiss() }
                    }
                    .disabled(isSaving)
                    .accessibilityIdentifier("unit.form.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(app.text(isSaving ? .commonSaving : .commonSave)) {
                        didAttemptSave = true
                        guard draft.validationError == nil else { return }
                        focusedField = nil
                        onSave(draft)
                    }
                    .disabled(isSaving)
                    .accessibilityIdentifier("unit.form.save")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(app.text(.commonDone)) { focusedField = nil }
                        .accessibilityIdentifier("unit.form.keyboard-done")
                }
            }
        }
    }

    private var numericValidationMessage: String? {
        switch draft.validationError {
        case .bedrooms: return app.text(.propertyBedroomsError)
        case .bathrooms: return app.text(.propertyBathroomsError)
        case .squareFeet: return app.text(.propertySquareFeetError)
        case .name: return nil
        default: return nil
        }
    }

    private func unitUsageTitle(_ value: String) -> String {
        switch value {
        case "rented": return UIOverhaulCopy.text(app.language, zh: "已出租 / 有租客", en: "Rented / tenant in place")
        case "rental_ready": return UIOverhaulCopy.text(app.language, zh: "准备招租", en: "Ready to rent")
        case "owner_occupied": return UIOverhaulCopy.text(app.language, zh: "业主自住", en: "Owner occupied")
        case "unavailable": return UIOverhaulCopy.text(app.language, zh: "暂停使用", en: "Unavailable")
        default: return UIOverhaulCopy.text(app.language, zh: "尚未确认", en: "Not confirmed")
        }
    }
}

private struct ProfileItemFormView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ProfileItemDraft
    @State private var sortOrderText: String
    @State private var closeGuard = UnsavedFormCloseGuard()
    private let initialDraft: ProfileItemDraft
    private let initialSortOrderText: String
    let isEditing: Bool
    let isSaving: Bool
    let serverError: String?
    let onSave: (ProfileItemDraft) -> Void

    init(
        draft: ProfileItemDraft,
        isEditing: Bool,
        isSaving: Bool = false,
        serverError: String? = nil,
        onSave: @escaping (ProfileItemDraft) -> Void
    ) {
        _draft = State(initialValue: draft)
        _sortOrderText = State(initialValue: String(draft.sortOrder))
        initialDraft = draft
        initialSortOrderText = String(draft.sortOrder)
        self.isEditing = isEditing
        self.isSaving = isSaving
        self.serverError = serverError
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                if let serverError {
                    Section {
                        Label(serverError, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(Color.hpRed)
                            .accessibilityIdentifier("item.form.error")
                    }
                }
                Section {
                    Picker(app.text(.propertyCategory), selection: $draft.category) {
                        ForEach(ProfileCategory.allCases) { category in
                            Text(app.text(categoryKey(category))).tag(category)
                        }
                    }
                    TextField(app.text(.propertyItemTitlePlaceholder), text: $draft.title)
                        .accessibilityIdentifier("item.form.title")
                } footer: {
                    if draft.validationError == .title {
                        Text(app.text(.propertyTitleError)).foregroundStyle(Color(hex: 0x9b3b32))
                    }
                }
                Section(app.text(.propertyItemBody)) {
                    TextEditor(text: $draft.body)
                        .frame(minHeight: 190)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("item.form.body")
                    HStack {
                        Spacer()
                        Text("\(draft.body.count)/50000").font(.caption2).foregroundStyle(draft.body.count > 50_000 ? Color.red : Color.hpSubtle)
                    }
                    if draft.validationError == .body {
                        Text(app.text(.propertyBodyError)).foregroundStyle(Color(hex: 0x9b3b32))
                    }
                }
                Section {
                    LabeledContent(app.text(.propertySortOrder)) {
                        TextField("0", text: $sortOrderText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("item.form.sort-order")
                            .onChange(of: sortOrderText) { _, value in
                                if let order = Int(value) {
                                    draft.sortOrder = order
                                } else {
                                    draft.sortOrder = -1
                                }
                            }
                    }
                    if draft.validationError == .sortOrder {
                        Text(app.text(.propertySortOrderError)).foregroundStyle(Color(hex: 0x9b3b32))
                    }
                }
                Section {
                    Label(app.text(.propertyPrivateSharingNote), systemImage: "lock.shield.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.hpMuted)
                }
            }
            .interactiveDismissDisabled(isSaving || draft != initialDraft || sortOrderText != initialSortOrderText)
            .unsavedFormCloseAlert($closeGuard, language: app.language)
            .navigationTitle(app.text(isEditing ? .propertyEditItem : .propertyAddItem))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(app.text(.commonCancel)) {
                        closeGuard.requestClose(
                            isDirty: draft != initialDraft || sortOrderText != initialSortOrderText,
                            isSaving: isSaving
                        ) { dismiss() }
                    }
                    .disabled(isSaving)
                    .accessibilityIdentifier("item.form.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(app.text(isSaving ? .commonSaving : .commonSave)) { onSave(draft) }
                        .disabled(draft.validationError != nil || isSaving)
                        .accessibilityIdentifier("item.form.save")
                }
            }
        }
    }

    private func categoryKey(_ category: ProfileCategory) -> CopyKey {
        switch category {
        case .checkIn: return .propertyCategoryCheckIn
        case .checkOut: return .propertyCategoryCheckOut
        case .parkingAccess: return .propertyCategoryParking
        case .utilities: return .propertyCategoryUtilities
        case .internet: return .propertyCategoryInternet
        case .appliances: return .propertyCategoryAppliances
        case .instructions: return .propertyCategoryInstructions
        case .warranty: return .propertyCategoryWarranty
        case .maintenance: return .propertyCategoryMaintenance
        case .financial: return .propertyCategoryFinancial
        case .privateNote: return .propertyCategoryPrivate
        case .other: return .propertyCategoryOther
        }
    }
}
