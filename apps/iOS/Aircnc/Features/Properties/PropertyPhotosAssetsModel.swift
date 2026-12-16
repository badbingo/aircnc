import Foundation
import Combine

@MainActor
final class UnitPhotosModel: ObservableObject {
    @Published private(set) var photos: [UnitPhotoRecord] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isUploading = false
    @Published private(set) var uploadProgress = 0
    @Published private(set) var uploadTotal = 0
    @Published private(set) var pendingFailures: [PendingPhotoUpload] = []
    @Published private(set) var error: PropertyWorkbenchError?
    @Published var validationError: UnitPhotoValidationError?
    @Published private(set) var noticeSaved = false

    let propertyID: String
    let unitID: String?
    private let unitPropertyID: String?
    private let service: PropertyV2DataServicing
    private let tokenProvider: () async throws -> String
    private var generation = UUID()
    @Published private(set) var isMutating = false

    init(propertyID: String, unitID: String?, unitPropertyID: String?, service: PropertyV2DataServicing, tokenProvider: @escaping () async throws -> String) {
        self.propertyID = propertyID
        self.unitID = unitID?.nilIfEmpty
        self.unitPropertyID = unitPropertyID
        self.service = service
        self.tokenProvider = tokenProvider
    }

    private var hasValidScope: Bool {
        guard !propertyID.isEmpty else { return false }
        if let unitID { return !unitID.isEmpty && propertyID == unitPropertyID }
        return unitPropertyID == nil
    }

    private func isInScope(_ photo: UnitPhotoRecord) -> Bool {
        hasValidScope && photo.propertyId == propertyID && photo.unitId?.nilIfEmpty == unitID
    }

    private func rejectScope() {
        error = .scope
        validationError = .scope
        photos = []
    }

    var activePhotos: [UnitPhotoRecord] { photos.filter { !$0.isArchived } }
    var archivedPhotos: [UnitPhotoRecord] { photos.filter(\.isArchived) }
    var coverPhoto: UnitPhotoRecord? { UnitPhotoCover.selection(from: photos) }

    func load() async {
        let current = generation
        guard hasValidScope else {
            rejectScope()
            isLoading = false
            return
        }
        isLoading = true
        error = nil
        defer { if current == generation { isLoading = false } }
        do {
            let token = try await tokenProvider()
            let rows = try await service.loadPhotos(propertyID: propertyID, unitID: unitID, accessToken: token)
            guard current == generation else { return }
            guard rows.allSatisfy({ isInScope($0) }) else {
                rejectScope()
                return
            }
            photos = rows.sorted(by: Self.sort)
        } catch {
            guard current == generation else { return }
            self.error = PropertyWorkbenchError(error)
        }
    }

    /// Each photo gets its own UUID before upload. Storage and metadata use the
    /// same ID; no row is inserted until the private object upload succeeds.
    func uploadPickedData(_ datasets: [Data]) async {
        guard hasValidScope else { rejectScope(); return }
        guard !isUploading, !datasets.isEmpty else { return }
        isUploading = true
        error = nil
        validationError = nil
        uploadTotal = datasets.count
        uploadProgress = 0
        defer {
            isUploading = false
            uploadProgress = 0
            uploadTotal = 0
        }
        for data in datasets {
            switch UnitPhotoPayload.preparePickedData(data) {
            case let .success(payload):
                let pending = PendingPhotoUpload(
                    id: UUID().uuidString.lowercased(), propertyID: propertyID, unitID: unitID,
                    data: payload.data, format: payload.format, width: payload.width, height: payload.height
                )
                await upload(pending)
            case let .failure(reason):
                validationError = reason
            }
            uploadProgress += 1
        }
        await reloadAfterMutation()
    }

    func retry(_ pending: PendingPhotoUpload) async {
        guard hasValidScope, !isUploading, pending.unitID == unitID, pending.propertyID == propertyID else { return }
        isUploading = true
        error = nil
        defer { isUploading = false }
        var candidate = pending
        candidate.attempt += 1
        await upload(candidate)
        await reloadAfterMutation()
    }

    private func upload(_ pending: PendingPhotoUpload) async {
        guard let path = pending.storagePath else {
            validationError = .scope
            return
        }
        do {
            let token = try await tokenProvider()
            try await service.uploadPhotoObject(
                propertyID: propertyID, unitID: unitID, photoID: pending.id, data: pending.data,
                format: pending.format, retry: pending.attempt > 0, accessToken: token
            )
            let nextOrder = (activePhotos.map(\.sortOrder).max() ?? -1) + 1
            let registration = UnitPhotoRecord(
                id: pending.id, propertyId: propertyID, unitId: unitID, storagePath: path,
                caption: "", sortOrder: min(nextOrder, 9_999), isCover: activePhotos.isEmpty,
                sharedWithTenants: false, width: pending.width, height: pending.height,
                sizeBytes: pending.data.count, archivedAt: nil, createdAt: nil, updatedAt: nil
            )
            do {
                let created = try await service.registerPhoto(registration, accessToken: token)
                upsert(created)
                notifyPhotosDidChange()
                pendingFailures.removeAll { $0.id == pending.id }
                noticeSaved = true
            } catch {
                // The object remains private and unlisted. Remove a failed
                // registration object best-effort; retry uses idempotent PUT.
                try? await service.deletePhotoObject(
                    propertyID: propertyID, unitID: unitID, photoID: pending.id,
                    format: pending.format, accessToken: token
                )
                markFailure(pending, error: error)
            }
        } catch {
            markFailure(pending, error: error)
        }
    }

    private func markFailure(_ pending: PendingPhotoUpload, error: Error) {
        self.error = PropertyWorkbenchError(error)
        if let index = pendingFailures.firstIndex(where: { $0.id == pending.id }) {
            pendingFailures[index].attempt += 1
        } else {
            var candidate = pending
            candidate.attempt += 1
            pendingFailures.append(candidate)
        }
    }

    func update(_ photo: UnitPhotoRecord, draft: UnitPhotoEditDraft) async -> Bool {
        guard isInScope(photo) else {
            validationError = .scope
            return false
        }
        if let invalid = draft.validationError {
            validationError = invalid
            return false
        }
        guard beginMutation() else { return false }
        defer { endMutation() }
        do {
            let token = try await tokenProvider()
            let updated = try await service.updatePhoto(
                photo, caption: draft.caption.trimmed, sortOrder: draft.sortOrder,
                sharedWithTenants: draft.sharedWithTenants, isCover: nil, archived: nil,
                accessToken: token
            )
            upsert(updated)
            notifyPhotosDidChange()
            noticeSaved = true
            return true
        } catch {
            self.error = PropertyWorkbenchError(error)
            return false
        }
    }

    func setSharing(_ photo: UnitPhotoRecord, shared: Bool) async {
        guard isInScope(photo) else { rejectScope(); return }
        guard beginMutation() else { return }
        defer { endMutation() }
        do {
            let token = try await tokenProvider()
            let updated = try await service.updatePhoto(
                photo, caption: photo.caption, sortOrder: photo.sortOrder,
                sharedWithTenants: shared, isCover: nil, archived: nil, accessToken: token
            )
            upsert(updated)
        } catch { self.error = PropertyWorkbenchError(error) }
    }

    func setCover(_ photo: UnitPhotoRecord) async {
        guard isInScope(photo) else { rejectScope(); return }
        guard !photo.isArchived, !photo.isCover, beginMutation() else { return }
        defer { endMutation() }
        let oldCovers = activePhotos.filter(\.isCover)
        do {
            let token = try await tokenProvider()
            // No transactional cover RPC exists in the current migration. Clear
            // the old unique cover first, then set the new one. On failure,
            // reload server truth and best-effort restore the old cover.
            for old in oldCovers {
                let cleared = try await service.updatePhoto(
                    old, caption: old.caption, sortOrder: old.sortOrder,
                    sharedWithTenants: nil, isCover: false, archived: nil, accessToken: token
                )
                upsert(cleared)
            }
            let updated = try await service.updatePhoto(
                photo, caption: photo.caption, sortOrder: photo.sortOrder,
                sharedWithTenants: nil, isCover: true, archived: nil, accessToken: token
            )
            upsert(updated)
            notifyPhotosDidChange()
            noticeSaved = true
        } catch {
            self.error = PropertyWorkbenchError(error)
            if let token = try? await tokenProvider() {
                for old in oldCovers {
                    _ = try? await service.updatePhoto(
                        old, caption: old.caption, sortOrder: old.sortOrder,
                        sharedWithTenants: nil, isCover: true, archived: nil, accessToken: token
                    )
                }
            }
            await reloadAfterMutation()
        }
    }

    func archive(_ photo: UnitPhotoRecord, archived: Bool) async {
        guard isInScope(photo) else { rejectScope(); return }
        guard beginMutation() else { return }
        defer { endMutation() }
        do {
            let token = try await tokenProvider()
            let updated = try await service.updatePhoto(
                photo, caption: photo.caption, sortOrder: photo.sortOrder,
                sharedWithTenants: nil, isCover: archived && photo.isCover ? false : nil,
                archived: archived, accessToken: token
            )
            upsert(updated)
            notifyPhotosDidChange()
            noticeSaved = true
        } catch { self.error = PropertyWorkbenchError(error) }
    }

    func delete(_ photo: UnitPhotoRecord) async -> Bool {
        guard isInScope(photo) else {
            rejectScope()
            return false
        }
        guard beginMutation() else { return false }
        defer { endMutation() }
        do {
            let token = try await tokenProvider()
            try await service.deletePhoto(photo, propertyID: propertyID, unitID: unitID, accessToken: token)
            photos.removeAll { $0.id == photo.id }
            // The row is already gone. Best-effort private object cleanup must
            // not turn a successful deletion into a visible failure.
            if let format = UnitPhotoFormat(pathExtension: URL(fileURLWithPath: photo.storagePath).pathExtension) {
                _ = try? await service.deletePhotoObject(
                    propertyID: propertyID, unitID: photo.unitId, photoID: photo.id,
                    format: format, accessToken: token
                )
            }
            notifyPhotosDidChange()
            await reloadAfterMutation()
            noticeSaved = true
            return true
        } catch {
            self.error = PropertyWorkbenchError(error)
            return false
        }
    }

    func imageData(for photo: UnitPhotoRecord) async throws -> Data {
        guard isInScope(photo),
              UnitPhotoPath.isValid(photo.storagePath, propertyID: propertyID, unitID: unitID) else {
            throw PropertyWorkbenchError.scope
        }
        let token = try await tokenProvider()
        return try await service.downloadPhotoData(
            bucket: "home-photos", storagePath: photo.storagePath, unitID: unitID, accessToken: token
        )
    }

    func clearMessages() {
        error = nil
        validationError = nil
        noticeSaved = false
    }

    private func notifyPhotosDidChange() {
        NotificationCenter.default.post(
            name: .propertyPhotosDidChange, object: nil,
            userInfo: ["propertyId": propertyID, "unitId": unitID]
        )
    }

    private func beginMutation() -> Bool {
        guard !isMutating, !isUploading else { return false }
        isMutating = true
        error = nil
        validationError = nil
        noticeSaved = false
        return true
    }

    private func endMutation() { isMutating = false }

    private func reloadAfterMutation() async {
        let token = try? await tokenProvider()
        guard let token else { return }
        if let rows = try? await service.loadPhotos(propertyID: propertyID, unitID: unitID, accessToken: token) {
            photos = rows.sorted(by: Self.sort)
        }
    }

    private func upsert(_ photo: UnitPhotoRecord) {
        guard let index = photos.firstIndex(where: { $0.id == photo.id }) else {
            photos.append(photo)
            photos.sort(by: Self.sort)
            return
        }
        photos[index] = photo
        photos.sort(by: Self.sort)
    }

    private static func sort(_ lhs: UnitPhotoRecord, _ rhs: UnitPhotoRecord) -> Bool {
        if lhs.isArchived != rhs.isArchived { return !lhs.isArchived }
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return (lhs.createdAt ?? "") < (rhs.createdAt ?? "")
    }
}

@MainActor
final class PrivateDetailsModel: ObservableObject {
    @Published private(set) var record: PropertyPrivateDetailsRecord?
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published private(set) var error: PropertyWorkbenchError?
    @Published private(set) var didSave = false

    let propertyID: String
    private let service: PropertyV2DataServicing
    private let tokenProvider: () async throws -> String

    init(propertyID: String, service: PropertyV2DataServicing, tokenProvider: @escaping () async throws -> String) {
        self.propertyID = propertyID
        self.service = service
        self.tokenProvider = tokenProvider
    }

    func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let token = try await tokenProvider()
            record = try await service.loadPrivateDetails(propertyID: propertyID, accessToken: token)
        } catch { self.error = PropertyWorkbenchError(error) }
    }

    func save(_ draft: PrivatePropertyDraft) async -> Bool {
        if let invalid = draft.validationError {
            error = .invalidPrivateDetails(invalid)
            return false
        }
        isSaving = true
        error = nil
        didSave = false
        defer { isSaving = false }
        do {
            let token = try await tokenProvider()
            record = try await service.savePrivateDetails(draft, propertyID: propertyID, accessToken: token)
            didSave = true
            return true
        } catch {
            self.error = PropertyWorkbenchError(error)
            return false
        }
    }

    func clearSaveNotice() { didSave = false }
}

@MainActor
final class PropertyAssetsModel: ObservableObject {
    enum ScopeFilter: Equatable {
        case publicArea
        case unit(String)
        case all
    }

    @Published private(set) var assets: [PropertyAssetRecord] = []
    @Published private(set) var hasLoadedOnce = false
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published private(set) var error: PropertyWorkbenchError?
    @Published private(set) var validationError: AssetValidationError?
    @Published var query = ""
    @Published var categoryFilter: AssetCategory?
    @Published var scopeFilter: ScopeFilter
    @Published var showsArchived = false

    let propertyID: String
    let units: [UnitRecord]
    private let service: PropertyV2DataServicing
    private let tokenProvider: () async throws -> String

    init(propertyID: String, units: [UnitRecord], initialUnitID: String? = nil, initialScope: PropertyContentScope? = nil, service: PropertyV2DataServicing, tokenProvider: @escaping () async throws -> String) {
        self.propertyID = propertyID
        let scopedUnits = units.filter { $0.propertyId == propertyID }
        self.units = scopedUnits
        if let initialScope {
            switch initialScope {
            case .propertyPublic: scopeFilter = .publicArea
            case let .unit(unitID) where scopedUnits.contains(where: { $0.id == unitID }):
                scopeFilter = .unit(unitID)
            case .unit: scopeFilter = .publicArea
            case .propertyAll: scopeFilter = .all
            }
        } else if let initialUnitID, scopedUnits.contains(where: { $0.id == initialUnitID }) {
            scopeFilter = .unit(initialUnitID)
        } else {
            scopeFilter = .publicArea
        }
        self.service = service
        self.tokenProvider = tokenProvider
    }

    var activeUnits: [UnitRecord] { units.filter { !$0.isArchived } }

    var contentScope: PropertyContentScope {
        switch scopeFilter {
        case .publicArea: .propertyPublic
        case let .unit(unitID): .unit(unitID)
        case .all: .propertyAll
        }
    }

    /// New records default to the active concrete scope. In the explicit
    /// all-property overview they default to public, never to a fake unit.
    var newAssetUnitID: String? {
        if case let .unit(unitID) = scopeFilter { return unitID }
        return nil
    }

    var scopedAssets: [PropertyAssetRecord] {
        assets.filter(matchesScope)
    }

    func matchesScope(_ asset: PropertyAssetRecord) -> Bool {
        guard asset.propertyId == propertyID else { return false }
        switch scopeFilter {
        case .publicArea:
            return asset.unitId == nil
        case let .unit(unitID):
            return asset.unitId == unitID
        case .all:
            return asset.unitId == nil || units.contains(where: { $0.id == asset.unitId })
        }
    }

    var filteredAssets: [PropertyAssetRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return assets.filter { asset in
            if !showsArchived && asset.isArchived { return false }
            if !matchesScope(asset) { return false }
            if let categoryFilter, asset.categoryValue != categoryFilter { return false }
            if !trimmed.isEmpty {
                let haystack = [asset.brand, asset.model, asset.serialNumber, asset.supplierName, asset.notes]
                    .joined(separator: " ").lowercased()
                if !haystack.contains(trimmed) { return false }
            }
            return true
        }.sorted { lhs, rhs in
            if lhs.isArchived != rhs.isArchived { return !lhs.isArchived }
            if lhs.unitId != rhs.unitId {
                return (lhs.unitId ?? "") < (rhs.unitId ?? "")
            }
            if lhs.category != rhs.category { return lhs.category < rhs.category }
            return lhs.createdAt ?? "" > rhs.createdAt ?? ""
        }
    }

    func unitName(for asset: PropertyAssetRecord) -> String {
        if let unitID = asset.unitId {
            return units.first(where: { $0.id == unitID })?.name ?? unitID
        }
        return ""
    }

    func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let token = try await tokenProvider()
            let rows = try await service.loadAssets(propertyID: propertyID, scope: .propertyAll, accessToken: token)
            guard rows.allSatisfy({ row in
                row.propertyId == propertyID
                    && (row.unitId == nil || units.contains(where: { $0.id == row.unitId }))
            }) else {
                throw PropertyWorkbenchError.scope
            }
            assets = rows
            hasLoadedOnce = true
        } catch { self.error = PropertyWorkbenchError(error) }
    }

    func create(_ draft: AssetDraft) async -> Bool {
        guard validateScope(draft) else { return false }
        return await save(draft) { token in
            try await service.createAsset(propertyID: propertyID, draft: draft, accessToken: token)
        }
    }

    func update(_ asset: PropertyAssetRecord, draft: AssetDraft, archived: Bool? = nil) async -> Bool {
        guard asset.propertyId == propertyID,
              asset.unitId == nil || units.contains(where: { $0.id == asset.unitId }),
              validateScope(draft) else { return false }
        return await save(draft) { token in
            try await service.updateAsset(asset, draft: draft, archived: archived, accessToken: token)
        }
    }

    @discardableResult
    func delete(_ asset: PropertyAssetRecord) async -> Bool {
        guard !isSaving,
              asset.propertyId == propertyID,
              asset.unitId == nil || units.contains(where: { $0.id == asset.unitId }) else { return false }
        isSaving = true
        error = nil
        validationError = nil
        defer { isSaving = false }
        do {
            let token = try await tokenProvider()
            try await service.deleteAsset(asset, accessToken: token)
            assets.removeAll { $0.id == asset.id }
            NotificationCenter.default.post(name: .propertyServiceDataDidChange, object: nil)
            return true
        } catch {
            self.error = PropertyWorkbenchError(error)
            return false
        }
    }

    private func validateScope(_ draft: AssetDraft) -> Bool {
        guard draft.validationError == nil else {
            validationError = draft.validationError
            return false
        }
        if let unitID = draft.unitID,
           !units.contains(where: { $0.id == unitID }) {
            validationError = .scope
            return false
        }
        return true
    }

    private func save(_ draft: AssetDraft, operation: (String) async throws -> PropertyAssetRecord) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        error = nil
        validationError = nil
        defer { isSaving = false }
        do {
            let token = try await tokenProvider()
            let updated = try await operation(token)
            if let index = assets.firstIndex(where: { $0.id == updated.id }) { assets[index] = updated }
            else { assets.append(updated) }
            NotificationCenter.default.post(name: .propertyServiceDataDidChange, object: nil)
            return true
        } catch {
            self.error = PropertyWorkbenchError(error)
            return false
        }
    }

    func clearMessages() { error = nil; validationError = nil }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
