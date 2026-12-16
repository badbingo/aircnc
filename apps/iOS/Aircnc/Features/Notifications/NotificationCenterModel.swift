import Foundation
import Combine

enum NotificationListViewState: Equatable {
    case idle
    case loading
    case loaded
    case error
}

enum NotificationOpenFailure: Equatable {
    case noAccess
    case unavailable
}

@MainActor
final class NotificationCenterModel: ObservableObject {
    @Published private(set) var notifications: [AppNotification] = []
    @Published private(set) var unreadCount = 0
    @Published private(set) var listState: NotificationListViewState = .idle
    @Published private(set) var isLoadingMore = false
    @Published private(set) var hasMore = false
    @Published private(set) var isMarkingAllRead = false
    @Published private(set) var openingID: String?
    @Published private(set) var preferences: [NotificationPreference] = []
    @Published private(set) var isLoadingPreferences = false
    @Published private(set) var preferencesError = false
    @Published var openFailure: NotificationOpenFailure?

    let userID: String
    private let service: NotificationDataServicing
    private let tokenProvider: () async throws -> String
    private var generation = UUID()
    private var loadTask: Task<Void, Never>?
    private var countTask: Task<Void, Never>?
    private var moreTask: Task<Void, Never>?
    private var preferenceTasks: [String: Task<Void, Never>] = [:]
    private var isRefreshing = false

    init(
        userID: String,
        service: NotificationDataServicing,
        tokenProvider: @escaping () async throws -> String
    ) {
        self.userID = userID
        self.service = service
        self.tokenProvider = tokenProvider
    }

    var unreadBadge: String? {
        guard unreadCount > 0 else { return nil }
        return unreadCount > 99 ? "99+" : "\(unreadCount)"
    }

    func start() {
        if listState != .idle {
            countTask?.cancel()
            countTask = Task { [weak self] in await self?.refreshCount() }
            return
        }
        loadTask?.cancel()
        loadTask = Task { [weak self] in await self?.refresh() }
        countTask?.cancel()
        countTask = Task { [weak self] in await self?.refreshCount() }
    }

    func refresh() async {
        guard !isRefreshing else {
            await refreshCount()
            return
        }
        isRefreshing = true
        let current = generation
        if notifications.isEmpty { listState = .loading }
        defer {
            isRefreshing = false
            if generation == current, listState == .loading { listState = .loaded }
        }
        do {
            let token = try await tokenProvider()
            let rows = try await service.inbox(limit: 30, before: nil, beforeID: nil, accessToken: token)
            try Task.checkCancellation()
            guard generation == current else { return }
            notifications = Self.unique(rows)
            hasMore = rows.count == 30
            listState = .loaded
        } catch is CancellationError {
            guard generation == current else { return }
            if notifications.isEmpty { listState = .error }
        } catch {
            guard generation == current else { return }
            // Existing rows remain readable during a failed refresh.
            listState = notifications.isEmpty ? .error : .loaded
        }
        await refreshCount()
    }

    func refreshCount() async {
        let current = generation
        do {
            let token = try await tokenProvider()
            let count = try await service.unreadCount(accessToken: token)
            try Task.checkCancellation()
            guard generation == current else { return }
            unreadCount = count
        } catch is CancellationError {
            return
        } catch {
            guard generation == current else { return }
            // Keep the last valid count; never clear it on transient failure.
        }
    }

    func loadMore() async {
        guard hasMore, !isLoadingMore, !isRefreshing, let oldest = notifications.last else { return }
        let current = generation
        isLoadingMore = true
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.generation == current { self.isLoadingMore = false }
            }
            do {
                let token = try await self.tokenProvider()
                let rows = try await self.service.inbox(
                    limit: 30, before: oldest.createdAt, beforeID: oldest.id, accessToken: token
                )
                try Task.checkCancellation()
                guard self.generation == current else { return }
                let existing = Set(self.notifications.map(\.id))
                self.notifications.append(contentsOf: Self.unique(rows).filter { !existing.contains($0.id) })
                self.hasMore = rows.count == 30
            } catch {
                guard self.generation == current, !(error is CancellationError) else { return }
                // The load-more button remains available for an explicit retry.
            }
        }
        moreTask = task
        await task.value
    }

    func markAllRead() async {
        guard !isMarkingAllRead, unreadCount > 0 || notifications.contains(where: \.isUnread) else { return }
        let current = generation
        isMarkingAllRead = true
        defer { if generation == current { isMarkingAllRead = false } }
        let previous = notifications
        let previousCount = unreadCount
        let now = Date()
        notifications = notifications.map { row in
            guard row.readAt == nil else { return row }
            return Self.read(row, at: now)
        }
        unreadCount = 0
        do {
            let token = try await tokenProvider()
            try await service.markAllRead(accessToken: token)
            try Task.checkCancellation()
            guard generation == current else { return }
        } catch {
            guard generation == current, !(error is CancellationError) else { return }
            notifications = previous
            unreadCount = previousCount
        }
    }

    /// Returns the freshly authorized row. nil means RPC returned zero rows;
    /// callers must not navigate or use the row's tenancy/unit identifiers.
    func authorizeOpen(_ notification: AppNotification) async -> AppNotification? {
        guard openingID == nil else { return nil }
        let current = generation
        openingID = notification.id
        openFailure = nil
        defer { if generation == current { openingID = nil } }
        do {
            let token = try await tokenProvider()
            let opened = try await service.open(notificationID: notification.id, accessToken: token)
            try Task.checkCancellation()
            guard generation == current else { return nil }
            guard let opened else {
                openFailure = .noAccess
                return nil
            }
            return opened
        } catch is CancellationError {
            return nil
        } catch {
            guard generation == current else { return nil }
            if let notificationError = error as? NotificationServiceError,
               notificationError == .forbidden || notificationError == .notAccessible {
                openFailure = .noAccess
            } else {
                openFailure = .unavailable
            }
            return nil
        }
    }

    func markReadAfterResourceOpen(_ notification: AppNotification) async {
        let current = generation
        let wasUnread = notification.isUnread
        do {
            let token = try await tokenProvider()
            try await service.markRead(notificationID: notification.id, accessToken: token)
            guard generation == current else { return }
            markLocallyRead(id: notification.id, wasUnread: wasUnread)
        } catch {
            guard generation == current, !(error is CancellationError) else { return }
            // open_notification is idempotently read-marked server-side. Refresh
            // the badge instead of blocking the successfully opened resource.
            await refreshCount()
        }
    }

    func markLocallyRead(id: String, wasUnread: Bool) {
        guard let index = notifications.firstIndex(where: { $0.id == id }) else { return }
        let old = notifications[index]
        notifications[index] = Self.read(old, at: old.readAt ?? Date())
        if wasUnread || old.isUnread { unreadCount = max(0, unreadCount - 1) }
    }

    func loadPreferences() async {
        guard !isLoadingPreferences else { return }
        let current = generation
        isLoadingPreferences = true
        preferencesError = false
        defer { if generation == current { isLoadingPreferences = false } }
        do {
            let token = try await tokenProvider()
            let rows = try await service.preferences(accessToken: token)
            try Task.checkCancellation()
            guard generation == current else { return }
            preferences = Self.completePreferences(rows)
        } catch {
            guard generation == current, !(error is CancellationError) else { return }
            preferencesError = true
        }
    }

    func setPreference(category: NotificationCategory, channel: NotificationChannel, enabled: Bool) {
        let key = "\(category.rawValue).\(channel.rawValue)"
        guard let index = preferences.firstIndex(where: { $0.id == key }) else { return }
        let previous = preferences[index].enabled
        guard previous != enabled, preferenceTasks[key] == nil else { return }
        preferences[index].enabled = enabled
        preferencesError = false
        let current = generation
        preferenceTasks[key] = Task { [weak self] in
            guard let self else { return }
            defer { self.preferenceTasks[key] = nil }
            do {
                let token = try await self.tokenProvider()
                let saved = try await self.service.setPreference(
                    category: category, channel: channel, enabled: enabled, accessToken: token
                )
                try Task.checkCancellation()
                guard self.generation == current else { return }
                if let row = self.preferences.firstIndex(where: { $0.id == key }) {
                    self.preferences[row].enabled = saved.enabled
                }
            } catch {
                guard self.generation == current, !(error is CancellationError) else { return }
                if let row = self.preferences.firstIndex(where: { $0.id == key }) {
                    self.preferences[row].enabled = previous
                }
                self.preferencesError = true
            }
        }
    }

    /// Language changes do not localize raw keys into stored strings, but any
    /// in-flight response is still invalidated before the visible reload.
    func languageDidChange() {
        cancelWork()
        generation = UUID()
        notifications = []
        unreadCount = 0
        preferences = []
        listState = .idle
        hasMore = false
        openFailure = nil
        start()
    }

    func reset() {
        cancelWork()
        generation = UUID()
        notifications = []
        unreadCount = 0
        preferences = []
        listState = .idle
        isLoadingMore = false
        hasMore = false
        isMarkingAllRead = false
        openingID = nil
        preferencesError = false
        openFailure = nil
    }

    private func cancelWork() {
        loadTask?.cancel()
        countTask?.cancel()
        moreTask?.cancel()
        preferenceTasks.values.forEach { $0.cancel() }
        preferenceTasks.removeAll()
        loadTask = nil
        countTask = nil
        moreTask = nil
        isRefreshing = false
    }

    private static func unique(_ rows: [AppNotification]) -> [AppNotification] {
        var seen = Set<String>()
        return rows.filter { seen.insert($0.id).inserted }
    }

    private static func read(_ row: AppNotification, at date: Date) -> AppNotification {
        AppNotification(
            id: row.id, category: row.category, kind: row.kind, titleKey: row.titleKey,
            bodyKey: row.bodyKey, bodyParams: row.bodyParams, resourceType: row.resourceType,
            resourceID: row.resourceID, propertyID: row.propertyID,
            tenancyID: row.tenancyID, unitID: row.unitID,
            readAt: row.readAt ?? date, createdAt: row.createdAt, canOpen: row.canOpen
        )
    }

    private static func completePreferences(_ rows: [NotificationPreference]) -> [NotificationPreference] {
        NotificationCategory.allCases.flatMap { category in
            NotificationChannel.allCases.map { channel in
                if let existing = rows.first(where: { $0.category == category && $0.channel == channel }) {
                    return existing
                }
                return NotificationPreference(category: category, channel: channel, enabled: true)
            }
        }
    }
}
