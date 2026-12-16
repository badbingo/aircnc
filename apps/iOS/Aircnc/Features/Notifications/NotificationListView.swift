import SwiftUI

struct NotificationListView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: NotificationCenterModel

    @State private var showPreferences = false
    @State private var route: NotificationResourceRoute?
    @State private var maintenanceMessageRoute: NotificationMaintenanceMessage?
    @State private var isOpeningResource = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if model.listState == .loading && model.notifications.isEmpty {
                        ProgressView(app.text(.commonLoading))
                            .frame(maxWidth: .infinity, minHeight: 160)
                    } else if model.listState == .error && model.notifications.isEmpty {
                        errorState
                    } else if model.notifications.isEmpty && model.listState == .loaded {
                        emptyState
                    } else {
                        notificationRows
                    }

                    if model.hasMore {
                        Button {
                            Task { await model.loadMore() }
                        } label: {
                            HStack(spacing: 8) {
                                if model.isLoadingMore { ProgressView() }
                                Text(app.text(.notificationInboxLoadMore))
                            }
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .disabled(model.isLoadingMore)
                        .accessibilityIdentifier("notifications.load-more")
                    }
                }
                .padding(18)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .background(Color.hpCanvas)
            .navigationTitle(app.text(.notificationInboxTitle))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(app.text(.commonDone)) { dismiss() }
                        .accessibilityIdentifier("notifications.done")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if model.unreadCount > 0 {
                        Button {
                            Task { await model.markAllRead() }
                        } label: {
                            if model.isMarkingAllRead {
                                ProgressView()
                            } else {
                                Image(systemName: "checkmark.circle")
                            }
                        }
                        .accessibilityLabel(Text(app.text(.notificationInboxMarkAllRead)))
                        .accessibilityIdentifier("notifications.mark-all-read")
                        .disabled(model.isMarkingAllRead)
                    }
                    Button {
                        showPreferences = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel(Text(app.text(.notificationPreferencesTitle)))
                    .accessibilityIdentifier("notifications.preferences")
                }
            }
            .refreshable { await model.refresh() }
            .task { model.start() }
            .alert(item: $model.openFailure) { failure in
                Alert(
                    title: Text(app.text(failure == .noAccess
                        ? .notificationInboxNoAccess
                        : .notificationInboxOpenError)),
                    dismissButton: .default(Text(app.text(.commonDone)))
                )
            }
            .sheet(isPresented: $showPreferences) {
                NotificationPreferencesView(model: model)
                    .environmentObject(app)
            }
            .sheet(item: $route) { destination in
                resourceView(destination)
                    .environmentObject(app)
            }
        }
        .accessibilityIdentifier("notifications.list")
    }

    private var notificationRows: some View {
        ForEach(model.notifications) { notification in
            Button {
                Task { await open(notification) }
            } label: {
                NotificationRow(notification: notification, isOpening: model.openingID == notification.id)
            }
            .buttonStyle(.plain)
            .disabled(model.openingID != nil || isOpeningResource)
            .accessibilityIdentifier("notification.row.\(notification.id)")
        }
    }

    private var emptyState: some View {
        HPStatePanel(
            title: app.text(.notificationInboxEmpty),
            message: app.text(.notificationInboxEmptyDetail),
            icon: "bell.slash.fill",
            tone: .neutral
        )
        .accessibilityIdentifier("notifications.empty")
        .padding(.top, 28)
    }

    private var errorState: some View {
        VStack(spacing: 14) {
            HPStatePanel(
                title: app.text(.notificationInboxLoadError),
                message: "",
                icon: "exclamationmark.triangle.fill",
                tone: .danger
            )
            Button(app.text(.notificationInboxRetry)) {
                Task { await model.refresh() }
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .accessibilityIdentifier("notifications.retry")
        }
        .padding(.top, 28)
    }

    private func open(_ notification: AppNotification) async {
        guard let opened = await model.authorizeOpen(notification) else { return }
        isOpeningResource = true
        defer { isOpeningResource = false }
        do {
            let loader = NotificationResourceLoader(
                messages: app.session.messagesData,
                maintenance: app.session.maintenanceData,
                invitations: app.session.invitationData,
                memberships: app.session.context.memberships,
                tokenProvider: { try await app.session.propertyAccessToken() }
            )
            let destination = try await loader.load(opened)
            await model.markReadAfterResourceOpen(opened)
            if let destination {
                maintenanceMessageRoute = nil
                route = destination
            } else if ["message", "maintenance_request", "invitation"].contains(opened.resourceType) {
                model.openFailure = .unavailable
            }
        } catch {
            if let notificationError = error as? NotificationServiceError,
               notificationError == .forbidden || notificationError == .notAccessible {
                model.openFailure = .noAccess
            } else if let maintenanceError = error as? MaintenanceServiceError,
                      maintenanceError == .forbidden || maintenanceError == .notAccessible {
                model.openFailure = .noAccess
            } else if let messageError = error as? MessageServiceError,
                      messageError == .forbidden || messageError == .notAccessible {
                model.openFailure = .noAccess
            } else {
                model.openFailure = .unavailable
            }
        }
    }

    @ViewBuilder
    private func resourceView(_ destination: NotificationResourceRoute) -> some View {
        switch destination {
        case let .message(route):
            if let messages = app.session.messagesData, let userID = app.session.userId {
                MessageListView(
                    propertyID: route.propertyID,
                    unitID: route.unitID,
                    service: messages,
                    realtime: app.session.messagesRealtime,
                    currentUserID: userID,
                    tokenProvider: { try await app.session.propertyAccessToken() },
                    translationService: messages as? TranslationDataServicing,
                    initialTenancyID: route.tenancyID,
                    onDone: { self.route = nil }
                )
                .id("notification.message.\(route.tenancyID)")
            }
        case let .maintenance(route):
            if let userID = app.session.userId {
                NavigationStack {
                    MaintenanceDetailView(
                        requestID: route.request.id,
                        context: route.context,
                        initialRequest: route.request,
                        service: app.session.maintenanceData!,
                        translationService: app.session.maintenanceData as? TranslationDataServicing,
                        tokenProvider: { try await app.session.propertyAccessToken() },
                        messagesAvailable: app.session.messagesData != nil,
                        onOpenMessages: { request in
                            guard let tenancyID = request.tenancyId?.nilIfEmpty else { return }
                            maintenanceMessageRoute = NotificationMaintenanceMessage(
                                propertyID: request.propertyId,
                                tenancyID: tenancyID,
                                unitID: request.unitId
                            )
                        }
                    )
                    .sheet(item: $maintenanceMessageRoute) { messageRoute in
                        if let messages = app.session.messagesData, let userID = app.session.userId {
                            MessageListView(
                                propertyID: messageRoute.propertyID,
                                unitID: messageRoute.unitID,
                                service: messages,
                                realtime: app.session.messagesRealtime,
                                currentUserID: userID,
                                tokenProvider: { try await app.session.propertyAccessToken() },
                                translationService: messages as? TranslationDataServicing,
                                initialTenancyID: messageRoute.tenancyID,
                                onDone: { maintenanceMessageRoute = nil }
                            )
                            .environmentObject(app)
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button(app.text(.commonDone)) { self.route = nil }
                        }
                    }
                }
                .id("notification.maintenance.\(route.request.id)")
            }
        case let .invitation(route):
            NavigationStack {
                TenantAccessView(
                    propertyId: route.propertyID,
                    unitId: route.unitID,
                    unitName: route.unitName,
                    service: app.session.invitationData!,
                    tokenProvider: { try await app.session.propertyAccessToken() },
                    onLifecycleChange: { Task { await app.session.loadAccount() } }
                )
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(app.text(.commonDone)) { self.route = nil }
                    }
                }
            }
        }
    }
}

private struct NotificationMaintenanceMessage: Identifiable, Hashable {
    let propertyID: String
    let tenancyID: String
    let unitID: String?
    var id: String { "\(tenancyID):\(unitID ?? "property")" }
}

extension NotificationOpenFailure: Identifiable {
    var id: String { self == .noAccess ? "no-access" : "open-error" }
}

private struct NotificationRow: View {
    @EnvironmentObject private var app: AppModel
    let notification: AppNotification
    let isOpening: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Image(systemName: notification.categoryValue.icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.hpGreen)
                    .frame(width: 40, height: 40)
                    .background(Color.hpGreenSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                if isOpening {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 40, height: 40)
                        .background(Color.hpPaper.opacity(0.9))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.subheadline.weight(notification.isUnread ? .bold : .semibold))
                        .foregroundStyle(Color.hpInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Text(Self.time(notification.createdAt, language: app.language))
                        .font(.caption2)
                        .foregroundStyle(Color.hpMuted)
                        .lineLimit(1)
                }
                Text(notificationBody)
                    .font(.caption)
                    .foregroundStyle(notification.isUnread ? Color.hpInk : Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                if notification.isUnread {
                    Text(app.text(.notificationInboxUnread))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.hpGreen)
                        .accessibilityLabel(Text(app.text(.notificationInboxUnread)))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(notification.isUnread ? Color.hpPaper : Color.hpCanvas)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(
            notification.isUnread ? Color.hpGreen.opacity(0.28) : Color.hpLine
        ))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notification.item.\(notification.id)")
    }

    private var title: String {
        let requested = notification.titleKey
        let allowed: Set<String> = [
            "notification.title.message", "notification.title.maintenance",
            "notification.title.invitation", "notification.title.system"
        ]
        let key = allowed.contains(requested)
            ? (CopyKey(rawValue: requested) ?? notification.categoryValue.titleKey)
            : notification.categoryValue.titleKey
        return app.text(key)
    }

    private var notificationBody: String {
        let fallback: CopyKey
        let allowed: Set<String>
        switch notification.categoryValue {
        case .message:
            fallback = .notificationBodyMessage
            allowed = ["notification.body.message"]
        case .system:
            fallback = .notificationBodySystem
            allowed = ["notification.body.system"]
        case .invitation:
            fallback = .notificationBodyInvitationAccepted
            allowed = ["notification.body.invitation.accepted"]
        case .maintenance:
            fallback = .notificationBodyMaintenanceSubmitted
            allowed = [
                "notification.body.maintenance.submitted",
                "notification.body.maintenance.comment",
                "notification.body.maintenance.acknowledge",
                "notification.body.maintenance.resolve",
                "notification.body.maintenance.close",
                "notification.body.maintenance.reopen",
                "notification.body.maintenance.cancel"
            ]
        }
        if notification.bodyKey == "notification.body.maintenance.cancel" {
            let template = MaintenanceCopy.text(notification.bodyKey, language: app.language)
            let reference = notification.safeMaintenanceReference ?? "—"
            return template.replacingOccurrences(of: "{{reference}}", with: reference)
        }
        guard allowed.contains(notification.bodyKey),
              let key = CopyKey(rawValue: notification.bodyKey) else { return app.text(fallback) }
        let template = app.text(key)
        // Only the strict MR reference allowlisted by the domain model may be
        // substituted. Unknown params never alter the generic safety copy.
        if template.contains("{{reference}}") {
            return template.replacingOccurrences(of: "{{reference}}", with: notification.safeMaintenanceReference ?? "—")
        }
        return template
    }

    private static func time(_ date: Date, language: AppLanguage) -> String {
        let interval = max(0, Date().timeIntervalSince(date))
        if interval < 60 {
            return CopyTable.text(.notificationTimeJustNow, language: language)
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: language == .zhHans ? "zh-Hans" : "en_US")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
