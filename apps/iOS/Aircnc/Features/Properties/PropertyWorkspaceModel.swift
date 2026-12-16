import Foundation
import Combine

typealias PropertyRentalSetup = PropertyLayoutMode

@MainActor
final class PropertyWorkspaceModel: ObservableObject {
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published private(set) var isUploading = false
    @Published var error: PropertyWorkbenchError?
    @Published private(set) var notice: CopyKey?
    @Published private(set) var properties: [PropertyRecord] = []
    @Published private(set) var didLoadProperties = false
    @Published private(set) var units: [UnitRecord] = []
    @Published private(set) var didLoadUnits = false
    @Published private(set) var items: [ProfileItemRecord] = []
    @Published private(set) var attachments: [AttachmentRecord] = []
    @Published private(set) var audit: [AuditEventRecord] = []
    @Published private(set) var didLoadUnitContent = false
    @Published private(set) var unitContentError: PropertyWorkbenchError?
    @Published private(set) var selectedPropertyId: String
    @Published private(set) var selectedUnitId: String
    private var pendingExplicitInitialUnitId: String?
    /// Retained for existing UI compatibility; whole-home creation has no unit step.
    @Published private(set) var pendingWholeHomePropertyId: String?
    @Published private(set) var createdPropertyId: String?
    @Published private(set) var canManageTenantAccess: Bool
    @Published private(set) var preferredMembershipContextKey: MembershipContextKey?
    @Published private(set) var deletingScopeIDs: Set<String> = []
    @Published var deletionBlock: PropertyDeletionResult?
    @Published private(set) var didDeleteSelectedProperty = false

    private let service: PropertyDataServicing
    private let tokenProvider: () async throws -> String
    private let ownerId: String
    private var requestGeneration = UUID()
    private var pendingPropertyDraft: PropertyDraft?
    private var didCompleteCurrentPropertyCreation = false
    private var allowsPropertyLevelContent = false

    var selectedProperty: PropertyRecord? { properties.first { $0.id == selectedPropertyId } }
    var selectedUnit: UnitRecord? {
        guard let unit = units.first(where: { $0.id == selectedUnitId }),
              unit.propertyId == selectedPropertyId else { return nil }
        return unit
    }
    var selectedPropertyScope: PropertyScope? {
        guard let scope = PropertyScope(propertyID: selectedPropertyId, unitID: selectedUnitId) else { return nil }
        if let unitID = scope.unitID {
            guard let unit = selectedUnit, unit.id == unitID, unit.propertyId == scope.propertyID else { return nil }
        } else if !isWholeHomeLayout && !allowsPropertyLevelContent {
            return nil
        }
        return scope
    }
    var activeUnits: [UnitRecord] { units.filter { $0.propertyId == selectedPropertyId && !$0.isArchived } }
    var archivedUnits: [UnitRecord] { units.filter { $0.propertyId == selectedPropertyId && $0.isArchived } }
    var isWholeHomeLayout: Bool {
        selectedProperty?.isWholeHomeLayout(units: units) ?? false
    }
    var isPropertyLevelScope: Bool {
        selectedUnitId.isEmpty && (isWholeHomeLayout || allowsPropertyLevelContent)
    }
    var visibleItems: [ProfileItemRecord] { items.filter { !$0.isArchived } }
    var archivedItems: [ProfileItemRecord] { items.filter(\.isArchived) }

    init(service: PropertyDataServicing, tokenProvider: @escaping () async throws -> String, membership: Membership?, ownerId: String, initialPropertyID: String? = nil, initialUnitID: String? = nil, initialPropertyLevel: Bool = false) {
        self.service = service
        self.tokenProvider = tokenProvider
        self.ownerId = ownerId
        let requestedPropertyID = initialPropertyID?.nilIfEmpty
        let requestedUnitID = initialUnitID?.nilIfEmpty
        pendingExplicitInitialUnitId = requestedUnitID
        // A real nil-unit membership or explicit property-level route is valid
        // public scope. A plain multi-unit property card retains default-unit
        // behavior. Whole-home discards obsolete unit IDs after layout loads.
        allowsPropertyLevelContent = requestedUnitID == nil
            && (initialPropertyLevel || (membership?.unitId.nilIfEmpty == nil && membership != nil))
        selectedPropertyId = requestedPropertyID ?? membership?.propertyId ?? ""
        if requestedPropertyID != nil || requestedUnitID != nil {
            selectedUnitId = requestedUnitID ?? ""
        } else {
            selectedUnitId = membership?.unitId ?? ""
        }
        canManageTenantAccess = membership?.appRole == .landlord && membership?.status == "active"
    }

    /// Returns true only when the property list and selected property's units
    /// were both loaded by this current generation.
    @discardableResult
    func load() async -> Bool {
        requestGeneration = UUID()
        let generation = requestGeneration
        isLoading = true
        error = nil
        notice = nil
        didLoadProperties = false
        didLoadUnits = false
        invalidateUnitContent()
        defer { if generation == requestGeneration { isLoading = false } }
        do {
            let token = try await tokenProvider()
            let loadedProperties = try await service.loadProperties(ownerId: ownerId, accessToken: token)
            guard generation == requestGeneration else { return false }
            guard loadedProperties.allSatisfy({ $0.ownerId == ownerId }) else { throw PropertyWorkbenchError.scope }
            properties = loadedProperties
            didLoadProperties = true
            canManageTenantAccess = !loadedProperties.isEmpty
            if selectedPropertyId.isEmpty {
                selectedPropertyId = loadedProperties.first?.id ?? ""
            }
            let propertyId = selectedPropertyId
            if propertyId.isEmpty {
                units = []
                didLoadUnits = true
                didLoadUnitContent = true
                return generation == requestGeneration
            }
            guard let selectedProperty = loadedProperties.first(where: { $0.id == propertyId }) else {
                throw PropertyWorkbenchError.scope
            }
            didLoadUnits = false
            let loadedUnits: [UnitRecord]
            if selectedProperty.layoutMode == .wholeHome {
                // Explicit whole-home properties must not depend on or inherit Unit rows.
                loadedUnits = []
            } else {
                loadedUnits = try await service.loadUnits(propertyId: propertyId, accessToken: token)
            }
            guard generation == requestGeneration, selectedPropertyId == propertyId else { return false }
            guard loadedUnits.allSatisfy({ $0.propertyId == propertyId }) else { throw PropertyWorkbenchError.scope }
            units = loadedUnits
            didLoadUnits = true
            if selectedProperty.layoutMode == .wholeHome {
                // Older notifications/deep links may still carry the synthetic
                // default Unit ID. It is not a navigation target for a home.
                pendingExplicitInitialUnitId = nil
                selectedUnitId = ""
                allowsPropertyLevelContent = true
            } else {
                if let explicitInitialUnitId = pendingExplicitInitialUnitId {
                    guard loadedUnits.contains(where: { $0.id == explicitInitialUnitId && $0.propertyId == propertyId }) else {
                        throw PropertyWorkbenchError.scope
                    }
                    pendingExplicitInitialUnitId = nil
                    allowsPropertyLevelContent = false
                }
                if !selectedUnitId.isEmpty,
                   !loadedUnits.contains(where: { $0.id == selectedUnitId && $0.propertyId == propertyId }) {
                    allowsPropertyLevelContent = false
                }
                if selectedUnitId.isEmpty || !loadedUnits.contains(where: { $0.id == selectedUnitId && $0.propertyId == propertyId }) {
                    if allowsPropertyLevelContent {
                        selectedUnitId = ""
                    } else {
                        selectedUnitId = loadedUnits.first(where: { !$0.isArchived })?.id ?? loadedUnits.first?.id ?? ""
                        if !selectedUnitId.isEmpty { allowsPropertyLevelContent = false }
                    }
                }
            }
            if selectedUnitId.isEmpty && !isWholeHomeLayout && !allowsPropertyLevelContent {
                invalidateUnitContent()
                didLoadUnitContent = true
                return generation == requestGeneration
            }
            do {
                try await loadUnitContent(token: token, generation: generation)
            } catch is CancellationError {
                throw AircncError(.cancelled)
            } catch {
                guard generation == requestGeneration, selectedPropertyId == propertyId else { return false }
                // Content failures stay isolated in unitContentError so the
                // confirmed property/unit scope remains usable elsewhere.
            }
            return generation == requestGeneration && didLoadProperties && didLoadUnits
        } catch {
            guard generation == requestGeneration else { return false }
            let mapped = PropertyWorkbenchError(error)
            if mapped == .cancelled { return false }
            self.error = mapped
            didLoadUnits = false
            return didLoadProperties && didLoadUnits
        }
    }

    func selectUnit(_ unit: UnitRecord) async {
        guard unit.propertyId == selectedPropertyId, unit.id != selectedUnitId else { return }
        await switchContext(propertyId: selectedPropertyId, unitId: unit.id, allowsPropertyLevel: false)
    }

    func selectProperty(_ property: PropertyRecord) async {
        guard property.ownerId == ownerId, property.id != selectedPropertyId else { return }
        await switchContext(propertyId: property.id, unitId: "", allowsPropertyLevel: false)
    }

    /// Entry point for multi-unit public-area content; unit selection remains explicit.
    func selectPropertyLevel() async {
        guard let property = selectedProperty else { return }
        await switchContext(propertyId: property.id, unitId: "", allowsPropertyLevel: true)
    }

    private func switchContext(propertyId: String, unitId: String, allowsPropertyLevel: Bool = false) async {
        requestGeneration = UUID()
        pendingExplicitInitialUnitId = nil
        allowsPropertyLevelContent = allowsPropertyLevel
        selectedPropertyId = propertyId
        selectedUnitId = unitId
        units = []
        didLoadUnits = false
        invalidateUnitContent()
        preferredMembershipContextKey = nil
        await load()
    }

    func prepareForNewProperty() {
        guard pendingWholeHomePropertyId == nil else { return }
        didCompleteCurrentPropertyCreation = false
        pendingPropertyDraft = nil
    }

    func createProperty(
        draft: PropertyDraft,
        setup: PropertyRentalSetup = .multiUnit,
        wholeHomeUnitName: String? = nil
    ) async -> Bool {
        if didCompleteCurrentPropertyCreation { return true }
        if pendingWholeHomePropertyId == nil {
            guard runValidation(draft.validationError) else { return false }
        }
        if pendingPropertyDraft == nil { pendingPropertyDraft = draft }
        return await performSaving {
            self.requestGeneration = UUID()
            self.isLoading = false
            let token = try await self.tokenProvider()
            let created: PropertyRecord
            if let pendingId = self.pendingWholeHomePropertyId {
                guard let existing = self.properties.first(where: { $0.id == pendingId }) else {
                    throw PropertyWorkbenchError.scope
                }
                created = existing
                self.selectedPropertyId = created.id
            } else {
                var creationDraft = draft
                creationDraft.layoutMode = setup
                created = try await self.service.createProperty(creationDraft, accessToken: token)
                guard created.ownerId == self.ownerId else { throw PropertyWorkbenchError.scope }
                if !self.properties.contains(where: { $0.id == created.id }) {
                    self.properties.append(created)
                }
                self.pendingExplicitInitialUnitId = nil
                self.selectedPropertyId = created.id
                self.selectedUnitId = ""
                self.allowsPropertyLevelContent = setup == .wholeHome
                self.units = []
                self.didLoadUnits = setup == .wholeHome
                self.invalidateUnitContent()
                self.preferredMembershipContextKey = nil
            }

            if setup == .wholeHome {
                // A whole-home property has no Unit row, including no hidden default.
                self.pendingWholeHomePropertyId = nil
                self.units = []
                self.didLoadUnits = true
                self.selectedUnitId = ""
                self.createdPropertyId = created.id
                self.notice = .propertyWholeHomeReady
                self.canManageTenantAccess = true
                self.preferredMembershipContextKey = MembershipContextKey(
                    appRole: .landlord,
                    propertyId: created.id,
                    unitId: nil,
                    tenancyId: nil
                )
                await self.reloadContentAfterWrite()
            } else {
                self.units = []
                self.didLoadUnits = true
                self.selectedUnitId = ""
                self.didLoadUnitContent = true
                self.createdPropertyId = created.id
                self.notice = .propertySaved
            }
            self.didCompleteCurrentPropertyCreation = true
            self.notifyPortfolioChange()
            return true
        } ?? false
    }

    func createWholeHomeProperty(draft: PropertyDraft, wholeHomeUnitName: String) async -> Bool {
        // The name remains in the signature for existing callers; it is not a Unit.
        await createProperty(draft: draft, setup: .wholeHome)
    }

    func retryPendingWholeHome() async -> Bool {
        guard let draft = pendingPropertyDraft, pendingWholeHomePropertyId != nil else { return false }
        return await createProperty(draft: draft, setup: .wholeHome)
    }

    func updateProperty(draft: PropertyDraft, archived: Bool? = nil) async -> Bool {
        guard let property = selectedProperty, archived != nil || runValidation(draft.validationError) else { return false }
        if archived == nil, !draft.preservesUnsetLayoutMode,
           draft.layoutMode == .wholeHome, property.layoutMode != .wholeHome {
            let refreshed = await load()
            guard refreshed else { return false }
            guard activeUnits.count <= 1 else {
                error = .multipleUnitsPreventWholeHome
                return false
            }
        }
        return await performSaving {
            let token = try await self.tokenProvider()
            let updated = try await self.service.updateProperty(id: property.id, draft: draft, archived: archived, accessToken: token)
            self.replaceProperty(updated)
            if archived == nil, updated.layoutMode == .wholeHome {
                self.selectedUnitId = ""
                self.allowsPropertyLevelContent = true
                self.invalidateUnitContent()
                await self.reloadContentAfterWrite()
            } else if archived == nil, updated.layoutMode == .multiUnit, self.selectedUnitId.isEmpty {
                self.selectedUnitId = self.activeUnits.first(where: { !$0.isArchived })?.id ?? self.activeUnits.first?.id ?? ""
                self.allowsPropertyLevelContent = false
                self.invalidateUnitContent()
                if self.selectedUnitId.isEmpty {
                    self.didLoadUnitContent = true
                } else {
                    await self.reloadContentAfterWrite()
                }
            }
            self.notice = .propertySaved
            return true
        } ?? false
    }

    func createUnit(draft: UnitDraft) async -> UnitRecord? {
        guard let property = selectedProperty, !isWholeHomeLayout else {
            error = .scope
            return nil
        }
        guard runValidation(draft.validationError) else { return nil }
        return await performSaving {
            let token = try await self.tokenProvider()
            let created = try await self.service.createUnit(propertyId: property.id, draft: draft, accessToken: token)
            guard created.propertyId == property.id else { throw PropertyWorkbenchError.scope }
            self.units.append(created)
            self.didLoadUnits = true
            self.pendingExplicitInitialUnitId = nil
            self.selectedUnitId = created.id
            self.invalidateUnitContent()
            self.canManageTenantAccess = true
            self.preferredMembershipContextKey = MembershipContextKey(
                appRole: .landlord,
                propertyId: property.id,
                unitId: created.id,
                tenancyId: nil
            )
            self.notifyPortfolioChange()
            await self.reloadContentAfterWrite()
            self.notice = .propertySaved
            return created
        } ?? nil
    }

    func updateUnit(_ unit: UnitRecord, draft: UnitDraft, archived: Bool? = nil) async -> Bool {
        guard unit.propertyId == selectedPropertyId, runValidation(draft.validationError) else { return false }
        return await performSaving {
            let token = try await self.tokenProvider()
            let updated = try await self.service.updateUnit(
                id: unit.id, propertyId: unit.propertyId, draft: draft, archived: archived, accessToken: token
            )
            guard updated.propertyId == self.selectedPropertyId else { throw PropertyWorkbenchError.scope }
            self.replaceUnit(updated)
            if archived == true, updated.id == self.selectedUnitId {
                self.selectedUnitId = self.units.first(where: { !$0.isArchived })?.id ?? self.units.first?.id ?? ""
                self.invalidateUnitContent()
                if self.selectedUnitId.isEmpty {
                    self.didLoadUnitContent = true
                }
            }
            await self.reloadContentAfterWrite()
            self.notice = .propertySaved
            return true
        } ?? false
    }

    func isDeleting(_ id: String) -> Bool { deletingScopeIDs.contains(id) }

    @discardableResult
    func deleteProperty(_ property: PropertyRecord) async -> Bool {
        guard property.id == selectedPropertyId, !deletingScopeIDs.contains(property.id) else { return false }
        let deletionGeneration = requestGeneration
        deletingScopeIDs.insert(property.id)
        defer { deletingScopeIDs.remove(property.id) }
        error = nil
        deletionBlock = nil
        do {
            let token = try await tokenProvider()
            let result = try await service.deleteProperty(id: property.id, accessToken: token)
            guard result.deleted else {
                if requestGeneration == deletionGeneration, selectedPropertyId == property.id {
                    deletionBlock = result
                }
                return false
            }
            properties.removeAll { $0.id == property.id }
            notifyPortfolioChange()
            guard requestGeneration == deletionGeneration, selectedPropertyId == property.id else { return true }
            requestGeneration = UUID()
            units = []
            items = []
            attachments = []
            audit = []
            selectedPropertyId = ""
            selectedUnitId = ""
            didLoadUnits = true
            didLoadUnitContent = true
            preferredMembershipContextKey = nil
            didDeleteSelectedProperty = true
            return true
        } catch {
            if requestGeneration == deletionGeneration, selectedPropertyId == property.id {
                self.error = PropertyWorkbenchError(error)
            }
            return false
        }
    }

    @discardableResult
    func deleteUnit(_ unit: UnitRecord) async -> Bool {
        guard unit.propertyId == selectedPropertyId,
              units.contains(where: { $0.id == unit.id }),
              !deletingScopeIDs.contains(unit.id) else { return false }
        let deletionGeneration = requestGeneration
        deletingScopeIDs.insert(unit.id)
        defer { deletingScopeIDs.remove(unit.id) }
        error = nil
        deletionBlock = nil
        do {
            let token = try await tokenProvider()
            let result = try await service.deleteUnit(id: unit.id, propertyId: unit.propertyId, accessToken: token)
            guard result.deleted else {
                if requestGeneration == deletionGeneration, selectedPropertyId == unit.propertyId {
                    deletionBlock = result
                }
                return false
            }
            if selectedPropertyId == unit.propertyId { units.removeAll { $0.id == unit.id } }
            notifyPortfolioChange()
            guard selectedPropertyId == unit.propertyId, selectedUnitId == unit.id else { return true }
            requestGeneration = UUID()
            selectedUnitId = activeUnits.first(where: { $0.id != unit.id && !$0.isArchived })?.id ?? ""
            invalidateUnitContent()
            if selectedUnitId.isEmpty { didLoadUnitContent = true }
            if !selectedUnitId.isEmpty { await reloadContentAfterWrite() }
            return true
        } catch {
            if requestGeneration == deletionGeneration, selectedPropertyId == unit.propertyId {
                self.error = PropertyWorkbenchError(error)
            }
            return false
        }
    }

    func setUsageMode(_ unit: UnitRecord, mode: UnitUsageState) async -> Bool {
        let allowed: [UnitUsageState: String] = [
            .rented: "rented", .rentalReady: "rental_ready", .ownerOccupied: "owner_occupied",
            .unavailable: "unavailable", .unknown: "unknown"
        ]
        guard let usageMode = allowed[mode], unit.propertyId == selectedPropertyId else { return false }
        var draft = UnitDraft(record: unit)
        draft.setUsageMode(usageMode)
        return await updateUnit(unit, draft: draft)
    }

    func createItem(draft: ProfileItemDraft) async -> Bool {
        guard let scope = selectedPropertyScope, runValidation(draft.validationError) else { return false }
        return await performSaving {
            let token = try await self.tokenProvider()
            let created = try await self.service.createItem(propertyId: scope.propertyID, unitId: scope.unitID, draft: draft, accessToken: token)
            guard scope.matches(propertyID: created.propertyId, unitID: created.unitId) else {
                throw PropertyWorkbenchError.scope
            }
            self.items.append(created)
            self.items.sort { $0.sortOrder == $1.sortOrder ? ($0.createdAt ?? "") < ($1.createdAt ?? "") : $0.sortOrder < $1.sortOrder }
            await self.reloadContentAfterWrite()
            self.notice = .propertySaved
            return true
        } ?? false
    }

    func updateItem(_ item: ProfileItemRecord, draft: ProfileItemDraft, archived: Bool? = nil) async -> Bool {
        guard let scope = selectedPropertyScope,
              scope.matches(propertyID: item.propertyId, unitID: item.unitId),
              runValidation(draft.validationError) else { return false }
        return await performSaving {
            let token = try await self.tokenProvider()
            let updated = try await self.service.updateItem(item, draft: draft, archived: archived, accessToken: token)
            self.replaceItem(updated)
            await self.reloadContentAfterWrite()
            self.notice = .propertySaved
            return true
        } ?? false
    }

    @discardableResult
    func deleteItem(_ item: ProfileItemRecord) async -> Bool {
        guard let scope = selectedPropertyScope,
              scope.matches(propertyID: item.propertyId, unitID: item.unitId),
              items.contains(where: { $0.id == item.id }),
              !deletingScopeIDs.contains(item.id) else { return false }
        deletingScopeIDs.insert(item.id)
        defer { deletingScopeIDs.remove(item.id) }
        error = nil
        do {
            let token = try await tokenProvider()
            try await service.deleteItem(item, accessToken: token)
            items.removeAll { $0.id == item.id }
            attachments.removeAll { $0.profileItemId == item.id }
            await reloadContentAfterWrite()
            notice = .propertySaved
            return true
        } catch {
            self.error = PropertyWorkbenchError(error)
            return false
        }
    }

    @discardableResult
    func deleteAttachment(_ attachment: AttachmentRecord) async -> Bool {
        guard let scope = selectedPropertyScope,
              scope.matches(propertyID: attachment.propertyId, unitID: attachment.unitId),
              !deletingScopeIDs.contains(attachment.id) else { return false }
        deletingScopeIDs.insert(attachment.id)
        defer { deletingScopeIDs.remove(attachment.id) }
        error = nil
        do {
            let token = try await tokenProvider()
            try await service.deleteAttachment(attachment, accessToken: token)
            attachments.removeAll { $0.id == attachment.id }
            await reloadContentAfterWrite()
            notice = .propertySaved
            return true
        } catch {
            self.error = PropertyWorkbenchError(error)
            return false
        }
    }

    func addAttachment(to item: ProfileItemRecord, file: AttachmentFile) async -> Bool {
        guard let scope = selectedPropertyScope,
              scope.matches(propertyID: item.propertyId, unitID: item.unitId) else {
            error = .scope
            return false
        }
        if let invalid = AttachmentFile.validate(data: file.data, mimeType: file.mimeType) {
            error = .attachment(invalid)
            return false
        }
        guard !isUploading else { return false }
        isUploading = true
        error = nil
        defer { isUploading = false }
        do {
            let token = try await tokenProvider()
            let created = try await service.addAttachment(to: item, file: file, accessToken: token)
            attachments.insert(created, at: 0)
            await reloadContentAfterWrite()
            notice = .propertyAttachmentSaved
            return true
        } catch {
            self.error = PropertyWorkbenchError(error)
            return false
        }
    }

    func archiveAttachment(_ attachment: AttachmentRecord, archived: Bool) async {
        guard let scope = selectedPropertyScope,
              scope.matches(propertyID: attachment.propertyId, unitID: attachment.unitId) else { return }
        _ = await performSaving {
            let token = try await self.tokenProvider()
            let updated = try await self.service.updateAttachment(attachment, archived: archived, accessToken: token)
            if let index = self.attachments.firstIndex(where: { $0.id == updated.id }) {
                self.attachments[index] = updated
            }
            await self.reloadContentAfterWrite()
            self.notice = .propertySaved
            return true
        }
    }

    func signedURL(for attachment: AttachmentRecord) async throws -> URL {
        guard let scope = selectedPropertyScope,
              scope.matches(propertyID: attachment.propertyId, unitID: attachment.unitId) else {
            throw PropertyWorkbenchError.scope
        }
        let token = try await tokenProvider()
        return try await service.signedAttachmentURL(attachment, accessToken: token)
    }

    func clearNotice() { notice = nil }
    func clearError() { error = nil }

    private func loadUnitContent(token: String, generation: UUID) async throws {
        let propertyId = selectedPropertyId
        let unitId = selectedUnitId
        guard generation == requestGeneration,
              selectedPropertyId == propertyId,
              selectedUnitId == unitId,
              let scope = PropertyScope(propertyID: propertyId, unitID: unitId) else { return }
        didLoadUnitContent = false
        unitContentError = nil
        items = []
        attachments = []
        audit = []
        if scope.unitID == nil && !isWholeHomeLayout && !allowsPropertyLevelContent {
            didLoadUnitContent = true
            return
        }
        do {
            async let itemRows = service.loadItems(propertyId: scope.propertyID, unitId: scope.unitID, accessToken: token)
            async let attachmentRows = service.loadAttachments(propertyId: scope.propertyID, unitId: scope.unitID, accessToken: token)
            async let auditRows = service.loadAudit(propertyId: scope.propertyID, unitId: scope.unitID, accessToken: token)
            let (loadedItems, loadedAttachments, loadedAudit) = try await (itemRows, attachmentRows, auditRows)
            guard generation == requestGeneration,
                  selectedPropertyId == propertyId,
                  selectedUnitId == unitId else { return }
            guard loadedItems.allSatisfy({ scope.matches(propertyID: $0.propertyId, unitID: $0.unitId) }),
                  loadedAttachments.allSatisfy({ scope.matches(propertyID: $0.propertyId, unitID: $0.unitId) }) else {
                throw PropertyWorkbenchError.scope
            }
            items = loadedItems
            attachments = loadedAttachments
            audit = loadedAudit
            didLoadUnitContent = true
        } catch {
            if generation == requestGeneration,
               selectedPropertyId == propertyId,
               selectedUnitId == unitId {
                didLoadUnitContent = false
                let mapped = PropertyWorkbenchError(error)
                if mapped != .cancelled { unitContentError = mapped }
            }
            throw error
        }
    }

    private func reloadContentAfterWrite() async {
        let generation = requestGeneration
        let propertyId = selectedPropertyId
        let unitId = selectedUnitId
        guard generation == requestGeneration,
              selectedPropertyId == propertyId,
              selectedUnitId == unitId else { return }
        invalidateUnitContent()
        guard let scope = PropertyScope(propertyID: propertyId, unitID: unitId),
              scope.unitID != nil || isWholeHomeLayout || allowsPropertyLevelContent else {
            didLoadUnitContent = true
            return
        }
        do {
            let token = try await tokenProvider()
            try await loadUnitContent(token: token, generation: generation)
        } catch {
            if generation == requestGeneration,
               selectedPropertyId == propertyId,
               selectedUnitId == unitId {
                didLoadUnitContent = false
                unitContentError = PropertyWorkbenchError(error)
            }
        }
    }

    private func invalidateUnitContent() {
        items = []
        attachments = []
        audit = []
        didLoadUnitContent = false
        unitContentError = nil
    }

    private func notifyPortfolioChange() {
        NotificationCenter.default.post(
            name: .propertyPortfolioDidChange, object: nil,
            userInfo: ["propertyId": selectedPropertyId]
        )
    }

    private func performSaving<Result>(_ operation: () async throws -> Result) async -> Result? {
        guard !isSaving else { return nil }
        isSaving = true
        error = nil
        notice = nil
        defer { isSaving = false }
        do {
            return try await operation()
        } catch {
            self.error = PropertyWorkbenchError(error)
            // The property row may already exist even when automatic unit
            // creation failed. Let Home reveal it for retry/setup.
            if self.pendingWholeHomePropertyId != nil {
                self.notifyPortfolioChange()
            }
            return nil
        }
    }

    private func runValidation(_ validation: PropertyValidationError?) -> Bool {
        switch validation {
        case .none: return true
        case .name: error = .invalidName
        case .address: error = .invalidAddress
        case .bedrooms: error = .invalidBedrooms
        case .bathrooms: error = .invalidBathrooms
        case .squareFeet: error = .invalidSquareFeet
        }
        return false
    }

    private func runValidation(_ validation: UnitValidationError?) -> Bool {
        switch validation {
        case .none: return true
        case .name: error = .invalidName
        case .bedrooms: error = .invalidBedrooms
        case .bathrooms: error = .invalidBathrooms
        case .squareFeet: error = .invalidSquareFeet
        case .status: error = .invalid
        }
        return false
    }

    private func runValidation(_ validation: ProfileItemValidationError?) -> Bool {
        switch validation {
        case .none: return true
        case .title: error = .invalidItemTitle
        case .body: error = .invalidItemBody
        case .sortOrder: error = .invalidItemSortOrder
        }
        return false
    }

    private func replaceProperty(_ updated: PropertyRecord) {
        if let index = properties.firstIndex(where: { $0.id == updated.id }) { properties[index] = updated }
    }

    private func replaceUnit(_ updated: UnitRecord) {
        if let index = units.firstIndex(where: { $0.id == updated.id }) { units[index] = updated }
    }

    private func replaceItem(_ updated: ProfileItemRecord) {
        if let index = items.firstIndex(where: { $0.id == updated.id }) { items[index] = updated }
    }
}
