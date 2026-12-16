import SwiftUI
import PhotosUI
import UIKit

// MARK: - Shared entries and copy

enum PropertyV2Copy {
    @MainActor
    static func message(for error: PropertyWorkbenchError, app: AppModel) -> String {
        switch error {
        case let .invalidPhoto(reason):
            return validation(reason, app: app)
        case let .invalidAsset(reason):
            return validation(reason, app: app)
        case let .invalidPrivateDetails(reason):
            switch reason {
            case .yearBuilt: return app.text(.propertyPrivateYearError)
            case .renovatedYear: return app.text(.propertyPrivateRenovationError)
            case .purchasedOn: return app.text(.propertyAssetDateError)
            case .price: return app.text(.propertyAssetPriceError)
            case .currency: return app.text(.propertyAssetCurrencyError)
            case .lot: return app.text(.propertyPrivateLotError)
            case .insurance: return app.text(.propertyPrivateInsuranceError)
            case .tax: return app.text(.propertyPrivateTaxError)
            case .notes: return app.text(.propertyPrivateNotesError)
            case .empty: return app.text(.propertyPrivateEmptyValidation)
            case .coverageAmount, .annualTax, .hoaAmount, .mortgagePayment:
                return app.text(.propertyPrivateAmountInvalid)
            case .insuranceRenewal: return app.text(.propertyPrivateDateInvalid)
            case .ownershipEntity, .parcelAPN, .insuranceProvider, .policyNumber, .hoaName, .mortgageLender:
                return app.text(.propertyPrivateTextTooLong)
            }
        case .forbidden: return app.text(.propertyForbiddenError)
        case .configuration: return app.text(.propertyConfigurationError)
        case .invalidResponse: return app.text(.propertyServerResponseError)
        case .network: return app.text(.propertyNetworkError)
        default: return app.text(.propertyLoadError)
        }
    }

    @MainActor
    static func validation(_ reason: UnitPhotoValidationError, app: AppModel) -> String {
        switch reason {
        case .caption: return app.text(.propertyPhotoCaptionError)
        case .sortOrder: return app.text(.propertyPhotoOrderError)
        case .tooLarge: return app.text(.propertyFileTooLarge)
        case .unsupportedType: return app.text(.propertyFileType)
        case .unreadable, .empty: return app.text(.propertyFileUnreadable)
        case .scope: return app.text(.propertyLoadError)
        }
    }

    @MainActor
    static func validation(_ reason: AssetValidationError, app: AppModel) -> String {
        switch reason {
        case .scope: return app.text(.propertyAssetScopeError)
        case .category: return app.text(.propertyAssetCategory)
        case .brand: return app.text(.propertyAssetBrandError)
        case .model: return app.text(.propertyAssetModelError)
        case .serial: return app.text(.propertyAssetSerialError)
        case .supplierName: return app.text(.propertyAssetSupplierError)
        case .supplierPhone, .supportPhone: return app.text(.propertyAssetPhoneError)
        case .supplierWebsite, .supportWebsite: return app.text(.propertyAssetWebsiteError)
        case .notes: return app.text(.propertyAssetNotesError)
        case .installedDate, .purchasedDate, .warrantyStart, .warrantyEnd: return app.text(.propertyAssetDateError)
        case .warrantyOrder: return app.text(.propertyAssetWarrantyOrderError)
        case .price: return app.text(.propertyAssetPriceError)
        case .currency: return app.text(.propertyAssetCurrencyError)
        }
    }

    @MainActor
    static func category(_ category: AssetCategory, app: AppModel) -> String {
        switch category {
        case .appliance: return app.text(.propertyAssetCategoryAppliance)
        case .hvac: return app.text(.propertyAssetCategoryHvac)
        case .waterHeater: return app.text(.propertyAssetCategoryWaterHeater)
        case .roof: return app.text(.propertyAssetCategoryRoof)
        case .electrical: return app.text(.propertyAssetCategoryElectrical)
        case .plumbing: return app.text(.propertyAssetCategoryPlumbing)
        case .smokeDetector: return app.text(.propertyAssetCategorySmokeDetector)
        case .security: return app.text(.propertyAssetCategorySecurity)
        case .furniture: return app.text(.propertyAssetCategoryFurniture)
        case .other: return app.text(.propertyAssetCategoryOther)
        }
    }

    @MainActor
    static func field(_ title: String, text: Binding<String>, placeholder: String? = nil, keyboard: UIKeyboardType = .default, identifier: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(Color.hpMuted)
            TextField(placeholder ?? "", text: text)
                .accessibilityIdentifier(identifier ?? "")
                .keyboardType(keyboard)
                .textInputAutocapitalization(keyboard == .emailAddress ? .never : .sentences)
                .autocorrectionDisabled(keyboard == .URL || keyboard == .emailAddress)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.hpLine))
        }
    }

    @MainActor
    static func dateField(
        _ title: String,
        text: Binding<String>,
        app: AppModel,
        accessibilityIdentifier: String? = nil,
        clearAccessibilityIdentifier: String? = nil
    ) -> some View {
        OptionalPropertyDateField(
            title: title,
            isoDate: text,
            app: app,
            accessibilityIdentifier: accessibilityIdentifier,
            clearAccessibilityIdentifier: clearAccessibilityIdentifier
        )
    }
}

private struct OptionalPropertyDateField: View {
    let title: String
    @Binding var isoDate: String
    let app: AppModel
    let accessibilityIdentifier: String?
    let clearAccessibilityIdentifier: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(Color.hpMuted)
            HStack(spacing: 8) {
                TextField("YYYY / YYYY-MM-DD", text: $isoDate)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier(accessibilityIdentifier ?? "")
                if !isoDate.isEmpty { clearDateButton }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.hpPaper)
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.hpLine))
            Text(app.text(.propertyPrivatePurchaseDateHint))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var clearDateButton: some View {
        Button(app.text(.commonClearDate)) { isoDate = "" }
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .tint(Color.hpMuted)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityIdentifier(clearAccessibilityIdentifier ?? "")
    }
}

struct PropertyV2NavigationEntry: View {
    let title: String
    let subtitle: String
    let systemImage: String
    var count: Int?
    var countText: String?
    var accessibilityValue: String?

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.hpGreen)
                .frame(width: 43, height: 43)
                .background(
                    LinearGradient(
                        colors: [Color.hpGreenSoft, Color.hpGreenSoft.opacity(0.62)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.hpInk)
                Text(subtitle).font(.caption).foregroundStyle(Color.hpMuted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let count {
                Text(countText ?? "+\(count)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(Color.hpGreen)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 25)
                    .background(Color.hpGreenSoft)
                    .clipShape(Capsule())
                    .accessibilityIdentifier("property.service-count")
            }
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.bold))
                .foregroundStyle(Color.hpSubtle)
                .frame(width: 26, height: 26)
                .background(Color.hpCanvas)
                .clipShape(Circle())
        }
        .padding(15)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.hpLine.opacity(0.9)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(title), \(subtitle)"))
        .accessibilityValue(Text(accessibilityValue ?? ""))
    }
}

// MARK: - Unit photos

struct UnitPhotosView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model: UnitPhotosModel
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var editingPhoto: UnitPhotoRecord?
    @State private var photoPendingDeletion: UnitPhotoRecord?
    @State private var showArchived = false

    init(propertyID: String, unit: UnitRecord?, service: PropertyV2DataServicing, tokenProvider: @escaping () async throws -> String) {
        _model = StateObject(wrappedValue: UnitPhotosModel(
            propertyID: propertyID,
            unitID: unit?.id,
            unitPropertyID: unit?.propertyId,
            service: service,
            tokenProvider: tokenProvider
        ))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                introAndPicker
                uploadProgress
                validationAndErrorMessages
                pendingUploads
                photosContent
                archivedPhotosSection
            }
            .padding(18)
        }
        .background(Color.hpCanvas)
        .navigationTitle(app.text(.propertyPhotosTitle))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .refreshable { await model.load() }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await handlePickerSelection(items) }
        }
        .sheet(item: $editingPhoto) { photo in
            UnitPhotoEditView(photo: photo, model: model)
                .environmentObject(app)
        }
        .confirmationDialog(
            app.text(.propertyPhotoDeleteConfirmTitle),
            isPresented: Binding(
                get: { photoPendingDeletion != nil },
                set: { if !$0 { photoPendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(app.text(.propertyPhotoDeleteConfirm), role: .destructive) {
                guard let photo = photoPendingDeletion else { return }
                photoPendingDeletion = nil
                Task { _ = await model.delete(photo) }
            }
            Button(app.text(.commonCancel), role: .cancel) { photoPendingDeletion = nil }
        } message: {
            Text(app.text(.propertyPhotoDeleteConfirmMessage))
        }
    }

    @ViewBuilder
    private var introAndPicker: some View {
        Text(app.text(.propertyPhotosSubtitle)).font(.caption).foregroundStyle(Color.hpMuted).fixedSize(horizontal: false, vertical: true)
        PhotosPicker(selection: $pickerItems, maxSelectionCount: 20, matching: .images) {
            Label(app.text(.propertyAddPhotos), systemImage: "photo.badge.plus")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(HPPrimaryButtonStyle())
        .disabled(model.isUploading)
        .accessibilityIdentifier("property.photos.add")
        Text(app.text(.propertyPhotoSelectionHint)).font(.caption2).foregroundStyle(Color.hpMuted)
    }

    @ViewBuilder
    private var uploadProgress: some View {
        if model.isUploading {
            ProgressView(value: Double(model.uploadProgress), total: Double(max(model.uploadTotal, 1))) {
                Text(app.text(.propertyPhotoUploading).replacingOccurrences(of: "{count}", with: "\(model.uploadTotal)"))
            }
            .font(.caption)
        }
    }

    @ViewBuilder
    private var validationAndErrorMessages: some View {
        if let reason = model.validationError {
            Text(PropertyV2Copy.validation(reason, app: app)).font(.caption).foregroundStyle(Color.hpAmber)
        }
        if let error = model.error {
            Text(PropertyV2Copy.message(for: error, app: app)).font(.caption).foregroundStyle(Color.hpRed)
            Button(app.text(.commonRetry)) { Task { await model.load() } }
                .buttonStyle(HPSecondaryButtonStyle())
        }
    }

    @ViewBuilder
    private var pendingUploads: some View {
        if !model.pendingFailures.isEmpty {
            Text(app.text(.propertyPhotoUploadFailed)).font(.caption).foregroundStyle(Color.hpAmber)
            ForEach(model.pendingFailures) { pending in
                Button(app.text(.propertyPhotoRetryUpload)) { Task { await model.retry(pending) } }
                    .buttonStyle(HPSecondaryButtonStyle())
                    .disabled(model.isUploading)
            }
        }
    }

    @ViewBuilder
    private var photosContent: some View {
        if model.isLoading && model.photos.isEmpty {
            ProgressView(app.text(.commonLoading)).frame(maxWidth: .infinity, minHeight: 100)
        } else if model.activePhotos.isEmpty {
            Text(app.text(.propertyNoPhotos)).font(.caption).foregroundStyle(Color.hpMuted).padding(.vertical, 20)
        } else {
            LazyVStack(spacing: 12) {
                ForEach(model.activePhotos) { photo in
                    OwnerPhotoCard(
                        photo: photo, model: model, onEdit: { editingPhoto = photo },
                        onDelete: { photoPendingDeletion = photo }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var archivedPhotosSection: some View {
        if !model.archivedPhotos.isEmpty {
            DisclosureGroup(isExpanded: $showArchived) {
                ForEach(model.archivedPhotos) { photo in
                    OwnerPhotoCard(
                        photo: photo, model: model, onEdit: { editingPhoto = photo },
                        onDelete: { photoPendingDeletion = photo }
                    )
                }
            } label: {
                Text(app.text(.propertyPhotoArchivedSection).replacingOccurrences(of: "{count}", with: "\(model.archivedPhotos.count)"))
                    .font(.caption.weight(.semibold))
            }
            .tint(Color.hpGreen)
        }
    }

    private func handlePickerSelection(_ items: [PhotosPickerItem]) async {
        var datasets: [Data] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) { datasets.append(data) }
        }
        await model.uploadPickedData(datasets)
        pickerItems = []
    }
}

private struct OwnerPhotoCard: View {
    let photo: UnitPhotoRecord
    @ObservedObject var model: UnitPhotosModel
    let onEdit: () -> Void
    let onDelete: () -> Void
    @State private var imageData: Data?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 12) {
                Group {
                    if let imageData, let image = UIImage(data: imageData) {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        ZStack {
                            Color.hpPaper
                            Image(systemName: "photo").foregroundStyle(Color.hpMuted)
                        }
                    }
                }
                .frame(width: 94, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hpLine))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        if photo.isCover { HPBadge(text: app.text(.propertyPhotoCover), tone: .success) }
                        HPBadge(text: app.text(photo.sharedWithTenants ? .propertyPhotoShared : .propertyPhotoPrivate), tone: photo.sharedWithTenants ? .info : .neutral)
                    }
                    Text(photo.caption.isEmpty ? app.text(.propertyPhotoCaption) : photo.caption)
                        .font(.caption.weight(.semibold)).lineLimit(2)
                    Text("\(app.text(.propertyPhotoSortOrder)): \(photo.sortOrder)")
                        .font(.caption2).foregroundStyle(Color.hpMuted)
                }
                Spacer()
                Menu {
                    Button(app.text(.propertyPhotoEdit), action: onEdit)
                    if !photo.isCover && !photo.isArchived {
                        Button(app.text(.propertyPhotoSetCover)) { Task { await model.setCover(photo) } }
                    }
                    Button(app.text(photo.sharedWithTenants ? .propertyPhotoPrivate : .propertyPhotoShared)) {
                        Task { await model.setSharing(photo, shared: !photo.sharedWithTenants) }
                    }
                    if photo.isArchived {
                        Button(app.text(.propertyPhotoRestore)) { Task { await model.archive(photo, archived: false) } }
                    } else {
                        Button(app.text(.propertyPhotoArchive), role: .destructive) { Task { await model.archive(photo, archived: true) } }
                    }
                    Divider()
                    Button(app.text(.propertyPhotoDelete), role: .destructive, action: onDelete)
                        .disabled(model.isMutating || model.isUploading)
                        .accessibilityIdentifier("property.photo.delete.\(photo.id)")
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 32, height: 32)
                }
            }
        }
        .padding(12)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.hpLine))
        .task(id: photo.id) {
            if let data = try? await model.imageData(for: photo), !Task.isCancelled { imageData = data }
        }
        .accessibilityIdentifier("property.photo.\(photo.id)")
    }

    @EnvironmentObject private var app: AppModel
}

private struct UnitPhotoEditView: View {
    let photo: UnitPhotoRecord
    @ObservedObject var model: UnitPhotosModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: UnitPhotoEditDraft
    @State private var closeGuard = UnsavedFormCloseGuard()
    private let initialDraft: UnitPhotoEditDraft

    init(photo: UnitPhotoRecord, model: UnitPhotosModel) {
        self.photo = photo
        self.model = model
        let initial = UnitPhotoEditDraft(photo: photo)
        _draft = State(initialValue: initial)
        initialDraft = initial
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    formFields
                    messages
                    saveButton
                }
                .padding(18)
            }
            .interactiveDismissDisabled(draft != initialDraft || model.isUploading || model.isMutating)
            .unsavedFormCloseAlert($closeGuard, language: app.language)
            .navigationTitle(app.text(.propertyPhotoEdit))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(app.text(.commonCancel)) {
                        closeGuard.requestClose(isDirty: draft != initialDraft, isSaving: model.isUploading || model.isMutating) { dismiss() }
                    }
                    .accessibilityIdentifier("photo.edit.cancel")
                }
            }
        }
    }

    @ViewBuilder
    private var formFields: some View {
        PropertyV2Copy.field(app.text(.propertyPhotoCaption), text: $draft.caption, placeholder: app.text(.propertyPhotoCaptionPlaceholder))
            .onChange(of: draft.caption) { _, value in
                if value.count > 240 { draft.caption = String(value.prefix(240)) }
            }
        PropertyV2Copy.field(app.text(.propertyPhotoSortOrder), text: Binding(
            get: { "\(draft.sortOrder)" },
            set: { draft.sortOrder = Int($0.filter(\.isNumber)) ?? -1 }
        ), keyboard: .numberPad)
        Toggle(isOn: $draft.sharedWithTenants) {
            Text(app.text(.propertyPhotoShareToggle)).font(.caption)
        }
        .tint(Color.hpGreen)
    }

    @ViewBuilder
    private var messages: some View {
        if let reason = draft.validationError {
            Text(PropertyV2Copy.validation(reason, app: app)).font(.caption).foregroundStyle(Color.hpRed)
        }
        if let error = model.error {
            Text(PropertyV2Copy.message(for: error, app: app)).font(.caption).foregroundStyle(Color.hpRed)
        }
    }

    private var saveButton: some View {
        Button(app.text(.commonSave)) {
            Task { if await model.update(photo, draft: draft) { dismiss() } }
        }
        .buttonStyle(HPPrimaryButtonStyle())
    }
}

// MARK: - Private acquisition details

struct PrivatePropertyDetailsView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: PrivateDetailsViewModel
    @State private var closeGuard = UnsavedFormCloseGuard()
    @State private var showDeleteConfirmation = false
    @State private var expandedGroups: Set<PrivateDetailGroup> = [.purchase, .ownership, .home]
    @State private var showMissingFields = false
    @State private var didApplyTarget = false
    @FocusState private var focusedField: PrivateDetailField?
    private let targetField: PrivateDetailField?

    init(
        propertyID: String,
        service: PropertyV2DataServicing,
        tokenProvider: @escaping () async throws -> String,
        targetField: PrivateDetailField? = nil
    ) {
        _model = StateObject(wrappedValue: PrivateDetailsViewModel(propertyID: propertyID, service: service, tokenProvider: tokenProvider))
        self.targetField = targetField == .purchaseYear ? .purchasedOn : targetField
        if let group = self.targetField?.group {
            _expandedGroups = State(initialValue: [group, .purchase, .home])
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                privacyHint
                loadingOrContent
                messages
            }
            .padding(16)
        }
        .accessibilityIdentifier("property.private-details.scroll")
        .background(Color.hpCanvas)
        .safeAreaInset(edge: .bottom) {
            if showDeleteConfirmation {
                deleteConfirmationCard
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)
            }
        }
        .navigationTitle(app.text(.propertyPrivateTitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.hpCanvas, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .interactiveDismissDisabled(model.isDirty || model.isBusy)
        .unsavedFormCloseAlert($closeGuard, language: app.language)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    closeGuard.requestClose(isDirty: model.isDirty, isSaving: model.isBusy) { dismiss() }
                } label: {
                    Label(app.text(.commonBack), systemImage: "chevron.left")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 36, minHeight: 44)
                }
                .disabled(model.isBusy)
                .accessibilityIdentifier("property.private.back")
            }
            ToolbarItem(placement: .topBarTrailing) {
                if model.mode == .viewing, model.hasLoaded, model.record != nil {
                    Button {
                        model.startEditing()
                    } label: {
                        Text(app.text(.commonEdit))
                    }
                    .disabled(model.isBusy)
                    .accessibilityIdentifier("property.private-details.edit")
                }
            }
        }
        .task { await model.load() }
        .onChange(of: model.hasLoaded) { _, loaded in
            guard loaded else { return }
            expandedGroups.formUnion(PrivateDetailGroup.allCases.filter { groupHasContent($0) })
            guard targetField != nil, !didApplyTarget else { return }
            didApplyTarget = true
            model.startEditing()
            if let group = targetField?.group { expandedGroups.insert(group) }
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                focusedField = targetField
            }
        }
        .onChange(of: model.draft) { _, _ in
            model.draftDidChange()
            if let field = model.draft.validationError?.field {
                expandedGroups.insert(field.group)
            }
        }
    }

    private var privacyHint: some View {
        Label(app.text(.propertyPrivateDetailsVisibleHint), systemImage: "lock.shield.fill")
            .font(.caption2.weight(.medium))
            .foregroundStyle(Color.hpGreen)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.hpGreenSoft.opacity(0.72))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    @ViewBuilder
    private var loadingOrContent: some View {
        if !model.hasLoaded && model.failedOperation == .load {
            loadFailure
        } else if !model.hasLoaded {
            ProgressView(app.text(.commonLoading))
                .frame(maxWidth: .infinity, minHeight: 180)
        } else if model.mode == .editing {
            editContent
        } else {
            viewContent
        }
    }

    private var loadFailure: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(app.text(.propertyPrivateDetailsLoadFailed))
                .font(.subheadline)
                .foregroundStyle(Color.hpRed)
                .fixedSize(horizontal: false, vertical: true)
            Button(app.text(.propertyPrivateDetailsRetry)) {
                Task { await model.load(force: true) }
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .accessibilityIdentifier("property.private-details.retry-load")
        }
        .hpCard()
    }

    @ViewBuilder
    private var viewContent: some View {
        if model.record == nil {
            emptyState
        } else {
            ledgerSummaryHeader
            ledgerViewGroup(.purchase, title: app.text(.propertyPrivateLedgerPurchase), icon: "cart.fill") {
                purchaseSummaryFields
            }
            ledgerViewGroup(.ownership, title: app.text(.propertyPrivateLedgerOwnership), icon: "building.columns.fill") {
                ownershipViewFields
            }
            ledgerViewGroup(.home, title: app.text(.propertyPrivateLedgerHome), icon: "house.fill") {
                homeViewFields
            }
            if groupHasContent(.insurance) || expandedGroups.contains(.insurance) {
                ledgerViewGroup(.insurance, title: app.text(.propertyPrivateLedgerInsurance), icon: "cross.case.fill") {
                    insuranceViewFields
                }
            }
            if groupHasContent(.tax) || expandedGroups.contains(.tax) {
                ledgerViewGroup(.tax, title: app.text(.propertyPrivateLedgerTax), icon: "percent") {
                    taxViewFields
                }
            }
            if groupHasContent(.costs) || expandedGroups.contains(.costs) {
                ledgerViewGroup(.costs, title: app.text(.propertyPrivateLedgerCosts), icon: "creditcard.fill") {
                    costsViewFields
                }
            }
            if groupHasContent(.notes) || expandedGroups.contains(.notes) {
                ledgerViewGroup(.notes, title: app.text(.propertyPrivateLedgerNotes), icon: "note.text") {
                    notesViewFields
                }
            }
            if !missingGroups.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { showMissingFields.toggle() }
                } label: {
                    Label(
                        showMissingFields ? app.text(.propertyPrivateLedgerHideMissing) : app.text(.propertyPrivateLedgerShowMissing),
                        systemImage: showMissingFields ? "chevron.up" : "chevron.down"
                    )
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.hpGreen)
                .accessibilityIdentifier("property.private-details.toggle-missing")
                if showMissingFields {
                    missingGroupsPanel
                }
            } else {
                Label(app.text(.propertyPrivateLedgerAllGroupsRecorded), systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.hpGreen)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    .accessibilityIdentifier("property.private-details.all-groups-recorded")
            }
            if let updatedAt = model.record?.updatedAt,
               let date = PropertyDate.display(String(updatedAt.prefix(10))) {
                Text(app.text(.propertyPrivateDetailsSavedAt).replacingOccurrences(of: "{date}", with: date))
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
            }
            if !showDeleteConfirmation {
                Button(role: .destructive) {
                    showDeleteConfirmation = true
                } label: {
                    Label(
                        model.isDeleting ? app.text(.propertyPrivateDetailsDeleting) : app.text(.propertyPrivateDetailsDelete),
                        systemImage: "trash"
                    )
                    .frame(maxWidth: .infinity, minHeight: 46)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.hpRed)
                .background(Color.hpRedSoft.opacity(0.7))
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .disabled(model.isBusy)
                .accessibilityIdentifier("property.private-details.delete")
                .accessibilityLabel(app.text(.propertyPrivateDetailsDeleteAccessibility))
            }
        }
    }

    private var deleteConfirmationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(app.text(.propertyPrivateDetailsDeleteTitle)).font(.headline)
            Text(app.text(.propertyPrivateDetailsDeleteMessage))
                .font(.caption).foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(app.text(.commonCancel)) {
                    showDeleteConfirmation = false
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .disabled(model.isBusy)
                .accessibilityIdentifier("property.private-details.cancel")
                Button {
                    Task {
                        let deleted = await model.delete()
                        showDeleteConfirmation = deleted
                    }
                } label: {
                    Text(model.isDeleting ? app.text(.propertyPrivateDetailsDeleting) : app.text(.propertyPrivateDetailsDeleteConfirm))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.hpRed)
                .disabled(model.isBusy)
                .accessibilityIdentifier("property.private-details.confirm")
            }
        }
        .padding(14)
        .background(Color.hpRedSoft.opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "lock.doc")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Color.hpGreen)
                .frame(width: 46, height: 46)
                .background(Color.hpGreenSoft)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(app.text(.propertyPrivateDetailsEmptyTitle)).font(.headline).foregroundStyle(Color.hpInk)
                .accessibilityIdentifier("property.private-details.empty-title")
            Text(app.text(.propertyPrivateDetailsEmptyMessage))
                .font(.caption)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                quickStart(.purchase, title: app.text(.propertyPrivateQuickPurchase), icon: "cart.fill")
                quickStart(.insurance, title: app.text(.propertyPrivateQuickInsurance), icon: "cross.case.fill")
                quickStart(.tax, title: app.text(.propertyPrivateQuickTax), icon: "percent")
                quickStart(.costs, title: app.text(.propertyPrivateQuickCosts), icon: "creditcard.fill")
            }
            Button(app.text(.propertyPrivateDetailsAdd)) { model.startEditing() }
                .buttonStyle(HPPrimaryButtonStyle())
                .disabled(!model.hasLoaded || model.isBusy)
                .accessibilityIdentifier("property.private-details.add")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hpCard(padding: 18)
    }

    private func quickStart(_ group: PrivateDetailGroup, title: String, icon: String) -> some View {
        Button {
            expandedGroups.insert(group)
            model.startEditing()
        } label: {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .padding(.horizontal, 10)
                .background(Color.hpCanvas)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.hpGreen)
        .accessibilityIdentifier("property.private-details.quick.\(group.rawValue)")
    }

    private var ledgerSummaryHeader: some View {
        HStack(spacing: 13) {
            Image(systemName: "lock.shield.fill")
                .font(.title3)
                .foregroundStyle(Color.hpGreen)
                .frame(width: 42, height: 42)
                .background(Color.hpGreenSoft)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(app.text(.propertyPrivateLedgerTitle)).font(.headline)
                Text(app.text(.propertyPrivateLedgerRecordedCount).replacingOccurrences(of: "{count}", with: "\(recordedFieldCount)"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.hpMuted)
            }
            Spacer()
            Button {
                model.startEditing()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .background(Color.hpCanvas)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("property.private-details.edit-summary")
        }
        .padding(15)
        .background(LinearGradient(colors: [Color.hpPaper, Color.hpGreenSoft.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17).stroke(Color.hpLine))
    }

    private var purchaseSummaryFields: some View {
        ledgerGrid {
            fact(app.text(.propertyPrivatePurchasePrice), model.draft.purchasePrice.isEmpty ? nil : [model.draft.purchasePrice, model.draft.purchaseCurrency].joined(separator: " "), identifier: "price")
            fact(app.text(.propertyPrivatePurchaseYear), PropertyDate.display(model.draft.purchaseYear), identifier: "purchase-year")
        }
    }

    private var ownershipViewFields: some View {
        ledgerGrid {
            fact(app.text(.propertyPrivateOwnershipType), ownershipTitle(model.draft.ownershipType), identifier: "ownership-type")
            fact(app.text(.propertyPrivateOwnershipEntity), model.draft.ownershipEntity, identifier: "ownership-entity")
            fact(app.text(.propertyPrivateParcelAPN), model.draft.parcelAPN, identifier: "parcel-apn")
        }
    }

    private var homeViewFields: some View {
        ledgerGrid {
            fact(app.text(.propertyPrivateYearBuilt), model.draft.yearBuilt, identifier: "year-built")
            fact(app.text(.propertyPrivateRenovatedYear), model.draft.renovatedYear, identifier: "renovated-year")
            fact(
                app.text(.propertyPrivateLotArea),
                model.draft.lotSquareFeet.isEmpty ? nil : app.text(.propertyPrivateDetailsLotValue).replacingOccurrences(of: "{value}", with: model.draft.lotSquareFeet),
                identifier: "lot-area"
            )
        }
    }

    private var insuranceViewFields: some View {
        VStack(alignment: .leading, spacing: 9) {
            ledgerGrid {
                fact(app.text(.propertyPrivateInsuranceProvider), model.draft.insuranceProvider, identifier: "insurance-provider")
                fact(app.text(.propertyPrivateInsurancePolicyNumber), model.draft.insurancePolicyNumber, identifier: "insurance-policy")
                fact(app.text(.propertyPrivateCoverageAmount), money(model.draft.insuranceCoverageAmount), identifier: "coverage-amount")
                fact(app.text(.propertyPrivateInsuranceRenewsOn), PropertyDate.display(model.draft.insuranceRenewsOn) ?? (model.draft.insuranceRenewsOn.isEmpty ? nil : model.draft.insuranceRenewsOn), identifier: "insurance-renews")
            }
            if model.draft.insuranceNote.nilIfEmpty != nil {
                noteBlock(app.text(.propertyPrivateInsuranceNote), value: model.draft.insuranceNote, identifier: "insurance-note")
            }
        }
    }

    private var taxViewFields: some View {
        VStack(alignment: .leading, spacing: 9) {
            fact(app.text(.propertyPrivateAnnualTax), money(model.draft.annualPropertyTax), identifier: "annual-tax")
            if model.draft.taxNote.nilIfEmpty != nil {
                noteBlock(app.text(.propertyPrivateTaxNote), value: model.draft.taxNote, identifier: "tax-note")
            }
        }
    }

    private var costsViewFields: some View {
        ledgerGrid {
            fact(app.text(.propertyPrivateHoaName), model.draft.hoaName, identifier: "hoa-name")
            fact(app.text(.propertyPrivateHoaAmount), [money(model.draft.hoaAmount), model.draft.hoaFrequency.map(frequencyTitle)].compactMap { $0 }.joined(separator: " · ").nilIfEmpty, identifier: "hoa-amount")
            fact(app.text(.propertyPrivateMortgageLender), model.draft.mortgageLender, identifier: "mortgage-lender")
            fact(app.text(.propertyPrivateMortgageMonthly), money(model.draft.mortgageMonthlyAmount), identifier: "mortgage-monthly")
        }
    }

    private var notesViewFields: some View {
        VStack(alignment: .leading, spacing: 9) {
            if model.draft.insuranceNote.nilIfEmpty != nil {
                noteBlock(app.text(.propertyPrivateInsuranceNote), value: model.draft.insuranceNote, identifier: "insurance-note")
            }
            if model.draft.taxNote.nilIfEmpty != nil {
                noteBlock(app.text(.propertyPrivateTaxNote), value: model.draft.taxNote, identifier: "tax-note")
            }
            noteBlock(app.text(.propertyPrivateNote), value: model.draft.privateNote, identifier: "private-note")
        }
    }

    private var missingGroupsPanel: some View {
        VStack(spacing: 0) {
            ForEach(Array(missingGroups.enumerated()), id: \.element) { index, group in
                Button {
                    expandedGroups.insert(group)
                    model.startEditing()
                } label: {
                    HStack {
                        Text(groupTitle(group)).font(.caption.weight(.semibold))
                        Spacer()
                        Text(app.text(.propertyPrivateLedgerAddGroup).replacingOccurrences(of: "{group}", with: ""))
                            .font(.caption2)
                        Image(systemName: "plus.circle.fill").foregroundStyle(Color.hpGreen)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("property.private-details.missing-group.\(group.rawValue)")
                if index < missingGroups.count - 1 { Divider().overlay(Color.hpLine.opacity(0.6)) }
            }
        }
        .padding(.horizontal, 13)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.hpLine))
    }

    private func ledgerGrid<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8, content: content)
    }

    private func ledgerViewGroup<Content: View>(_ group: PrivateDetailGroup, title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        let expanded = expandedGroups.contains(group)
        return VStack(alignment: .leading, spacing: 11) {
            Button {
                if expanded { expandedGroups.remove(group) } else { expandedGroups.insert(group) }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: icon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.hpGreen)
                        .frame(width: 27, height: 27)
                        .background(Color.hpGreenSoft)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    Text(title).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 4)
                    if !groupHasContent(group) {
                        Text(app.text(.propertyPrivateLedgerEmptyGroup)).font(.caption2).foregroundStyle(Color.hpSubtle)
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.hpSubtle)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("property.private-details.group.\(group.rawValue)")
            if expanded {
                content()
                Button {
                    model.startEditing()
                    expandedGroups.insert(group)
                } label: {
                    Label("\(app.text(.commonEdit)) · \(title)", systemImage: "square.and.pencil")
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 36)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.hpGreen)
                .accessibilityIdentifier("property.private-details.edit-group.\(group.rawValue)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.hpLine.opacity(0.8)))
    }

    private func groupTitle(_ group: PrivateDetailGroup) -> String {
        switch group {
        case .purchase: app.text(.propertyPrivateLedgerPurchase)
        case .ownership: app.text(.propertyPrivateLedgerOwnership)
        case .home: app.text(.propertyPrivateLedgerHome)
        case .insurance: app.text(.propertyPrivateLedgerInsurance)
        case .tax: app.text(.propertyPrivateLedgerTax)
        case .costs: app.text(.propertyPrivateLedgerCosts)
        case .notes: app.text(.propertyPrivateLedgerNotes)
        }
    }

    private func ownershipTitle(_ type: PrivateOwnershipType?) -> String? {
        guard let type else { return nil }
        switch type {
        case .individual: return app.text(.propertyPrivateOwnershipIndividual)
        case .joint: return app.text(.propertyPrivateOwnershipJoint)
        case .trust: return app.text(.propertyPrivateOwnershipTrust)
        case .llc: return app.text(.propertyPrivateOwnershipLLC)
        case .other: return app.text(.propertyPrivateOwnershipOther)
        }
    }

    private func frequencyTitle(_ frequency: PrivateHoaFrequency) -> String {
        switch frequency {
        case .monthly: app.text(.propertyPrivateFrequencyMonthly)
        case .quarterly: app.text(.propertyPrivateFrequencyQuarterly)
        case .annually: app.text(.propertyPrivateFrequencyAnnually)
        }
    }

    private func money(_ value: String) -> String? {
        value.nilIfEmpty == nil ? nil : value
    }

    private var recordedFieldCount: Int {
        model.draft.populatedFieldCount
    }

    private var missingGroups: [PrivateDetailGroup] {
        model.draft.missingQuickStartGroups
    }

    private func groupHasContent(_ group: PrivateDetailGroup) -> Bool {
        model.draft.hasContent(in: group)
    }

    private func noteBlock(_ title: String, value: String, identifier: String) -> some View {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(Color.hpMuted)
            Text(trimmed.isEmpty ? app.text(.propertyPrivateDetailsNotSet) : value)
                .font(.subheadline)
                .foregroundStyle(trimmed.isEmpty ? Color.hpSubtle : Color.hpInk)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("property.private-details.view.\(identifier)")
    }

    private func fact(_ label: String, _ value: String?, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption2).foregroundStyle(Color.hpMuted).lineLimit(2)
            Text(value.flatMap { $0.nilIfEmpty } ?? app.text(.propertyPrivateDetailsNotSet))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(value?.nilIfEmpty == nil ? Color.hpSubtle : Color.hpInk)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
        .padding(10)
        .background(Color.hpCanvas.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("property.private-details.view.\(identifier)")
    }

    private func privateCard<Content: View>(title: String, systemImage: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.hpInk)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hpCard(padding: 14)
    }

    @ViewBuilder
    private var editContent: some View {
        Text(app.text(.propertyPrivateLedgerPurchase))
            .font(.caption.weight(.bold))
            .foregroundStyle(Color.hpMuted)
            .textCase(.uppercase)
        editGroup(.purchase, title: app.text(.propertyPrivateLedgerPurchase), icon: "cart.fill") {
            HStack(alignment: .top, spacing: 8) {
                editField(app.text(.propertyPrivatePurchaseYear), text: $model.draft.purchaseYear, keyboard: .numbersAndPunctuation, identifier: "purchase-year", field: .purchasedOn)
                if !model.draft.purchaseYear.isEmpty {
                    Button(app.text(.commonClearDate)) {
                        model.draft.purchaseYear = ""
                        model.draft.purchasedOn = ""
                    }
                    .font(.caption2.weight(.semibold))
                    .tint(Color.hpMuted)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("property.private-details.clear-date")
                }
            }
            Text(app.text(.propertyPrivatePurchaseDateHint))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
            editField(app.text(.propertyPrivatePurchasePrice), text: $model.draft.purchasePrice, keyboard: .decimalPad, identifier: "purchase-price", field: .purchasePrice)
            editField(app.text(.propertyAssetCurrency), text: $model.draft.purchaseCurrency, keyboard: .asciiCapable, identifier: "currency", field: nil)
                .onChange(of: model.draft.purchaseCurrency) { _, value in
                    model.draft.purchaseCurrency = String(value.prefix(3)).uppercased()
                }
        }

        editGroup(.ownership, title: app.text(.propertyPrivateLedgerOwnership), icon: "building.columns.fill") {
            pickerField(app.text(.propertyPrivateOwnershipType), selection: $model.draft.ownershipType, values: PrivateOwnershipType.allCases) { type in
                ownershipTitle(type) ?? type.rawValue
            }
            editField(app.text(.propertyPrivateOwnershipEntity), text: $model.draft.ownershipEntity, keyboard: .default, identifier: "ownership-entity", field: .ownershipEntity)
            editField(app.text(.propertyPrivateParcelAPN), text: $model.draft.parcelAPN, keyboard: .asciiCapable, identifier: "parcel-apn", field: .parcelAPN)
        }

        editGroup(.home, title: app.text(.propertyPrivateLedgerHome), icon: "house.fill") {
            editField(app.text(.propertyPrivateYearBuilt), text: $model.draft.yearBuilt, keyboard: .numberPad, identifier: "year-built", field: .yearBuilt)
            editField(app.text(.propertyPrivateRenovatedYear), text: $model.draft.renovatedYear, keyboard: .numberPad, identifier: "renovated-year", field: .renovatedYear)
            editField(app.text(.propertyPrivateLotArea), text: $model.draft.lotSquareFeet, keyboard: .numberPad, identifier: "lot-area", field: .lotSize)
        }

        editGroup(.insurance, title: app.text(.propertyPrivateLedgerInsurance), icon: "cross.case.fill") {
            editField(app.text(.propertyPrivateInsuranceProvider), text: $model.draft.insuranceProvider, keyboard: .default, identifier: "insurance-provider", field: .insuranceProvider)
            editField(app.text(.propertyPrivateInsurancePolicyNumber), text: $model.draft.insurancePolicyNumber, keyboard: .asciiCapable, identifier: "insurance-policy", field: .insurancePolicyNumber)
            editField(app.text(.propertyPrivateCoverageAmount), text: $model.draft.insuranceCoverageAmount, keyboard: .decimalPad, identifier: "coverage-amount", field: .insuranceCoverageAmount)
            dateField(app.text(.propertyPrivateInsuranceRenewsOn), text: $model.draft.insuranceRenewsOn, identifier: "insurance-renews", field: .insuranceRenewsOn)
            multiline(app.text(.propertyPrivateInsuranceNote), text: $model.draft.insuranceNote, limit: 4_000, identifier: "insurance-note", field: .insuranceNote)
        }

        editGroup(.tax, title: app.text(.propertyPrivateLedgerTax), icon: "percent") {
            editField(app.text(.propertyPrivateAnnualTax), text: $model.draft.annualPropertyTax, keyboard: .decimalPad, identifier: "annual-tax", field: .annualPropertyTax)
            multiline(app.text(.propertyPrivateTaxNote), text: $model.draft.taxNote, limit: 4_000, identifier: "tax-note", field: .taxNote)
        }

        editGroup(.costs, title: app.text(.propertyPrivateLedgerCosts), icon: "creditcard.fill") {
            editField(app.text(.propertyPrivateHoaName), text: $model.draft.hoaName, keyboard: .default, identifier: "hoa-name", field: .hoaName)
            editField(app.text(.propertyPrivateHoaAmount), text: $model.draft.hoaAmount, keyboard: .decimalPad, identifier: "hoa-amount", field: .hoaAmount)
            pickerField(app.text(.propertyPrivateHoaFrequency), selection: $model.draft.hoaFrequency, values: PrivateHoaFrequency.allCases) { frequency in
                frequencyTitle(frequency)
            }
            editField(app.text(.propertyPrivateMortgageLender), text: $model.draft.mortgageLender, keyboard: .default, identifier: "mortgage-lender", field: .mortgageLender)
            editField(app.text(.propertyPrivateMortgageMonthly), text: $model.draft.mortgageMonthlyAmount, keyboard: .decimalPad, identifier: "mortgage-monthly", field: .mortgageMonthlyAmount)
        }

        editGroup(.notes, title: app.text(.propertyPrivateLedgerNotes), icon: "note.text") {
            multiline(app.text(.propertyPrivateNote), text: $model.draft.privateNote, limit: 8_000, identifier: "private-note", field: .privateNote)
        }

        HStack(spacing: 10) {
            Button(app.text(.commonCancel)) {
                closeGuard.requestClose(isDirty: model.isDirty, isSaving: model.isBusy) {
                    model.cancelEditing()
                }
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .disabled(model.isBusy)
            .accessibilityIdentifier("property.private-details.cancel")
            Button(model.isSaving ? app.text(.commonSaving) : app.text(.commonSave)) {
                focusedField = nil
                Task {
                    if await model.save() { dismiss() }
                    else if let field = model.draft.validationError?.field {
                        expandedGroups.insert(field.group)
                        focusedField = field
                    }
                }
            }
            .buttonStyle(HPPrimaryButtonStyle())
            .disabled(model.isBusy)
            .accessibilityIdentifier("property.private-details.save")
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private func editGroup<Content: View>(_ group: PrivateDetailGroup, title: String, icon: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        let expanded = Binding<Bool>(
            get: { expandedGroups.contains(group) },
            set: { value in
                if value { expandedGroups.insert(group) } else { expandedGroups.remove(group) }
            }
        )
        DisclosureGroup(isExpanded: expanded) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 11)], alignment: .leading, spacing: 12) {
                content()
            }
            .padding(.top, 12)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.hpGreen)
                    .frame(width: 27, height: 27)
                    .background(Color.hpGreenSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                if groupHasContent(group) {
                    Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(Color.hpGreen)
                }
            }
        }
        .tint(Color.hpMuted)
        .padding(13)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.hpLine.opacity(0.8)))
        .accessibilityIdentifier("property.private-details.editor-group.\(group.rawValue)")
    }

    private func pickerField<T: Hashable & Identifiable>(
        _ title: String,
        selection: Binding<T?>,
        values: [T],
        label: @escaping (T) -> String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(Color.hpMuted)
            Picker(title, selection: selection) {
                Text(app.text(.propertyR7NotSet)).tag(T?.none)
                ForEach(values) { value in
                    Text(label(value)).tag(T?.some(value))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
            .padding(.horizontal, 9)
            .background(Color.hpPaper)
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.hpLine))
        }
    }

    @ViewBuilder
    private var messages: some View {
        if let invalid = model.draft.validationError, model.mode == .editing {
            Text(PropertyV2Copy.message(for: .invalidPrivateDetails(invalid), app: app))
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.hpRed)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("property.private-details.validation-error")
        }
        if model.failedOperation == .save {
            if model.error == .configuration {
                Text("\(app.text(.propertyPrivateDetailsSaveFailed))\n\(PropertyV2Copy.message(for: .configuration, app: app))")
                    .font(.caption)
                    .foregroundStyle(Color.hpRed)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("property.private-details.save-error")
            } else {
                Text(app.text(.propertyPrivateDetailsSaveFailed))
                    .font(.caption)
                    .foregroundStyle(Color.hpRed)
                    .accessibilityIdentifier("property.private-details.save-error")
            }
        } else if model.failedOperation == .delete {
            Text(app.text(.propertyPrivateDetailsDeleteFailed))
                .font(.caption)
                .foregroundStyle(Color.hpRed)
                .accessibilityIdentifier("property.private-details.delete-error")
            Button(app.text(.commonRetry)) { showDeleteConfirmation = true }
                .font(.caption.weight(.semibold))
                .tint(Color.hpGreen)
                .disabled(model.isBusy)
                .accessibilityIdentifier("property.private-details.delete-retry")
        } else if let error = model.error, model.draft.validationError == nil {
            Text(PropertyV2Copy.message(for: error, app: app))
                .font(.caption)
                .foregroundStyle(Color.hpRed)
        }
        if model.didSave {
            Label(app.text(.propertyPrivateSaved), systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.hpGreen)
                .accessibilityIdentifier("property.private-details.saved")
        }
        if model.didDelete {
            Label(app.text(.propertyPrivateDetailsDeleted), systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.hpGreen)
                .accessibilityIdentifier("property.private-details.deleted")
        }
    }

    @ViewBuilder
    private func editField(_ title: String, text: Binding<String>, keyboard: UIKeyboardType, identifier: String, field: PrivateDetailField?) -> some View {
        let fieldView = PropertyV2Copy.field(
            title,
            text: text,
            keyboard: keyboard,
            identifier: "property.private-details.field.\(identifier)"
        )
        if let field {
            fieldView.focused($focusedField, equals: field)
        } else {
            fieldView
        }
    }

    private func dateField(_ title: String, text: Binding<String>, identifier: String, field: PrivateDetailField) -> some View {
        PropertyV2Copy.dateField(
            title,
            text: text,
            app: app,
            accessibilityIdentifier: "property.private-details.field.\(identifier)",
            clearAccessibilityIdentifier: "property.private-details.clear-date.\(identifier)"
        )
    }

    private func multiline(_ title: String, text: Binding<String>, limit: Int, identifier: String, field: PrivateDetailField) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(Color.hpMuted)
                Spacer(minLength: 8)
                Text(app.text(.propertyPrivateDetailsCharacters)
                    .replacingOccurrences(of: "{count}", with: "\(text.wrappedValue.count)")
                    .replacingOccurrences(of: "{limit}", with: "\(limit)"))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(text.wrappedValue.count >= limit ? Color.hpAmber : Color.hpSubtle)
            }
            TextField("", text: text, axis: .vertical)
                .lineLimit(3...7)
                .padding(10)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.hpLine))
                .onChange(of: text.wrappedValue) { _, value in
                    if value.count > limit { text.wrappedValue = String(value.prefix(limit)) }
                }
                .focused($focusedField, equals: field)
                .accessibilityIdentifier("property.private-details.field.\(identifier)")
        }
    }
}

// MARK: - Assets

struct PropertyAssetsView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var model: PropertyAssetsModel
    @State private var editing: AssetEditorMode?
    @State private var assetPendingDeletion: PropertyAssetRecord?

    enum AssetEditorMode: Identifiable {
        case new, edit(PropertyAssetRecord)
        var id: String {
            switch self {
            case .new: "new"
            case let .edit(asset): asset.id
            }
        }
    }

    init(propertyID: String, units: [UnitRecord], initialUnitID: String? = nil, initialScope: PropertyContentScope? = nil, service: PropertyV2DataServicing, tokenProvider: @escaping () async throws -> String) {
        let scopedUnits = units.filter { $0.propertyId == propertyID }
        _model = StateObject(wrappedValue: PropertyAssetsModel(
            propertyID: propertyID,
            units: scopedUnits,
            initialUnitID: initialUnitID,
            initialScope: initialScope,
            service: service,
            tokenProvider: tokenProvider
        ))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerAndAddButton
                if !model.assets.isEmpty { summaryStrip }
                searchField
                filterBar
                errorMessage
                assetsContent
                documentsLater
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
        }
        .accessibilityIdentifier("property.assets.scroll")
        .background(Color.hpCanvas)
        .navigationTitle(app.text(.propertyAssetsTitle))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    dismiss()
                } label: {
                    Label(app.text(.commonBack), systemImage: "chevron.left")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(HPServiceToolbarIconButtonStyle())
                .accessibilityIdentifier("property.assets.back")
            }
        }
        .task { await model.load() }
        .refreshable { await model.load() }
        .sheet(item: $editing) { mode in
            editor(for: mode)
        }
        .alert(
            app.text(.propertyAssetDelete),
            isPresented: Binding(
                get: { assetPendingDeletion != nil },
                set: { if !$0 { assetPendingDeletion = nil } }
            )
        ) {
            Button(app.text(.commonDelete), role: .destructive) {
                guard let asset = assetPendingDeletion else { return }
                assetPendingDeletion = nil
                Task { _ = await model.delete(asset) }
            }
            Button(app.text(.commonCancel), role: .cancel) { assetPendingDeletion = nil }
        } message: {
            Text(app.text(.propertyAssetDeleteConfirm))
        }
    }

    private var activeAssets: [PropertyAssetRecord] {
        model.scopedAssets.filter { !$0.isArchived }
    }

    private var warrantyRecordCount: Int {
        activeAssets.filter { AssetFormatting.warrantyState($0) != .none }.count
    }

    private var summaryItems: [HPServiceSummaryItem] {
        [
            HPServiceSummaryItem(
                id: "assets",
                value: "\(activeAssets.count)",
                label: app.text(.propertyAssetsTitle),
                icon: "wrench.and.screwdriver.fill"
            ),
            HPServiceSummaryItem(
                id: "warranty",
                value: "\(warrantyRecordCount)",
                label: app.text(.propertyAssetWarranty),
                icon: "checkmark.shield.fill",
                tone: .info
            ),
            HPServiceSummaryItem(
                id: "archived",
                value: "\(model.scopedAssets.filter(\.isArchived).count)",
                label: app.text(.commonArchive),
                icon: "archivebox",
                tone: .neutral
            )
        ]
    }

    @ViewBuilder
    private var summaryStrip: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 10) {
                ForEach(summaryItems) { item in
                    HStack(spacing: 9) {
                        Image(systemName: item.icon)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(item.tone.foreground)
                            .frame(width: 24)
                        Text(item.value)
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(Color.hpInk)
                        Text(item.label)
                            .font(.caption)
                            .foregroundStyle(Color.hpMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 36)
                }
            }
            .hpCard(padding: 14)
        } else {
            HPServiceSummaryStrip(items: summaryItems)
        }
    }

    @ViewBuilder
    private var headerAndAddButton: some View {
        HPServicePageIntro(
            icon: "wrench.and.screwdriver.fill",
            title: app.text(.propertyAssetsTitle),
            subtitle: app.text(.propertyAssetsSubtitle)
        )
        Button { editing = .new } label: {
            Label(app.text(.propertyAddAsset), systemImage: "plus")
        }
        .buttonStyle(HPPrimaryButtonStyle())
        .accessibilityIdentifier("property.asset.add")
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.hpMuted)
            TextField(app.text(.propertyAssetSearch), text: $model.query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.subheadline)
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 46)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(Color.hpLine, lineWidth: 1)
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryFilter
                if !model.units.isEmpty { unitFilter }
                Toggle(app.text(.propertyAssetShowArchived), isOn: $model.showsArchived)
                    .toggleStyle(AssetArchiveToggleStyle())
                    .accessibilityIdentifier("property.assets.show-archived")
            }
            .padding(.vertical, 1)
        }
    }

    private var categoryFilter: some View {
        let title = model.categoryFilter.map { PropertyV2Copy.category($0, app: app) } ?? app.text(.propertyAllCategories)
        return Menu {
            Button(app.text(.propertyAllCategories)) { model.categoryFilter = nil }
            ForEach(AssetCategory.allCases) { category in
                Button(PropertyV2Copy.category(category, app: app)) { model.categoryFilter = category }
            }
        } label: {
            filterChip(title: title, isSelected: model.categoryFilter != nil)
        }
        .accessibilityLabel(Text(app.text(.propertyAssetCategory)))
        .accessibilityValue(Text(title))
        .accessibilityIdentifier("property.assets.category-filter")
    }

    private var unitFilter: some View {
        let title: String
        switch model.scopeFilter {
        case .publicArea:
            title = CopyTable.text(.propertyHubPublicScope, language: app.language)
        case let .unit(unitID):
            title = model.units.first(where: { $0.id == unitID })?.name ?? app.text(.propertyAssetUnit)
        case .all:
            title = app.language == .zhHans ? "房产全部资产" : "All property assets"
        }
        return Menu {
            Button(CopyTable.text(.propertyHubPublicScope, language: app.language)) { model.scopeFilter = .publicArea }
            ForEach(model.units) { unit in
                Button(unit.name) { model.scopeFilter = .unit(unit.id) }
            }
            Button(app.language == .zhHans ? "全部（公共 + 单元）" : "All (public + units)") { model.scopeFilter = .all }
        } label: {
            filterChip(title: title, isSelected: model.scopeFilter != .all)
        }
        .accessibilityLabel(Text(app.text(.propertyAssetUnit)))
        .accessibilityValue(Text(title))
        .accessibilityIdentifier("property.assets.unit-filter")
    }

    private func filterChip(title: String, isSelected: Bool) -> some View {
        HPServiceFilterChip(title: title, isSelected: isSelected, action: {})
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .frame(minHeight: 44)
    }

    @ViewBuilder
    private var errorMessage: some View {
        if let error = model.error {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .top, spacing: 11) {
                    HPServiceIcon(systemName: "exclamationmark.triangle.fill", tone: .danger, size: 36)
                    Text(PropertyV2Copy.message(for: error, app: app))
                        .font(.caption)
                        .foregroundStyle(Color.hpRed)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("property.assets.error")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button(app.text(.commonRetry)) { Task { await model.load() } }
                    .buttonStyle(HPSecondaryButtonStyle())
            }
            .padding(14)
            .background(Color.hpRedSoft.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                    .stroke(Color.hpRed.opacity(0.16), lineWidth: 1)
            }
        }
    }

    @ViewBuilder
    private var assetsContent: some View {
        if model.isLoading && model.assets.isEmpty {
            HStack(spacing: 12) {
                ProgressView().tint(Color.hpGreen)
                Text(app.text(.commonLoading))
                    .font(.subheadline)
                    .foregroundStyle(Color.hpMuted)
                Spacer(minLength: 0)
            }
            .padding(18)
            .frame(minHeight: 94)
            .hpCard()
        } else if model.hasLoadedOnce && model.error == nil && model.filteredAssets.isEmpty {
            HPStatePanel(
                title: app.text(.propertyAssetsTitle),
                message: app.text(.propertyNoAssets),
                icon: "wrench.and.screwdriver",
                tone: .neutral
            )
        } else {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(model.filteredAssets) { asset in
                    AssetCard(
                        asset: asset,
                        model: model,
                        onEdit: { editing = .edit(asset) },
                        onDelete: { assetPendingDeletion = asset }
                    )
                }
            }
        }
    }

    private var documentsLater: some View {
        Label(app.text(.propertyAssetDocumentsLater), systemImage: "paperclip")
            .font(.caption2)
            .foregroundStyle(Color.hpSubtle)
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.center)
            .padding(.bottom, 4)
    }

    @ViewBuilder
    private func editor(for mode: AssetEditorMode) -> some View {
        switch mode {
        case .new:
            AssetEditView(model: model, asset: nil, initialUnitID: newAssetInitialUnitID)
                .environmentObject(app)
        case let .edit(asset):
            AssetEditView(model: model, asset: asset, initialUnitID: asset.unitId)
                .environmentObject(app)
        }
    }

    private var newAssetInitialUnitID: String? {
        model.newAssetUnitID
    }
}

private struct AssetCard: View {
    let asset: PropertyAssetRecord
    @ObservedObject var model: PropertyAssetsModel
    let onEdit: () -> Void
    let onDelete: () -> Void
    @EnvironmentObject private var app: AppModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                HPServiceIcon(systemName: categoryIcon, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(assetTitle)
                        .font(.headline)
                        .foregroundStyle(Color.hpInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(PropertyV2Copy.category(asset.categoryValue, app: app) + " · " + (asset.unitId == nil
                        ? CopyTable.text(.propertyHubPublicScope, language: app.language)
                        : model.unitName(for: asset)))
                        .font(.caption)
                        .foregroundStyle(Color.hpMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    if asset.isArchived {
                        HPBadge(text: app.text(.commonArchive), tone: .neutral)
                            .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
                Menu {
                    Button(app.text(.commonEdit), action: onEdit)
                    Button(app.text(asset.isArchived ? .propertyAssetRestore : .propertyAssetArchive)) {
                        Task { _ = await model.update(asset, draft: AssetDraft(asset: asset), archived: !asset.isArchived) }
                    }
                    Button(app.text(.commonDelete), role: .destructive, action: onDelete)
                        .accessibilityIdentifier("property.asset.delete.\(asset.id)")
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.hpMuted)
                        .frame(width: 44, height: 44)
                        .background(Color.hpCanvas)
                        .clipShape(Circle())
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(app.text(.commonMore))
                .accessibilityIdentifier("property.asset.menu.\(asset.id)")
                .accessibilityElement(children: .ignore)
            }

            HStack(spacing: 7) {
                Image(systemName: warrantyIcon)
                    .font(.caption.weight(.semibold))
                HPBadge(text: warrantyText, tone: AssetFormatting.warrantyState(asset).tone)
            }
            .foregroundStyle(AssetFormatting.warrantyState(asset).tone.foreground)

            if hasDetails {
                VStack(alignment: .leading, spacing: 7) {
                    if let purchased = PropertyDate.display(asset.purchasedOn ?? asset.purchasedYear.map(String.init)) {
                        HPServiceMetaRow(
                            icon: "calendar",
                            text: app.text(.propertyAssetPurchased) + " · " + purchased
                        )
                    }
                    if let price = AssetFormatting.price(asset) {
                        HPServiceMetaRow(icon: "tag", text: price)
                    }
                    if !asset.serialNumber.isEmpty {
                        HPServiceMetaRow(
                            icon: "number",
                            text: app.text(.propertyAssetSerial) + " · " + asset.serialNumber
                        )
                    }
                    if !asset.supplierName.isEmpty {
                        HPServiceMetaRow(icon: "storefront", text: asset.supplierName)
                    }
                }
                .padding(.vertical, 1)
            }

            if !asset.notes.isEmpty {
                Text(asset.notes)
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if hasContactActions {
                HStack(spacing: 9) {
                    if let phone = [asset.supportPhone, asset.supplierPhone].first(where: { AssetDraft.validPhone($0) }),
                       let url = AssetFormatting.dialURL(phone) {
                        Button { openURL(url) } label: {
                            Label(app.text(.propertyAssetCall), systemImage: "phone.fill")
                        }
                        .buttonStyle(AssetContactButtonStyle())
                    }
                    if let website = [asset.supportWebsite, asset.supplierWebsite].compactMap({ AssetDraft.openableWebsiteURL($0) }).first {
                        let url = website
                        Button { openURL(url) } label: {
                            Label(app.text(.propertyAssetWebsite), systemImage: "safari")
                        }
                        .buttonStyle(AssetContactButtonStyle())
                    }
                }
            }
        }
        .padding(15)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                .stroke(Color.hpLine, lineWidth: 1)
        }
        .shadow(color: Color.hpInk.opacity(0.025), radius: 8, x: 0, y: 3)
        .accessibilityIdentifier("property.asset.\(asset.id)")
    }

    private var assetTitle: String {
        let title = [asset.brand, asset.model]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return title.isEmpty ? PropertyV2Copy.category(asset.categoryValue, app: app) : title
    }

    private var hasDetails: Bool {
        PropertyDate.display(asset.purchasedOn ?? asset.purchasedYear.map(String.init)) != nil
            || AssetFormatting.price(asset) != nil
            || !asset.serialNumber.isEmpty
            || !asset.supplierName.isEmpty
    }

    private var hasContactActions: Bool {
        let hasPhone = [asset.supportPhone, asset.supplierPhone]
            .contains { AssetFormatting.dialURL($0) != nil }
        let hasWebsite = [asset.supportWebsite, asset.supplierWebsite]
            .contains { AssetDraft.openableWebsiteURL($0) != nil }
        return hasPhone || hasWebsite
    }

    private var categoryIcon: String {
        switch asset.categoryValue {
        case .appliance: "refrigerator"
        case .hvac: "fan"
        case .waterHeater: "drop.fill"
        case .roof: "house.lodge"
        case .electrical: "bolt.fill"
        case .plumbing: "wrench.fill"
        case .smokeDetector: "smoke.fill"
        case .security: "lock.shield.fill"
        case .furniture: "sofa.fill"
        case .other: "wrench.and.screwdriver.fill"
        }
    }

    private var warrantyIcon: String {
        switch AssetFormatting.warrantyState(asset) {
        case .active, .openEnded: "checkmark.shield.fill"
        case .upcoming: "clock.badge.checkmark"
        case .expired, .uncertain: "exclamationmark.shield.fill"
        case .none: "shield"
        }
    }

    private var warrantyText: String {
        switch AssetFormatting.warrantyState(asset) {
        case .none: return app.text(.propertyAssetWarrantyNone)
        case .active:
            let endInput = asset.warrantyEndsOn ?? asset.warrantyEndsYear.map(String.init)
            if let end = PropertyDate.display(endInput) {
                return app.text(.propertyAssetWarrantyThrough).replacingOccurrences(of: "{date}", with: end)
            }
            return app.text(.propertyAssetWarrantyActive)
        case .upcoming:
            let startInput = asset.warrantyStartsOn ?? asset.warrantyStartsYear.map(String.init)
            let date = PropertyDate.display(startInput) ?? startInput ?? ""
            return app.text(.propertyAssetWarrantyUpcoming).replacingOccurrences(of: "{date}", with: date)
        case .expired:
            let endInput = asset.warrantyEndsOn ?? asset.warrantyEndsYear.map(String.init)
            let date = PropertyDate.display(endInput) ?? endInput ?? ""
            return app.text(.propertyAssetWarrantyExpired).replacingOccurrences(of: "{date}", with: date)
        case .openEnded:
            let value = asset.warrantyStartsOn ?? asset.warrantyStartsYear.map(String.init)
            let date = PropertyDate.display(value) ?? value ?? ""
            return app.text(.propertyAssetWarrantyStarted).replacingOccurrences(of: "{date}", with: date)
        case .uncertain:
            return app.text(.propertyAssetWarrantyUncertain)
        }
    }
}

private struct AssetContactButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.center)
            .foregroundStyle(Color.hpGreenDark)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .background(Color.hpGreenSoft.opacity(configuration.isPressed ? 0.65 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

private struct AssetArchiveToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: configuration.isOn ? "archivebox.fill" : "archivebox")
                    .font(.caption.weight(.semibold))
                configuration.label
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(configuration.isOn ? Color.hpGreenDark : Color.hpMuted)
            .padding(.horizontal, 13)
            .frame(minHeight: 44)
            .background(configuration.isOn ? Color.hpGreenSoft : Color.hpPaper)
            .clipShape(Capsule())
            .overlay {
                Capsule().stroke(configuration.isOn ? Color.hpGreen.opacity(0.22) : Color.hpLine, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? [.isSelected] : [])
    }
}

private struct AssetEditView: View {
    @ObservedObject var model: PropertyAssetsModel
    let asset: PropertyAssetRecord?
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AssetDraft
    @State private var closeGuard = UnsavedFormCloseGuard()
    @State private var didAttemptSave = false
    private let initialDraft: AssetDraft

    init(model: PropertyAssetsModel, asset: PropertyAssetRecord?, initialUnitID: String?) {
        self.model = model
        self.asset = asset
        let initial = asset.map(AssetDraft.init) ?? AssetDraft(unitID: initialUnitID)
        _draft = State(initialValue: initial)
        initialDraft = initial
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HPServicePageIntro(
                        icon: asset == nil ? "plus.circle.fill" : "wrench.and.screwdriver.fill",
                        title: app.text(asset == nil ? .propertyAddAsset : .propertyEditAsset),
                        subtitle: app.text(.propertyAssetsSubtitle)
                    )
                    basicsSection
                    purchaseSection
                    warrantySection
                    supplierSection
                    notesSection
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }
            .accessibilityIdentifier("asset.form.scroll")
            .background(Color.hpCanvas)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    validationMessages
                    saveButton
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 10)
                .background(Color.hpPaper)
                .overlay(alignment: .top) {
                    Rectangle().fill(Color.hpLine).frame(height: 1)
                }
            }
            .interactiveDismissDisabled(draft != initialDraft || model.isSaving)
            .unsavedFormCloseAlert($closeGuard, language: app.language)
            .navigationTitle(app.text(asset == nil ? .propertyAddAsset : .propertyEditAsset))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(app.text(.commonCancel)) {
                        closeGuard.requestClose(isDirty: draft != initialDraft, isSaving: model.isSaving) { dismiss() }
                    }
                    .buttonStyle(HPServiceToolbarButtonStyle())
                    .disabled(model.isSaving)
                    .accessibilityIdentifier("asset.form.cancel")
                }
            }
            .onDisappear { model.clearMessages() }
        }
    }

    private var basicsSection: some View {
        HPServiceSection(title: app.text(.serviceSectionBasics), icon: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 13) {
                assignmentFields
                identificationFields
            }
        }
    }

    private var purchaseSection: some View {
        HPServiceSection(title: app.text(.serviceSectionProcurement), icon: "cart.fill") {
            purchaseFields
        }
    }

    private var warrantySection: some View {
        HPServiceSection(title: app.text(.serviceSectionWarranty), icon: "checkmark.shield.fill") {
            warrantyAndSupportFields
        }
    }

    private var supplierSection: some View {
        HPServiceSection(title: app.text(.serviceSectionProvider), icon: "storefront.fill") {
            supplierFields
        }
    }

    private var notesSection: some View {
        HPServiceSection(title: app.text(.serviceSectionNotes), icon: "note.text") {
            notesField
        }
    }

    private var assignmentFields: some View {
        VStack(alignment: .leading, spacing: 13) {
            if !model.units.isEmpty {
                HPServiceField(label: app.text(.propertyAssetUnit)) {
                    Picker(app.text(.propertyAssetUnit), selection: $draft.unitID) {
                        Text(CopyTable.text(.propertyHubPublicScope, language: app.language)).tag(String?.none)
                        ForEach(model.units) { unit in Text(unit.name).tag(Optional(unit.id)) }
                    }
                    .accessibilityIdentifier("asset.form.unit")
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .tint(Color.hpGreenDark)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 11)
                    .background(Color.hpPaper)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(Color.hpLine, lineWidth: 1)
                    }
                }
            }
            HPServiceField(label: app.text(.propertyAssetCategory)) {
                Picker(app.text(.propertyAssetCategory), selection: $draft.category) {
                    ForEach(AssetCategory.allCases) { category in
                        Text(PropertyV2Copy.category(category, app: app)).tag(category)
                    }
                }
                .accessibilityIdentifier("asset.form.category")
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(Color.hpGreenDark)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 11)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Color.hpLine, lineWidth: 1)
                }
            }
        }
    }

    private var identificationFields: some View {
        VStack(alignment: .leading, spacing: 13) {
            assetTextField(app.text(.propertyAssetBrand), text: $draft.brand, identifier: "asset.form.brand")
                .onChange(of: draft.brand) { _, v in if v.count > 120 { draft.brand = String(v.prefix(120)) } }
            assetTextField(app.text(.propertyAssetModel), text: $draft.model, identifier: "asset.form.model")
                .onChange(of: draft.model) { _, v in if v.count > 160 { draft.model = String(v.prefix(160)) } }
            assetTextField(app.text(.propertyAssetSerial), text: $draft.serialNumber, identifier: "asset.form.serial")
                .onChange(of: draft.serialNumber) { _, v in if v.count > 160 { draft.serialNumber = String(v.prefix(160)) } }
        }
    }

    private var purchaseFields: some View {
        VStack(alignment: .leading, spacing: 13) {
            PropertyV2Copy.dateField(app.text(.propertyAssetInstalled), text: $draft.installedOn, app: app, accessibilityIdentifier: "asset.form.installed")
            PropertyV2Copy.dateField(app.text(.propertyAssetPurchased), text: $draft.purchasedOn, app: app, accessibilityIdentifier: "asset.form.purchased")
            assetTextField(app.text(.propertyAssetPrice), text: $draft.purchasePrice, keyboard: .decimalPad, identifier: "asset.form.price")
            assetTextField(app.text(.propertyAssetCurrency), text: $draft.purchaseCurrency, keyboard: .asciiCapable, identifier: "asset.form.currency")
                .onChange(of: draft.purchaseCurrency) { _, v in draft.purchaseCurrency = String(v.prefix(3)).uppercased() }
        }
    }

    private var supplierFields: some View {
        VStack(alignment: .leading, spacing: 13) {
            assetTextField(app.text(.propertyAssetSupplier), text: $draft.supplierName, identifier: "asset.form.supplier")
            assetTextField(app.text(.propertyAssetSupplierPhone), text: $draft.supplierPhone, keyboard: .phonePad, identifier: "asset.form.supplier-phone")
            assetTextField(app.text(.propertyAssetSupplierWebsite), text: $draft.supplierWebsite, keyboard: .URL, identifier: "asset.form.supplier-website")
        }
    }

    private var warrantyAndSupportFields: some View {
        VStack(alignment: .leading, spacing: 13) {
            PropertyV2Copy.dateField(app.text(.propertyAssetWarrantyStart), text: $draft.warrantyStartsOn, app: app, accessibilityIdentifier: "asset.form.warranty-start")
            PropertyV2Copy.dateField(app.text(.propertyAssetWarrantyEnd), text: $draft.warrantyEndsOn, app: app, accessibilityIdentifier: "asset.form.warranty-end")
            assetTextField(app.text(.propertyAssetSupportPhone), text: $draft.supportPhone, keyboard: .phonePad, identifier: "asset.form.support-phone")
            assetTextField(app.text(.propertyAssetSupportWebsite), text: $draft.supportWebsite, keyboard: .URL, identifier: "asset.form.support-website")
        }
    }

    private var notesField: some View {
        HPServiceField(label: app.text(.propertyAssetNotes)) {
            TextField("", text: $draft.notes, axis: .vertical)
                .accessibilityIdentifier("asset.form.notes")
                .lineLimit(3...7)
                .padding(11)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Color.hpLine, lineWidth: 1)
                }
                .onChange(of: draft.notes) { _, v in if v.count > 8_000 { draft.notes = String(v.prefix(8_000)) } }
        }
    }

    private func assetTextField(_ title: String, text: Binding<String>, keyboard: UIKeyboardType = .default, identifier: String? = nil) -> some View {
        HPServiceField(label: title) {
            TextField("", text: text)
                .accessibilityIdentifier(identifier ?? "")
                .keyboardType(keyboard)
                .textInputAutocapitalization(keyboard == .emailAddress ? .never : .sentences)
                .autocorrectionDisabled(keyboard == .URL || keyboard == .emailAddress)
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Color.hpLine, lineWidth: 1)
                }
        }
    }

    @ViewBuilder
    private var validationMessages: some View {
        let message = didAttemptSave ? (draft.validationError ?? model.validationError).map {
            PropertyV2Copy.validation($0, app: app)
        } : nil
        if let message {
            Label(message, systemImage: "exclamationmark.circle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.hpRed)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("asset.form.validation")
        }
        if let error = model.error {
            Label(PropertyV2Copy.message(for: error, app: app), systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.hpRed)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("asset.form.error")
        }
    }

    private var saveButton: some View {
        Button(model.isSaving ? app.text(.commonSaving) : app.text(.commonSave)) {
            Task { await save() }
        }
        .buttonStyle(HPPrimaryButtonStyle())
        .disabled(model.isSaving || model.units.isEmpty)
        .opacity(model.isSaving || model.units.isEmpty ? 0.55 : 1)
        .accessibilityIdentifier("asset.form.save")
    }

    private func save() async {
        didAttemptSave = true
        let success: Bool
        if let asset { success = await model.update(asset, draft: draft) }
        else { success = await model.create(draft) }
        if success { dismiss() }
    }
}
