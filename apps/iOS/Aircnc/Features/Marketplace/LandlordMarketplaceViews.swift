import SwiftUI
import UIKit

@MainActor
final class LandlordListingsModel: ObservableObject {
    @Published var listings: [ManagedMarketplaceListing] = []
    @Published var isLoading = false
    @Published var updatingID: String?
    @Published var error: MarketplaceError?
    @Published var actionError: MarketplaceError?
    @Published var didLoad = false
    @Published var properties: [MarketplacePropertyOption] = []
    @Published var selectedPropertyID: String?
    @Published var selectedUnitID: String?
    @Published var editor: ListingEditorState?

    private let service: (any MarketplaceAPIProviding)?
    private var loadGeneration = 0
    init(
        service: (any MarketplaceAPIProviding)?,
        initialPropertyID: String? = nil
    ) {
        self.service = service
        selectedPropertyID = initialPropertyID
    }

    var selectedProperty: MarketplacePropertyOption? {
        properties.first { $0.id == selectedPropertyID }
    }

    var visibleListings: [ManagedMarketplaceListing] {
        guard let selectedPropertyID else { return listings }
        return listings.filter { $0.propertyID == selectedPropertyID }
    }

    func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        error = nil
        defer { if generation == loadGeneration { isLoading = false } }
        guard let service else { error = .configuration; didLoad = true; return }
        let requestPropertyID = selectedPropertyID
        let requestUnitID = selectedUnitID
        do {
            async let listingsTask = service.listManagedListings(
                propertyID: requestPropertyID,
                unitID: requestUnitID
            )
            async let propertiesTask = service.listManagedProperties()
            // Property options enable create/filter UX, but their absence must
            // not block existing listing status management.
            let loadedProperties = try? await propertiesTask
            guard generation == loadGeneration else { return }
            if let loadedProperties { properties = loadedProperties }
            let loadedListings = try await listingsTask
            guard generation == loadGeneration else { return }
            listings = loadedListings.filter { listing in
                if let requestPropertyID,
                   listing.propertyID.lowercased() != requestPropertyID.lowercased() {
                    return false
                }
                if let requestUnitID,
                   listing.unitID?.lowercased() != requestUnitID.lowercased() {
                    return false
                }
                return true
            }
            if let requestPropertyID,
               !properties.isEmpty,
               !properties.contains(where: { $0.id.lowercased() == requestPropertyID.lowercased() }) {
                selectedPropertyID = nil
                selectedUnitID = nil
            } else if let requestUnitID,
                      let property = properties.first(where: { $0.id == requestPropertyID }),
                      !property.activeUnits.contains(where: { $0.id == requestUnitID }) {
                selectedUnitID = nil
            }
            didLoad = true
        } catch is CancellationError {
        } catch let error as MarketplaceError {
            guard generation == loadGeneration else { return }
            self.error = error
            didLoad = true
        } catch {
            guard generation == loadGeneration else { return }
            self.error = MarketplaceError(error)
            didLoad = true
        }
    }

    func selectProperty(_ propertyID: String?) {
        selectedPropertyID = propertyID
        selectedUnitID = nil
        Task { await load() }
    }

    func selectUnit(_ unitID: String?) {
        selectedUnitID = unitID
        Task { await load() }
    }

    func beginCreate() {
        guard let property = selectedProperty ?? properties.first(where: \.isActive) else {
            actionError = .propertyScopeMismatch
            return
        }
        editor = ListingEditorState(property: property, listing: nil)
    }

    func beginEdit(_ listing: ManagedMarketplaceListing) {
        editor = ListingEditorState(property: nil, listing: listing)
    }

    func saveEditor(_ state: ListingEditorState) async {
        guard updatingID == nil, let service else { return }
        updatingID = state.listingID ?? "new-listing"
        actionError = nil
        defer { updatingID = nil }
        do {
            let saved: ManagedMarketplaceListing
            if let listing = state.existingListing {
                saved = try await service.updateListing(
                    id: listing.id,
                    expectedRevision: listing.revision,
                    values: state.values
                )
                if let index = listings.firstIndex(where: { $0.id == saved.id }) {
                    listings[index] = saved
                } else {
                    listings.insert(saved, at: 0)
                }
            } else {
                guard let property = state.property else { throw MarketplaceError.propertyScopeMismatch }
                let scope = try MarketplaceListingScope(
                    property: property,
                    unitID: state.selectedUnitID
                )
                saved = try await service.createListing(scope: scope, values: state.values)
                listings.insert(saved, at: 0)
            }
            editor = nil
        } catch let error as MarketplaceError {
            actionError = error
        } catch {
            actionError = MarketplaceError(error)
        }
    }

    func transition(_ listing: ManagedMarketplaceListing, to status: MarketplaceListingStatus) async {
        guard updatingID == nil else { return }
        updatingID = listing.id
        actionError = nil
        defer { updatingID = nil }
        do {
            if let updated = try await service?.transitionListing(id: listing.id, to: status),
               let index = listings.firstIndex(where: { $0.id == listing.id }) {
                listings[index] = updated
            }
        } catch let error as MarketplaceError {
            actionError = error
        } catch {
            actionError = MarketplaceError(error)
        }
    }
}

struct LandlordListingsView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model: LandlordListingsModel
    private let service: (any MarketplaceAPIProviding)?
    private let isSignedIn: Bool
    private let onSignIn: () -> Void

    init(
        service: (any MarketplaceAPIProviding)?,
        isSignedIn: Bool,
        initialPropertyID: String? = nil,
        onSignIn: @escaping () -> Void
    ) {
        self.service = service
        self.isSignedIn = isSignedIn
        self.onSignIn = onSignIn
        _model = StateObject(wrappedValue: LandlordListingsModel(
            service: service,
            initialPropertyID: initialPropertyID
        ))
    }

    private var zh: Bool { app.language == .zhHans }
    private func t(_ zhText: String, _ en: String) -> String {
        MarketplaceCopy.t(zhText, en, language: app.language)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(t("仅显示我可管理的市场房源。整套出租直接归属房产；多户住宅必须选择真实单元。", "Only homes you manage are shown. Whole-home listings belong directly to a property; multi-unit listings require a real unit."))
                    .font(.caption).foregroundStyle(Color.hpMuted)

                if !model.properties.isEmpty {
                    propertyScopePicker
                }

                if !isSignedIn {
                    HPStatePanel(title: t("登录后管理房源", "Sign in to manage listings"), message: t("发布状态、申请评估和私有备注仅对房东开放。", "Publishing, application review and private notes are limited to landlords."), icon: "lock.fill")
                    Button(t("去登录", "Sign in"), action: onSignIn)
                        .buttonStyle(HPPrimaryButtonStyle())
                        .accessibilityIdentifier("market.landlord.sign-in")
                } else if model.isLoading && !model.didLoad {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 180)
                } else if let error = model.error {
                    HPStatePanel(title: t("无法读取市场房源", "Unable to load listings"), message: error.message(isChinese: zh), icon: "exclamationmark.triangle.fill", tone: .warning)
                    Button(t("重试", "Retry")) { Task { await model.load() } }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .accessibilityIdentifier("market.landlord.retry")
                } else if model.visibleListings.isEmpty && model.didLoad {
                    HPStatePanel(title: t("还没有市场房源", "No marketplace listings"), message: t("可直接为整套房产创建房源；多户住宅请先在房源工作台建立真实单元。", "Create a listing directly for a whole-home property. For multi-unit properties, create real units in the property workspace first."), icon: "building.2", tone: .neutral)
                    if model.selectedProperty != nil {
                        Button(t("创建此范围的草稿房源", "Create draft in this scope")) { model.beginCreate() }
                            .buttonStyle(HPPrimaryButtonStyle())
                            .disabled(model.updatingID != nil)
                            .accessibilityIdentifier("market.landlord.create")
                    }
                } else {
                    if model.selectedProperty != nil {
                        Button(t("新建房源", "New listing")) { model.beginCreate() }
                            .buttonStyle(HPSecondaryButtonStyle())
                            .accessibilityIdentifier("market.landlord.create")
                    }
                    ForEach(model.visibleListings) { listing in
                        listingCard(listing)
                    }
                }
                if let error = model.actionError {
                    HPStatePanel(title: t("状态更新失败", "Status update failed"), message: error.message(isChinese: zh), icon: "exclamationmark.triangle.fill", tone: .danger)
                }
            }
            .padding(16)
        }
        .background(Color.hpCanvas)
        .navigationTitle(t("房东市场工作台", "Landlord workspace"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if isSignedIn { await model.load() } }
        .refreshable { if isSignedIn { await model.load() } }
        .sheet(item: $model.editor) { state in
            ListingEditorView(
                state: state,
                isSaving: model.updatingID != nil,
                serverError: model.actionError,
                onCancel: { model.editor = nil }
            ) { values, unitID in
                var state = state
                state.values = values
                state.selectedUnitID = unitID
                Task { await model.saveEditor(state) }
            }
        }
    }

    private var propertyScopePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(t("房产", "Property"), selection: Binding(
                get: { model.selectedPropertyID ?? "" },
                set: { model.selectProperty($0.isEmpty ? nil : $0) }
            )) {
                Text(t("全部可管理房产", "All manageable properties")).tag("")
                ForEach(model.properties.filter(\.isActive)) { property in
                    Text(property.name.isEmpty ? property.id : property.name).tag(property.id)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("market.landlord.property")

            if let property = model.selectedProperty, property.layoutMode == .multiUnit {
                Picker(t("单元", "Unit"), selection: Binding(
                    get: { model.selectedUnitID ?? "" },
                    set: { model.selectUnit($0.isEmpty ? nil : $0) }
                )) {
                    Text(t("该房产全部单元", "All units in property")).tag("")
                    ForEach(property.activeUnits) { unit in
                        Text(unit.name.isEmpty ? unit.id : unit.name).tag(unit.id)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("market.landlord.unit")

                if property.activeUnits.isEmpty {
                    Text(t("该多户房产尚无真实单元，不能创建房源。", "This multi-unit property has no real unit; a listing cannot be created yet."))
                        .font(.caption).foregroundStyle(Color.hpRed)
                }
            }
        }
        .hpCard()
    }

    private func scopeLabel(_ listing: ManagedMarketplaceListing) -> String {
        let propertyName = model.properties.first { $0.id == listing.propertyID }?.name
        let unitName = model.properties
            .first { $0.id == listing.propertyID }?
            .units.first { $0.id == listing.unitID }?.name
        if let label = MarketplaceFormat.scope(
            propertyName: propertyName,
            unitName: unitName,
            unitID: listing.unitID,
            isChinese: zh
        ) {
            return label
        }
        if listing.unitID == nil {
            return t("整套房产（无单元）", "Whole property (no unit)")
        }
        return t("真实单元", "Real unit")
    }

    private func listingCard(_ listing: ManagedMarketplaceListing) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(listing.title.isEmpty ? t("未命名市场房源", "Untitled listing") : listing.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.hpInk)
                Spacer()
                HPBadge(text: MarketplaceFormat.listingStatus(listing.status, isChinese: zh), tone: listing.status == .published ? .success : .neutral)
            }
            Text(listing.areaSummary ?? t("城市/片区未设置", "City/area unavailable"))
                .font(.caption).foregroundStyle(Color.hpMuted)
            Text(scopeLabel(listing))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
            HStack(spacing: 8) {
                Text(listing.displayRent).font(.caption.weight(.semibold)).foregroundStyle(Color.hpGreen)
                Text(t("版本 \(listing.revision)", "Revision \(listing.revision)"))
                    .font(.caption2).foregroundStyle(Color.hpMuted)
            }
            HStack(spacing: 9) {
                if listing.status == .draft || listing.status == .paused {
                    Button {
                        model.beginEdit(listing)
                    } label: {
                        Label(t("编辑", "Edit"), systemImage: "pencil")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 42)
                    }
                    .buttonStyle(HPSecondaryButtonStyle())
                    .disabled(model.updatingID != nil)
                    .accessibilityIdentifier("market.landlord.edit.\(listing.id)")
                }

                NavigationLink(value: MarketplaceRoute.listingApplications(listing.id)) {
                    Label(t("申请评估", "Applications"), systemImage: "person.text.rectangle")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 42)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier("market.landlord.applications.\(listing.id)")

                if let next = listing.status.allowedTransitions.first(where: { $0 != .closed }) {
                    Button {
                        Task { await model.transition(listing, to: next) }
                    } label: {
                        Text(model.updatingID == listing.id ? t("更新中…", "Updating…") : MarketplaceFormat.listingAction(next, isChinese: zh))
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 42)
                    }
                    .buttonStyle(HPSecondaryButtonStyle())
                    .disabled(model.updatingID != nil)
                    .accessibilityIdentifier("market.landlord.transition.\(listing.id)")
                }
            }
            if listing.status.allowedTransitions.contains(.closed) {
                Button {
                    Task { await model.transition(listing, to: .closed) }
                } label: {
                    Text(MarketplaceFormat.listingAction(.closed, isChinese: zh))
                        .font(.caption2)
                        .foregroundStyle(Color.hpRed)
                        .frame(maxWidth: .infinity, minHeight: 38)
                }
                .accessibilityIdentifier("market.landlord.close.\(listing.id)")
            }
        }
        .hpCard()
    }
}

struct ListingEditorState: Identifiable {
    let id: String
    let property: MarketplacePropertyOption?
    let existingListing: ManagedMarketplaceListing?
    var selectedUnitID: String?
    var values: MarketplaceListingValues

    var listingID: String? { existingListing?.id }

    init(property: MarketplacePropertyOption?, listing: ManagedMarketplaceListing?) {
        self.property = property
        existingListing = listing
        selectedUnitID = listing?.unitID
        id = listing?.id ?? UUID().uuidString
        values = MarketplaceListingValues(
            title: listing?.title,
            description: listing?.listingDescription,
            rentAmount: listing?.rentAmount,
            rentCurrency: listing?.rentCurrency ?? "USD",
            bedrooms: listing?.bedrooms,
            bathrooms: listing?.bathrooms,
            petsAllowed: listing?.petsAllowed ?? false
        )
    }
}

private struct ListingEditorView: View {
    @EnvironmentObject private var app: AppModel
    let state: ListingEditorState
    let isSaving: Bool
    let serverError: MarketplaceError?
    let onCancel: () -> Void
    let onSave: (MarketplaceListingValues, String?) -> Void

    @State private var title: String
    @State private var description: String
    @State private var rent: String
    @State private var currency: String
    @State private var bedrooms: String
    @State private var bathrooms: String
    @State private var petsAllowed: Bool
    @State private var selectedUnitID: String
    @State private var localError: MarketplaceError?

    init(
        state: ListingEditorState,
        isSaving: Bool,
        serverError: MarketplaceError?,
        onCancel: @escaping () -> Void,
        onSave: @escaping (MarketplaceListingValues, String?) -> Void
    ) {
        self.state = state
        self.isSaving = isSaving
        self.serverError = serverError
        self.onCancel = onCancel
        self.onSave = onSave
        _title = State(initialValue: state.values.title ?? "")
        _description = State(initialValue: state.values.description ?? "")
        _rent = State(initialValue: state.values.rentAmount.map(MarketplaceFormat.plainDecimal) ?? "")
        _currency = State(initialValue: state.values.rentCurrency ?? "USD")
        _bedrooms = State(initialValue: state.values.bedrooms.map { String($0) } ?? "")
        _bathrooms = State(initialValue: state.values.bathrooms.map { String($0) } ?? "")
        _petsAllowed = State(initialValue: state.values.petsAllowed ?? false)
        _selectedUnitID = State(initialValue: state.selectedUnitID ?? "")
    }

    private var zh: Bool { app.language == .zhHans }
    private func t(_ zhText: String, _ en: String) -> String {
        MarketplaceCopy.t(zhText, en, language: app.language)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(t("归属", "Scope")) {
                    if let property = state.property {
                        Text(property.name.isEmpty ? property.id : property.name)
                        if property.layoutMode == .multiUnit {
                            Picker(t("真实单元", "Real unit"), selection: $selectedUnitID) {
                                Text(t("请选择单元", "Select a unit")).tag("")
                                ForEach(property.activeUnits) { unit in
                                    Text(unit.name.isEmpty ? unit.id : unit.name).tag(unit.id)
                                }
                            }
                            .accessibilityIdentifier("market.editor.unit")
                        } else {
                            Text(t("整套房产 · unit_id 为空", "Whole home · no unit"))
                                .foregroundStyle(Color.hpMuted)
                        }
                    } else if let listing = state.existingListing {
                        Text(listing.unitID == nil
                             ? t("房产级房源 · 无单元", "Property-scoped listing · no unit")
                             : t("单元房源", "Unit-scoped listing"))
                            .foregroundStyle(Color.hpMuted)
                    }
                }

                Section(t("公开资料", "Public details")) {
                    TextField(t("标题", "Title"), text: $title)
                        .accessibilityIdentifier("market.editor.title")
                    TextField(t("介绍", "Description"), text: $description, axis: .vertical)
                        .lineLimit(4...8)
                    HStack {
                        TextField(t("月租金", "Monthly rent"), text: $rent)
                            .keyboardType(.decimalPad)
                        TextField(t("币种", "Currency"), text: $currency)
                            .textInputAutocapitalization(.characters)
                            .frame(width: 72)
                    }
                    HStack {
                        TextField(t("卧室", "Bedrooms"), text: $bedrooms)
                            .keyboardType(.decimalPad)
                        TextField(t("卫浴", "Bathrooms"), text: $bathrooms)
                            .keyboardType(.decimalPad)
                    }
                    Toggle(t("允许宠物", "Pets allowed"), isOn: $petsAllowed)
                }

                if let error = localError ?? serverError {
                    Section {
                        Text(error.message(isChinese: zh))
                            .font(.caption)
                            .foregroundStyle(Color.hpRed)
                    }
                }
            }
            .navigationTitle(state.existingListing == nil
                             ? t("新建草稿房源", "New draft listing")
                             : t("编辑房源", "Edit listing"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("取消", "Cancel"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? t("保存中…", "Saving…") : t("保存", "Save"), action: save)
                        .disabled(isSaving)
                }
            }
        }
    }

    private func save() {
        let rentValue: Decimal?
        if rent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rentValue = state.existingListing == nil ? nil : state.values.rentAmount
        } else if let parsed = Decimal(string: rent) {
            rentValue = parsed
        } else {
            localError = .invalidListingValues
            return
        }
        let bedroomValue = parseDouble(bedrooms)
        let bathroomValue = parseDouble(bathrooms)
        if (bedroomValue.invalid) || (bathroomValue.invalid) {
            localError = .invalidListingValues
            return
        }
        var nullFields: Set<MarketplaceListingValues.NullableField> = []
        if state.existingListing != nil {
            if rentValue == nil, state.values.rentAmount != nil { nullFields.insert(.rentAmount) }
            if bedroomValue.value == nil, state.values.bedrooms != nil { nullFields.insert(.bedrooms) }
            if bathroomValue.value == nil, state.values.bathrooms != nil { nullFields.insert(.bathrooms) }
        }
        let values = MarketplaceListingValues(
            title: title,
            description: description,
            rentAmount: rentValue,
            rentCurrency: currency,
            bedrooms: bedroomValue.value,
            bathrooms: bathroomValue.value,
            petsAllowed: petsAllowed,
            nullFields: nullFields
        )
        do {
            _ = try values.validated()
            if state.existingListing == nil,
               state.property?.layoutMode == .multiUnit,
               selectedUnitID.isEmpty {
                throw MarketplaceError.unitRequired
            }
            localError = nil
            let unitID = state.existingListing == nil
                ? (selectedUnitID.isEmpty ? nil : selectedUnitID)
                : state.existingListing?.unitID
            onSave(values, unitID)
        } catch let error as MarketplaceError {
            localError = error
        } catch {
            localError = .invalidListingValues
        }
    }

    private func parseDouble(_ text: String) -> (value: Double?, invalid: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, false) }
        guard let value = Double(trimmed), value.isFinite else { return (nil, true) }
        return (value, false)
    }
}

@MainActor
final class ListingApplicationsModel: ObservableObject {
    @Published var applications: [MarketplaceApplication] = []
    @Published var isLoading = false
    @Published var error: MarketplaceError?
    @Published var actionError: MarketplaceError?
    @Published var busyApplicationID: String?
    @Published var draftNotes: [String: String] = [:]
    @Published var draftRatings: [String: Int] = [:]
    @Published var savedReviewIDs: Set<String> = []
    @Published var offerRent: [String: String] = [:]
    @Published var offerCurrency: [String: String] = [:]
    @Published var offerDeposit: [String: String] = [:]
    @Published var offerStartsOn: [String: String] = [:]
    @Published var offerEndsOn: [String: String] = [:]
    @Published var offerPaymentNote: [String: String] = [:]
    @Published var offerAdditionalTerms: [String: String] = [:]
    @Published var offerRuleTitle: [String: String] = [:]
    @Published var offerRuleBody: [String: String] = [:]
    @Published var offerRuleSummary: [String: String] = [:]
    @Published var createdOffers: [String: CreatedApplicationRentalOffer] = [:]
    @Published var copiedOfferIDs: Set<String> = []

    let service: (any MarketplaceAPIProviding)?
    private let listingID: String

    init(listingID: String, service: (any MarketplaceAPIProviding)?) {
        self.listingID = listingID
        self.service = service
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        guard let service else { error = .configuration; return }
        do {
            applications = try await service.listListingApplications(listingID: listingID)
        } catch let error as MarketplaceError {
            self.error = error
        } catch {
            self.error = MarketplaceError(error)
        }
    }

    func transition(_ application: MarketplaceApplication, to status: MarketplaceApplicationStatus) async {
        guard busyApplicationID == nil else { return }
        busyApplicationID = application.id
        actionError = nil
        defer { busyApplicationID = nil }
        do {
            if let updated = try await service?.transitionApplication(id: application.id, to: status),
               let index = applications.firstIndex(where: { $0.id == application.id }) {
                applications[index] = updated
            }
            if status == .rejected || status == .withdrawn {
                createdOffers.removeValue(forKey: application.id)
                copiedOfferIDs.remove(application.id)
                if let refreshed = try await service?.listListingApplications(listingID: listingID) {
                    applications = refreshed
                }
            }
        } catch let error as MarketplaceError {
            actionError = error
        } catch {
            actionError = MarketplaceError(error)
        }
    }

    func createRentalOffer(_ application: MarketplaceApplication) async {
        guard busyApplicationID == nil, let service else { return }
        let rentText = offerRent[application.id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        let depositText = offerDeposit[application.id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        let currency = offerCurrency[application.id, default: "USD"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let startsOn = offerStartsOn[application.id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        let endsOn = offerEndsOn[application.id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        let title = offerRuleTitle[application.id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        let body = offerRuleBody[application.id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        guard currency.range(of: "^[A-Za-z]{3}$", options: .regularExpression) != nil,
              Self.validOfferDate(startsOn), Self.validOfferDate(endsOn),
              startsOn.isEmpty || endsOn.isEmpty || endsOn >= startsOn else {
            actionError = .invalidOfferTerms
            return
        }
        guard let rent = Double(rentText), rent > 0, rent <= 100_000_000, rent.isFinite else {
            actionError = .invalidOfferTerms
            return
        }
        let deposit: Double?
        if depositText.isEmpty {
            deposit = nil
        } else if let value = Double(depositText), value >= 0, value <= 100_000_000, value.isFinite {
            deposit = value
        } else {
            actionError = .invalidOfferTerms
            return
        }
        guard (title.isEmpty && body.isEmpty) || (!title.isEmpty && !body.isEmpty) else {
            actionError = .rulesRequired
            return
        }
        busyApplicationID = application.id
        actionError = nil
        defer { busyApplicationID = nil }
        var input = ApplicationRentalOfferInput(applicationID: application.id, monthlyRent: rent)
        input.currency = currency
        input.deposit = deposit
        input.startsOn = startsOn.nilIfEmpty
        input.endsOn = endsOn.nilIfEmpty
        input.paymentNote = offerPaymentNote[application.id, default: ""]
        input.additionalTerms = offerAdditionalTerms[application.id, default: ""]
        input.ruleTitle = title
        input.ruleBody = body
        input.ruleChangeSummary = offerRuleSummary[application.id, default: ""]
        do {
            let created = try await service.createRentalOfferForApplication(input)
            createdOffers[application.id] = created
            copiedOfferIDs.remove(application.id)
            applications = try await service.listListingApplications(listingID: listingID)
        } catch let error as MarketplaceError {
            actionError = error
        } catch {
            actionError = MarketplaceError(error)
        }
    }

    private static func validOfferDate(_ value: String) -> Bool {
        guard !value.isEmpty else { return true }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: value) else { return false }
        return formatter.string(from: date) == value
    }

    func copyOfferLink(_ applicationID: String) {
        guard let url = createdOffers[applicationID]?.invitationURL else { return }
        UIPasteboard.general.string = url.absoluteString
        copiedOfferIDs.insert(applicationID)
    }

    func saveReview(_ application: MarketplaceApplication) async {
        guard busyApplicationID == nil else { return }
        busyApplicationID = application.id
        actionError = nil
        defer { busyApplicationID = nil }
        let note = draftNotes[application.id] ?? ""
        let rating = draftRatings[application.id]
        do {
            try await service?.upsertReview(applicationID: application.id, note: note, rating: rating)
            savedReviewIDs.insert(application.id)
        } catch let error as MarketplaceError {
            actionError = error
        } catch {
            actionError = MarketplaceError(error)
        }
    }
}

struct ListingApplicationsView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model: ListingApplicationsModel
    @FocusState private var focusedOfferField: String?
    private let service: (any MarketplaceAPIProviding)?

    init(listingID: String, service: (any MarketplaceAPIProviding)?) {
        self.service = service
        _model = StateObject(wrappedValue: ListingApplicationsModel(listingID: listingID, service: service))
    }

    private var zh: Bool { app.language == .zhHans }
    private func t(_ zhText: String, _ en: String) -> String {
        MarketplaceCopy.t(zhText, en, language: app.language)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if model.isLoading && model.applications.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 180)
                } else if let error = model.error {
                    HPStatePanel(title: t("无法读取申请", "Unable to load applications"), message: error.message(isChinese: zh), icon: "exclamationmark.triangle.fill", tone: .danger)
                    Button(t("重试", "Retry")) { Task { await model.load() } }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .accessibilityIdentifier("market.landlord-applications.retry")
                } else if model.applications.isEmpty {
                    HPStatePanel(title: t("还没有申请", "No applications yet"), message: t("申请人提交后，答案和状态会显示在这里。", "Submitted answers and status will appear here."), icon: "person.text.rectangle")
                } else {
                    ForEach(model.applications) { application in
                        applicationCard(application)
                    }
                }
                if let error = model.actionError {
                    HPStatePanel(title: t("操作失败", "Action failed"), message: error.message(isChinese: zh), icon: "exclamationmark.triangle.fill", tone: .danger)
                }
            }
            .padding(16)
        }
        .background(Color.hpCanvas)
        .navigationTitle(t("申请评估", "Applications"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(t("完成", "Done")) { focusedOfferField = nil }
                    .accessibilityIdentifier("invitation.keyboard-done")
            }
        }
        .task { await model.load() }
        .refreshable { await model.load() }
    }

    private func applicationCard(_ application: MarketplaceApplication) -> some View {
        let fields = application.formSnapshot?.fields ?? []
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                HPBadge(text: MarketplaceFormat.status(application.status, isChinese: zh), tone: .info)
                Spacer()
                Text(MarketplaceDates.shortDate(application.submittedAt, isChinese: zh))
                    .font(.caption2).foregroundStyle(Color.hpMuted)
            }

            if fields.isEmpty {
                ForEach(application.answers.keys.sorted(), id: \.self) { key in
                    answerRow(key, application.answers[key]?.displayText)
                }
            } else {
                ForEach(fields) { field in
                    answerRow(field.label, application.answers[field.key]?.displayText)
                }
            }

            let transitions = MarketplaceApplicationStatus.allowedTransitions(from: application.status, actor: .landlord)
            if !transitions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(transitions, id: \.rawValue) { status in
                        Button {
                            Task { await model.transition(application, to: status) }
                        } label: {
                            Text(MarketplaceFormat.applicationAction(status, isChinese: zh))
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .disabled(model.busyApplicationID != nil)
                        .accessibilityIdentifier("market.review.\(application.id).\(status.rawValue)")
                    }
                }
            }

            if application.status.isClosed {
                Text(t("申请已关闭，未接受的邀请和出租要约已撤销；已接受要约和租约记录未改变。", "Application closed. Unused invitations and rental offers were revoked; accepted offers and tenancy records were not changed."))
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("market.application.offers-revoked.\(application.id)")
            }

            if application.status.canSendRentalOffer {
                rentalOfferEditor(application)
            } else if application.status == .accepted {
                Text(t("申请人已接受正式要约并完成录用，不能重复发送要约。", "The applicant accepted the formal offer and is hired. Another offer cannot be sent."))
                    .font(.caption2)
                    .foregroundStyle(Color.hpGreen)
                    .accessibilityIdentifier("market.offer.accepted.\(application.id)")
            }

            Divider()
            Text(t("房东私有评估（申请人不可见）", "Private landlord review (not visible to applicant)"))
                .font(.caption2.weight(.semibold)).foregroundStyle(Color.hpMuted)
            HStack(spacing: 6) {
                ForEach(1...5, id: \.self) { rating in
                    Button {
                        model.draftRatings[application.id] = rating
                    } label: {
                        Image(systemName: rating <= (model.draftRatings[application.id] ?? 0) ? "star.fill" : "star")
                    }
                    .foregroundStyle(Color.hpAmber)
                    .accessibilityIdentifier("market.review.\(application.id).rating-\(rating)")
                }
            }
            TextField(t("私有备注，最多 4000 字", "Private note, up to 4000 chars"), text: noteBinding(application), axis: .vertical)
                .lineLimit(2...5)
                .padding(9)
                .background(Color.hpCanvas)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .accessibilityIdentifier("market.review.\(application.id).note")
            Button {
                Task { await model.saveReview(application) }
            } label: {
                Text(model.savedReviewIDs.contains(application.id)
                     ? t("评估已保存", "Review saved")
                     : t("保存评估", "Save review"))
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .disabled(model.busyApplicationID != nil)
            .accessibilityIdentifier("market.review.\(application.id).save")
        }
        .hpCard()
    }

    private func rentalOfferEditor(_ application: MarketplaceApplication) -> some View {
        let id = application.id
        return VStack(alignment: .leading, spacing: 9) {
            Divider()
            Text(t("正式出租要约", "Formal rental offer"))
                .font(.subheadline.weight(.semibold))
            Text(t("使用申请人的已验证邮箱；房客必须确认租金、租期和房屋规则后才建立租约。发送后申请将进入入围。", "Uses the applicant's verified email. The tenant must confirm terms and rules before a tenancy is created. Sending shortlists this application."))
                .font(.caption2).foregroundStyle(Color.hpMuted).fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                offerField(t("月租", "Monthly rent"), text: Binding(
                    get: { model.offerRent[id] ?? "" },
                    set: { model.offerRent[id] = $0 }
                ), id: "market.offer.rent.\(id)", keyboard: .decimalPad)
                offerField(t("币种", "Currency"), text: Binding(
                    get: { model.offerCurrency[id] ?? "USD" },
                    set: { model.offerCurrency[id] = String($0.prefix(3)) }
                ), id: "market.offer.currency.\(id)", keyboard: .asciiCapable)
            }
            HStack(spacing: 8) {
                offerField(t("押金（可选）", "Deposit (optional)"), text: Binding(
                    get: { model.offerDeposit[id] ?? "" },
                    set: { model.offerDeposit[id] = $0 }
                ), id: "market.offer.deposit.\(id)", keyboard: .decimalPad)
                offerField(t("开始日期 YYYY-MM-DD", "Start YYYY-MM-DD"), text: Binding(
                    get: { model.offerStartsOn[id] ?? "" },
                    set: { model.offerStartsOn[id] = String($0.prefix(10)) }
                ), id: "market.offer.starts.\(id)", keyboard: .numbersAndPunctuation)
            }
            offerField(t("结束日期 YYYY-MM-DD（可选）", "End YYYY-MM-DD (optional)"), text: Binding(
                get: { model.offerEndsOn[id] ?? "" },
                set: { model.offerEndsOn[id] = String($0.prefix(10)) }
            ), id: "market.offer.ends.\(id)", keyboard: .numbersAndPunctuation)
            offerField(t("付款说明（可选）", "Payment note (optional)"), text: Binding(
                get: { model.offerPaymentNote[id] ?? "" },
                set: { model.offerPaymentNote[id] = $0 }
            ), id: "market.offer.payment.\(id)", keyboard: .default)
            offerField(t("补充约定（可选）", "Additional terms (optional)"), text: Binding(
                get: { model.offerAdditionalTerms[id] ?? "" },
                set: { model.offerAdditionalTerms[id] = $0 }
            ), id: "market.offer.terms.\(id)", keyboard: .default)

            Text(t("房屋规则：两项都留空则使用当前版本；没有当前规则时，请填写新标题和正文。", "House rules: leave both blank to use the current version, or provide a new title and body if none exists."))
                .font(.caption2).foregroundStyle(Color.hpMuted).fixedSize(horizontal: false, vertical: true)
            offerField(t("新规则标题", "New rule title"), text: Binding(
                get: { model.offerRuleTitle[id] ?? "" },
                set: { model.offerRuleTitle[id] = $0 }
            ), id: "market.offer.rule-title.\(id)", keyboard: .default)
            offerField(t("新规则正文", "New rule body"), text: Binding(
                get: { model.offerRuleBody[id] ?? "" },
                set: { model.offerRuleBody[id] = $0 }
            ), id: "market.offer.rule-body.\(id)", keyboard: .default, axis: .vertical)

            Button {
                Task { await model.createRentalOffer(application) }
            } label: {
                Text(model.busyApplicationID == id
                     ? t("正在发送要约…", "Sending offer…")
                     : t("发送正式要约", "Send formal offer"))
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 42)
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .disabled(model.busyApplicationID != nil)
            .accessibilityIdentifier("market.offer.send.\(id)")

            if let created = model.createdOffers[id] {
                VStack(alignment: .leading, spacing: 7) {
                    Label(t("要约已保存，等待房客确认", "Offer saved; awaiting tenant confirmation"), systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.hpGreen)
                        .accessibilityIdentifier("market.offer.created.\(id)")
                    Text(t("条款哈希：", "Terms hash: ") + created.termsHash)
                        .font(.caption2).foregroundStyle(Color.hpMuted)
                        .textSelection(.enabled)
                    Button {
                        model.copyOfferLink(id)
                    } label: {
                        Label(model.copiedOfferIDs.contains(id)
                              ? t("链接已复制", "Link copied")
                              : t("复制房客确认链接", "Copy tenant confirmation link"),
                              systemImage: "doc.on.doc")
                    }
                    .buttonStyle(HPSecondaryButtonStyle())
                    .accessibilityIdentifier("market.offer.copy.\(id)")
                }
            }
        }
    }

    private func offerField(
        _ placeholder: String,
        text: Binding<String>,
        id: String,
        keyboard: UIKeyboardType,
        axis: Axis = .horizontal
    ) -> some View {
        Group {
            if axis == .vertical {
                TextField(placeholder, text: text, axis: .vertical).lineLimit(3...7)
            } else {
                TextField(placeholder, text: text)
            }
        }
        .font(.caption)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .keyboardType(keyboard)
        .focused($focusedOfferField, equals: id)
        .padding(9)
        .background(Color.hpCanvas)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .accessibilityIdentifier(id)
    }

    private func answerRow(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(Color.hpMuted)
            Text(value?.isEmpty == false ? value! : "—")
                .font(.caption).foregroundStyle(Color.hpInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func noteBinding(_ application: MarketplaceApplication) -> Binding<String> {
        Binding(
            get: { model.draftNotes[application.id] ?? "" },
            set: { model.draftNotes[application.id] = String($0.prefix(4_000)) }
        )
    }
}
