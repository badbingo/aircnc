import Foundation
import Combine

struct RentalCategoryGroup: Identifiable, Equatable {
    let category: ProfileCategory
    let items: [RentalItem]
    var id: String { category.rawValue }
}

@MainActor
final class MyRentalModel: ObservableObject {
    @Published private(set) var isLoading = false
    @Published private(set) var isSearching = false
    @Published private(set) var error: RentalServiceError?
    @Published private(set) var rental: RentalDetails?
    @Published private(set) var searchIds: Set<String>?
    @Published private(set) var appliedQuery = ""
    @Published var query = ""
    @Published private(set) var downloadingAttachmentId: String?
    @Published private(set) var downloadFailed = false
    @Published private(set) var photoDataByID: [String: Data] = [:]
    @Published private(set) var loadingPhotoIDs: Set<String> = []
    @Published private(set) var failedPhotoIDs: Set<String> = []

    let initialTenancyId: String?
    private let service: MyRentalDataServicing
    private let tokenProvider: () async throws -> String
    private var rentalGeneration = UUID()
    private var searchGeneration = UUID()
    private var photoGeneration = UUID()
    private var photoTasks: [String: Task<Void, Never>] = [:]
    private var temporaryFiles: [URL] = []
    private var lastTenancyID: String?

    init(
        tenancyId: String? = nil,
        service: MyRentalDataServicing,
        tokenProvider: @escaping () async throws -> String
    ) {
        self.initialTenancyId = tenancyId?.nilIfEmpty
        self.service = service
        self.tokenProvider = tokenProvider
    }

    deinit {
        for task in photoTasks.values { task.cancel() }
        for url in temporaryFiles {
            try? FileManager.default.removeItem(at: url)
        }
    }

    var safeItems: [RentalItem] { rental?.safeItems ?? [] }
    var photos: [RentalPhoto] { rental?.orderedPhotos ?? [] }

    var visibleItems: [RentalItem] {
        guard let searchIds else { return safeItems }
        return safeItems.filter { searchIds.contains($0.id) }
    }

    var groups: [RentalCategoryGroup] {
        var order: [ProfileCategory] = []
        var grouped: [ProfileCategory: [RentalItem]] = [:]
        for item in visibleItems {
            guard let category = item.safeCategory else { continue }
            if grouped[category] == nil { order.append(category) }
            grouped[category, default: []].append(item)
        }
        return order.map { RentalCategoryGroup(category: $0, items: grouped[$0] ?? []) }
    }

    var hasLoadedRental: Bool { rental != nil }
    var isEmptyGuide: Bool { rental != nil && safeItems.isEmpty }
    var showsNoSearchResults: Bool { rental != nil && searchIds != nil && visibleItems.isEmpty }
    var sharedCount: Int { safeItems.count }
    var activeTenancyId: String? { rental?.tenancy.id ?? initialTenancyId }

    /// home-photos stores property-level files under the property ID and
    /// unit-level files under the unit ID. Never synthesize a unit for nil.
    var photoScope: (propertyID: String, unitID: String?)? {
        guard let rental, let propertyID = rental.property.id.nilIfEmpty else { return nil }
        return (propertyID, rental.unit?.id.nilIfEmpty)
    }

    /// Initial load and explicit retry share the same non-destructive behavior.
    /// Existing content remains on screen if a refresh fails.
    func load() async {
        await synchronizeRental()
    }

    /// Called after appearance and when the app returns to active. It never
    /// clears typed but unsubmitted text, active results or the current query.
    func refreshPreservingSearch() async {
        await synchronizeRental()
    }

    private func synchronizeRental() async {
        let generation = UUID()
        rentalGeneration = generation
        let preservedQuery = appliedQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchGenerationAtStart = searchGeneration
        if rental == nil { isLoading = true }
        error = nil
        defer { if generation == rentalGeneration { isLoading = false } }

        do {
            let token = try await tokenProvider()
            let loaded = try await service.getMyRental(tenancyId: initialTenancyId, accessToken: token)
            guard generation == rentalGeneration else { return }
            if lastTenancyID != loaded.tenancy.id {
                resetPhotoCache()
                lastTenancyID = loaded.tenancy.id
            } else {
                let validIDs = Set(loaded.photos.map(\.id))
                photoDataByID = photoDataByID.filter { validIDs.contains($0.key) }
                failedPhotoIDs = failedPhotoIDs.filter { validIDs.contains($0) }
                for (id, task) in photoTasks where !validIDs.contains(id) {
                    task.cancel()
                    photoTasks.removeValue(forKey: id)
                    loadingPhotoIDs.remove(id)
                }
            }
            rental = loaded

            // Revalidate the submitted query against the new guide. If the
            // user started another search/refresh meanwhile, that newer path
            // owns the search results.
            if !preservedQuery.isEmpty,
               searchGeneration == searchGenerationAtStart,
               appliedQuery.trimmingCharacters(in: .whitespacesAndNewlines) == preservedQuery {
                await performSearch(query: preservedQuery, showsLoading: false)
            }
        } catch {
            guard generation == rentalGeneration else { return }
            // rental/searchIds/query intentionally remain untouched.
            self.error = RentalServiceError(error)
        }
    }

    func search() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clearSearch()
            return
        }
        guard (1...120).contains(trimmed.count), let tenancyId = activeTenancyId else {
            error = .invalidQuery
            return
        }
        await performSearch(query: trimmed, showsLoading: true)
    }

    private func performSearch(
        query trimmed: String,
        showsLoading: Bool
    ) async {
        guard let tenancyId = activeTenancyId else {
            error = .invalidQuery
            return
        }
        let generation = UUID()
        searchGeneration = generation
        if showsLoading { isSearching = true }
        error = nil
        defer {
            if generation == searchGeneration {
                isSearching = false
            }
        }

        do {
            let token = try await tokenProvider()
            let results = try await service.searchMyRentalItems(
                tenancyId: tenancyId,
                query: trimmed,
                accessToken: token
            )
            guard generation == searchGeneration else { return }
            searchIds = Set(results.map(\.id))
            appliedQuery = trimmed
        } catch {
            guard generation == searchGeneration else { return }
            // Keep previous results visible when revalidation fails.
            self.error = RentalServiceError(error)
        }
    }

    func clearSearch() {
        searchGeneration = UUID()
        isSearching = false
        query = ""
        appliedQuery = ""
        searchIds = nil
        error = nil
    }

    func download(_ attachment: RentalAttachment) async -> RentalDownload? {
        guard downloadingAttachmentId == nil else { return nil }
        guard safeItems.contains(where: { item in
            item.isSafeToDisplay && item.attachments.contains(where: { $0.id == attachment.id })
        }) else {
            downloadFailed = true
            return nil
        }
        downloadingAttachmentId = attachment.id
        downloadFailed = false
        error = nil
        defer { downloadingAttachmentId = nil }
        do {
            let token = try await tokenProvider()
            let download = try await service.downloadRentalAttachment(attachmentId: attachment.id, accessToken: token)
            temporaryFiles.append(download.url)
            return download
        } catch {
            downloadFailed = true
            return nil
        }
    }

    func cleanupTemporaryFile(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        temporaryFiles.removeAll { $0 == url }
    }

    func loadPhotoIfNeeded(_ photo: RentalPhoto) async {
        guard photoDataByID[photo.id] == nil, !loadingPhotoIDs.contains(photo.id),
              let tenancyID = activeTenancyId,
              let scope = photoScope else { return }
        loadingPhotoIDs.insert(photo.id)
        defer { loadingPhotoIDs.remove(photo.id) }
        do {
            let token = try await tokenProvider()
            let data = try await service.downloadRentalPhoto(
                photo: photo, propertyID: scope.propertyID, unitID: scope.unitID, accessToken: token
            )
            guard activeTenancyId == tenancyID, photoScope?.propertyID == scope.propertyID,
                  photoScope?.unitID == scope.unitID else { return }
            photoDataByID[photo.id] = data
            failedPhotoIDs.remove(photo.id)
        } catch {
            guard activeTenancyId == tenancyID else { return }
            failedPhotoIDs.insert(photo.id)
        }
    }

    func photoData(for photo: RentalPhoto) -> Data? {
        guard let scope = photoScope,
              UnitPhotoPath.isValid(photo.storagePath, propertyID: scope.propertyID, unitID: scope.unitID) else { return nil }
        return photoDataByID[photo.id]
    }

    func cancelPhotoLoadingAndCleanup() {
        photoGeneration = UUID()
        for task in photoTasks.values { task.cancel() }
        photoTasks.removeAll()
        loadingPhotoIDs.removeAll()
        for url in temporaryFiles {
            try? FileManager.default.removeItem(at: url)
        }
        temporaryFiles.removeAll()
    }

    func retryPhoto(_ photo: RentalPhoto) {
        failedPhotoIDs.remove(photo.id)
        Task { await loadPhotoIfNeeded(photo) }
    }

    private func resetPhotoCache() {
        photoGeneration = UUID()
        for task in photoTasks.values { task.cancel() }
        photoTasks.removeAll()
        photoDataByID.removeAll()
        loadingPhotoIDs.removeAll()
        failedPhotoIDs.removeAll()
    }

    func clearDownloadError() { downloadFailed = false }
}
