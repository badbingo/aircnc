import Foundation
import UIKit
import UserNotifications

/// Keeps APNs transport separate from notification content. The device token
/// is held only in memory, never logged, and push payload is not interpreted.
@MainActor
final class PushNotificationCoordinator {
    private let session: AppSessionModel
    private var deviceToken: Data?
    private var registeredUserID: String?
    private var isRequestingAuthorization = false

    var refreshInbox: (() async -> Void)?

    init(session: AppSessionModel) {
        self.session = session
    }

    func registerAfterLogin() async {
        guard session.userId != nil, !isRequestingAuthorization else { return }
        isRequestingAuthorization = true
        defer { isRequestingAuthorization = false }

        let center = UNUserNotificationCenter.current()
        let settings = await notificationSettings(center)
        let status = settings.authorizationStatus
        if status == .notDetermined {
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            guard granted else { return }
        } else if status == .denied {
            return
        }

        // Simulator, unsupported devices, and failed registration all degrade
        // to in-app notifications. The error callback deliberately has no log.
        UIApplication.shared.registerForRemoteNotifications()
        if deviceToken != nil { await registerCurrentDeviceIfNeeded(force: true) }
    }

    func didRegisterDeviceToken(_ token: Data) {
        deviceToken = token
        Task { await registerCurrentDeviceIfNeeded(force: true) }
    }

    func didFailToRegisterForRemoteNotifications() {
        // No token or remote-service error details are recorded.
    }

    func userDidChange() {
        registeredUserID = nil
    }

    func unregisterForSignOut() async {
        guard let token = deviceToken?.pushHexString,
              let userID = session.userId,
              let service = session.notificationsData else { return }
        registeredUserID = nil
        let currentGeneration = session.generationForPush
        await withTimeout(seconds: 3) {
            let accessToken = try await self.session.propertyAccessToken()
            guard self.session.userId == userID,
                  self.session.generationForPush == currentGeneration else { return }
            try await service.unregisterPushDevice(token: token, accessToken: accessToken)
        }
    }

    func refreshFromPush() async {
        await refreshInbox?()
    }

    private func registerCurrentDeviceIfNeeded(force: Bool) async {
        guard let token = deviceToken?.pushHexString,
              let userID = session.userId,
              let service = session.notificationsData else { return }
        if !force, registeredUserID == userID { return }
        do {
            let accessToken = try await session.propertyAccessToken()
            guard session.userId == userID else { return }
            try await service.registerPushDevice(
                token: token,
                bundleID: Bundle.main.bundleIdentifier,
                accessToken: accessToken
            )
            guard session.userId == userID else { return }
            registeredUserID = userID
        } catch {
            // Registration is best effort; login and inbox remain usable.
        }
    }

    private func notificationSettings(_ center: UNUserNotificationCenter) async -> UNNotificationSettings {
        await withCheckedContinuation { continuation in
            center.getNotificationSettings { settings in
                continuation.resume(returning: settings)
            }
        }
    }

    private func withTimeout(seconds: TimeInterval, operation: @escaping () async throws -> Void) async {
        let task = Task { try await operation() }
        let timeout = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            task.cancel()
        }
        _ = try? await task.value
        timeout.cancel()
    }
}

private extension Data {
    var pushHexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
