import SwiftUI
import PhotosUI
import QuickLook
import UIKit

struct MaintenanceListView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model: MaintenanceListModel
    @State private var showComposer = false
    @State private var selectedRequest: MaintenanceRequest?
    @State private var messageRoute: MessageRoute?
    @State private var path = NavigationPath()
    @State private var statusFilter: MaintenanceStatus?
    @State private var retryingPropertyScope = false
    @State private var propertyScopeRetryGeneration = UUID()

    @State private var scope: MaintenanceScope
    private let reloadPropertyUnitScope: (() async -> MaintenancePropertyScopeReload)?
    private let service: MaintenanceDataServicing
    private let translationService: TranslationDataServicing?
    private let currentUserID: String
    private let tokenProvider: () async throws -> String
    private let messagesData: MessagesDataServicing?
    private let messagesRealtime: MessagesRealtimeServicing?
    private let onDone: (() -> Void)?

    struct MessageRoute: Identifiable, Equatable, Hashable {
        let id: String
        let propertyID: String?
        let tenancyID: String
        let unitID: String?
    }

    init(
        context: MaintenanceContext,
        service: MaintenanceDataServicing,
        translationService: TranslationDataServicing? = nil,
        currentUserID: String,
        tokenProvider: @escaping () async throws -> String,
        messagesData: MessagesDataServicing? = nil,
        messagesRealtime: MessagesRealtimeServicing? = nil,
        initialRequestID: String? = nil,
        onDone: (() -> Void)? = nil
    ) {
        self.init(
            scope: .unit(context),
            service: service,
            translationService: translationService,
            currentUserID: currentUserID,
            tokenProvider: tokenProvider,
            messagesData: messagesData,
            messagesRealtime: messagesRealtime,
            initialRequestID: initialRequestID,
            onDone: onDone
        )
    }

    init(
        scope: MaintenanceScope,
        service: MaintenanceDataServicing,
        translationService: TranslationDataServicing? = nil,
        currentUserID: String,
        tokenProvider: @escaping () async throws -> String,
        messagesData: MessagesDataServicing? = nil,
        messagesRealtime: MessagesRealtimeServicing? = nil,
        initialRequestID: String? = nil,
        onDone: (() -> Void)? = nil,
        reloadPropertyUnitScope: (() async -> MaintenancePropertyScopeReload)? = nil
    ) {
        let normalizedScope = scope.normalized
        _scope = State(initialValue: normalizedScope)
        self.reloadPropertyUnitScope = reloadPropertyUnitScope
        self.service = service
        self.translationService = translationService
        self.currentUserID = currentUserID
        self.tokenProvider = tokenProvider
        self.messagesData = messagesData
        self.messagesRealtime = messagesRealtime
        self.onDone = onDone
        _model = StateObject(wrappedValue: MaintenanceListModel(
            scope: normalizedScope, service: service, tokenProvider: tokenProvider
        ))
        if let initialRequestID {
            _selectedRequest = State(initialValue: nil)
            _path = State(initialValue: NavigationPath([initialRequestID]))
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    heading
                    scopeNote

                    if model.hasLoadedOnce && !model.requests.isEmpty {
                        filterBar
                    }

                    if model.isLoading && !model.hasLoadedOnce {
                        loadingState
                    } else if model.hasLoadedOnce && model.requests.isEmpty && model.error == nil {
                        emptyState
                    } else if filteredRequests.isEmpty && model.error == nil {
                        filteredEmptyState
                    }

                    if let error = model.error {
                        errorPanel(error)
                    }

                    ForEach(filteredRequests) { request in
                        Button {
                            selectedRequest = request
                            path.append(request.id)
                        } label: {
                            MaintenanceRequestRow(
                                request: request,
                                showsLocation: scope.unitContext == nil
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("maintenance.request.\(request.id)")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 28)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .background(Color.hpCanvas)
            .navigationTitle(app.mt(MKey.title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if let onDone {
                        Button(app.text(.commonDone), action: onDone)
                            .accessibilityIdentifier("maintenance.done")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await retryScope() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(HPServiceToolbarIconButtonStyle())
                    .accessibilityLabel(Text(app.text(.commonRefresh)))
                    .accessibilityIdentifier("maintenance.refresh")
                }
            }
            .navigationDestination(for: String.self) { requestID in
                if let request = model.requests.first(where: { $0.id == requestID }) {
                    detailView(requestID: requestID, initial: request)
                } else if let selectedRequest, selectedRequest.id == requestID {
                    detailView(requestID: requestID, initial: selectedRequest)
                } else if scope.unitContext != nil {
                    detailView(requestID: requestID, initial: nil)
                } else if let listError = model.error {
                    HPStatePanel(
                        title: app.mt(listError),
                        message: "",
                        icon: "exclamationmark.triangle.fill",
                        tone: .neutral
                    )
                    .accessibilityIdentifier("maintenance.detail-unavailable")
                } else if model.hasLoadedOnce {
                    HPStatePanel(
                        title: app.mt(MaintenanceServiceError.notAccessible),
                        message: "",
                        icon: "lock.shield",
                        tone: .neutral
                    )
                    .accessibilityIdentifier("maintenance.detail-unavailable")
                } else {
                    ProgressView(app.text(.commonLoading))
                        .frame(maxWidth: .infinity, minHeight: 150)
                        .accessibilityIdentifier("maintenance.detail-resolving")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("maintenance.list")
        .task(id: scope) {
            model.replaceScope(scope)
            await model.load()
        }
        .refreshable { await retryScope() }
        .sheet(isPresented: $showComposer, onDismiss: {
            Task { await model.refreshPreservingRows() }
        }) {
            if let composerContext = scope.submissionContext {
                NavigationStack {
                    MaintenanceComposerView(
                        context: composerContext,
                        currentUserID: currentUserID,
                        service: service,
                        tokenProvider: tokenProvider,
                        onDone: { showComposer = false },
                        onView: { result in
                            showComposer = false
                            Task {
                                await model.refreshPreservingRows()
                                path.append(result.id)
                            }
                        }
                    )
                    .environmentObject(app)
                }
            }
        }
        .sheet(item: $messageRoute) { route in
            NavigationStack { messagesView(route: route) }
                .environmentObject(app)
        }
        .onChange(of: scope) { _, _ in
            path = NavigationPath()
            selectedRequest = nil
            messageRoute = nil
            statusFilter = nil
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 13) {
                HPServiceIcon(systemName: "wrench.and.screwdriver.fill", size: 48)
                VStack(alignment: .leading, spacing: 5) {
                    Text(app.mt(MKey.title))
                        .font(.title3.bold())
                        .foregroundStyle(Color.hpInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(scopeSubtitle)
                        .font(.caption)
                        .foregroundStyle(Color.hpMuted)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if scope.submissionContext != nil && model.canSubmit {
                Button { showComposer = true } label: {
                    Label(app.mt(MKey.newRequest), systemImage: "plus")
                        .frame(maxWidth: .infinity)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .accessibilityIdentifier("maintenance.new")
            }
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [Color.hpGreenSoft.opacity(0.9), Color.hpPaper],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                .stroke(Color.hpLine.opacity(0.8), lineWidth: 1)
        }
    }

    private var filteredRequests: [MaintenanceRequest] {
        guard let statusFilter else { return model.requests }
        return model.requests.filter { $0.statusValue == statusFilter }
    }

    private var filterStatuses: [MaintenanceStatus] {
        let all: [MaintenanceStatus] = [.submitted, .inProgress, .reopened, .resolved, .closed, .cancelled]
        return all.filter { status in
            status == statusFilter || model.requests.contains { $0.statusValue == status }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                MaintenanceFilterChip(
                    title: app.text(.portfolioFilterAll),
                    isSelected: statusFilter == nil
                ) { statusFilter = nil }
                .accessibilityIdentifier("maintenance.filter.all")

                ForEach(filterStatuses, id: \.self) { status in
                    MaintenanceFilterChip(
                        title: app.mt(status.titleKey),
                        isSelected: statusFilter == status
                    ) { statusFilter = status }
                    .accessibilityIdentifier("maintenance.filter.\(status.rawValue)")
                }
            }
            .padding(.vertical, 1)
        }
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
                .tint(Color.hpGreen)
            Text(app.text(.commonLoading))
                .font(.caption)
                .foregroundStyle(Color.hpMuted)
        }
        .frame(maxWidth: .infinity, minHeight: 170)
    }

    private var filteredEmptyState: some View {
        HPStatePanel(
            title: app.mt(MKey.emptyTitle),
            message: app.mt(MKey.emptyBody),
            icon: "line.3.horizontal.decrease.circle",
            tone: .neutral
        )
        .accessibilityIdentifier("maintenance.filter-empty")
    }

    private var scopeSubtitle: String {
        switch scope {
        case .allProperties:
            return UIOverhaulCopy.text(app.language, zh: "全部房产的私密维修与处理进度。", en: "Private maintenance and progress across all properties.")
        case .property:
            return UIOverhaulCopy.text(app.language, zh: "当前房产公共区域及各单元的私密维修与处理进度。", en: "Private maintenance for shared areas and every unit in this property.")
        case .publicArea:
            return UIOverhaulCopy.text(app.language, zh: "仅显示当前房产的公共区域维修。", en: "Shared-area maintenance requests for this property only.")
        case .unit:
            return app.mt(MKey.subtitle)
        }
    }

    private var scopeNote: some View {
        let text: String
        let systemImage: String
        switch scope {
        case .allProperties:
            text = UIOverhaulCopy.text(
                app.language,
                zh: "显示全部房产中你有权访问的工单。",
                en: "Showing requests you can access across all properties."
            )
            systemImage = "building.2"
        case .property:
            text = UIOverhaulCopy.text(
                app.language,
                zh: "显示该房产公共区域及所有单元的工单。",
                en: "Showing shared-area and every-unit requests for this property."
            )
            systemImage = "building.2"
        case .publicArea:
            text = UIOverhaulCopy.text(
                app.language,
                zh: "仅显示 unit_id 为空的房产公共工单。",
                en: "Showing only property-level requests without a unit."
            )
            systemImage = "building.2"
        case let .unit(context):
            text = app.mt(context.isLandlord ? MKey.landlordScope : MKey.tenantScope)
            systemImage = context.isLandlord ? "building.2" : "key"
        }
        return Label(text, systemImage: systemImage)
            .font(.caption2.weight(.medium))
            .foregroundStyle(Color.hpMuted)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.hpPaper.opacity(0.72))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityIdentifier("maintenance.scope")
    }

    private var emptyState: some View {
        let message: String
        if scope.unitContext == nil {
            message = UIOverhaulCopy.text(
                app.language,
                zh: "当前范围内暂无维修工单。",
                en: "There are no maintenance requests in this scope."
            )
        } else {
            message = app.mt(MKey.emptyBody)
        }
        return VStack(alignment: .leading, spacing: 14) {
            HPStatePanel(
                title: app.mt(MKey.emptyTitle),
                message: message,
                icon: "wrench.and.screwdriver.fill",
                tone: .success
            )
            if scope.submissionContext != nil && model.canSubmit {
                Button { showComposer = true } label: {
                    Label(app.mt(MKey.newRequest), systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .accessibilityIdentifier("maintenance.empty-new")
            }
        }
        .accessibilityIdentifier("maintenance.empty")
    }

    private func errorPanel(_ error: MaintenanceServiceError) -> some View {
        HStack(alignment: .top, spacing: 12) {
            HPServiceIcon(systemName: "exclamationmark.triangle.fill", tone: .warning, size: 38)
            VStack(alignment: .leading, spacing: 10) {
                Text(app.mt(error))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.hpInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("maintenance.list-error")
                Button {
                    Task { await retryScope() }
                } label: {
                    HStack(spacing: 7) {
                        if retryingPropertyScope {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(app.text(.commonRetry))
                    }
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.hpGreenDark)
                .disabled(retryingPropertyScope)
                .accessibilityIdentifier("maintenance.list-retry")
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.hpAmberSoft.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.hpAmber.opacity(0.18), lineWidth: 1)
        }
    }

    private func retryScope() async {
        guard let reloadPropertyUnitScope else {
            await model.load()
            return
        }
        let retryGeneration = UUID()
        propertyScopeRetryGeneration = retryGeneration
        retryingPropertyScope = true
        defer {
            if propertyScopeRetryGeneration == retryGeneration {
                retryingPropertyScope = false
            }
        }
        let result = await reloadPropertyUnitScope()
        guard propertyScopeRetryGeneration == retryGeneration else { return }
        switch result {
        case let .ready(next):
            if next != scope {
                scope = next
            } else {
                model.replaceScope(next)
                await model.load()
            }
        case .unavailable:
            if let propertyID = scope.propertyId {
                let unknown = MaintenanceScope.property(propertyId: propertyID)
                if unknown != scope {
                    scope = unknown
                } else {
                    model.replaceScope(unknown)
                    await model.load()
                }
            } else {
                await model.load()
            }
        }
    }

    private func detailContext(for request: MaintenanceRequest?) -> MaintenanceContext? {
        if let unitContext = scope.unitContext { return unitContext }
        guard let request else { return nil }
        // Cross-property lists cannot reuse the original selected Unit. The
        // row has already passed scope validation; server can_write continues
        // to decide whether this landlord may act on the individual request.
        return MaintenanceContext(
            request: request,
            isLandlord: request.viewerRole == "landlord",
            allowsTenantWithoutTenancy: request.unitId == nil && request.tenancyId == nil
        )
    }

    @ViewBuilder
    private func detailView(requestID: String, initial: MaintenanceRequest?) -> some View {
        if let context = detailContext(for: initial) {
            MaintenanceDetailView(
                requestID: requestID,
                context: context,
                initialRequest: initial,
                service: service,
                translationService: translationService,
                tokenProvider: tokenProvider,
                messagesAvailable: messagesData != nil,
                onOpenMessages: { request in
                    guard messagesData != nil,
                          let tenancyID = request.tenancyId?.nilIfEmpty else { return }
                    messageRoute = MessageRoute(
                        id: tenancyID,
                        propertyID: request.propertyId,
                        tenancyID: tenancyID,
                        unitID: request.unitId
                    )
                }
            )
            .environmentObject(app)
        }
    }

    @ViewBuilder
    private func messagesView(route: MessageRoute) -> some View {
        if let messagesData {
            MessageListView(
                propertyID: route.propertyID,
                unitID: route.unitID,
                service: messagesData,
                realtime: messagesRealtime,
                currentUserID: currentUserID,
                tokenProvider: tokenProvider,
                translationService: translationService ?? (messagesData as? TranslationDataServicing),
                initialTenancyID: route.tenancyID,
                onDone: { messageRoute = nil }
            )
            .environmentObject(app)
        } else {
            HPStatePanel(
                title: app.mt(MKey.messageUnavailable),
                message: "",
                icon: "message.badge.xmark",
                tone: .neutral
            )
        }
    }
}

private struct MaintenanceFilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 13)
                .frame(minHeight: 44)
                .background(isSelected ? Color.hpGreen : Color.hpPaper)
                .foregroundStyle(isSelected ? Color.white : Color.hpMuted)
                .clipShape(Capsule())
                .overlay {
                    Capsule().stroke(isSelected ? Color.clear : Color.hpLine, lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct MaintenanceRequestRow: View {
    @EnvironmentObject private var app: AppModel
    let request: MaintenanceRequest
    let showsLocation: Bool

    private var locationText: String {
        let property = request.property.name.nilIfEmpty ?? UIOverhaulCopy.text(
            app.language, zh: "房产", en: "Property"
        )
        let unit = request.unit?.name.nilIfEmpty ?? UIOverhaulCopy.text(
            app.language, zh: "公共区域 / 整栋", en: "Common area / Whole property"
        )
        return "\(property) · \(unit)"
    }

    private var nextStep: String {
        guard let status = request.statusValue else { return app.mt(MKey.timeline) }
        if request.isLandlord {
            if status.canAcknowledge { return app.mt(MKey.acknowledge) }
            if status.canResolve { return app.mt(MKey.resolve) }
            if status.canClose { return app.mt(MKey.close) }
        } else if status.canReopen {
            return app.mt(MKey.reopen)
        }
        if status == .cancelled { return app.mt(MKey.cancelledReadonly) }
        return app.mt(MKey.timeline)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                HPServiceIcon(
                    systemName: request.categoryValue?.icon ?? "wrench.fill",
                    tone: request.urgencyValue == .emergency ? .danger : .success,
                    size: 42
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.mt(MaintenanceRawCopy.category(request.category)))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.hpGreenDark)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(request.description)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.hpInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(request.reference.isEmpty ? request.id : request.reference)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(Color.hpSubtle)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.hpSubtle)
                    .padding(.top, 4)
            }

            HStack(alignment: .top, spacing: 8) {
                if let status = request.statusValue {
                    HPBadge(text: app.mt(status.titleKey), tone: status.tone)
                }
                HPBadge(text: app.mt(request.urgencyValue.titleKey), tone: request.urgencyValue.tone)
                if let count = request.photoCount, count > 0 {
                    Label("\(count)", systemImage: "photo.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.hpMuted)
                        .padding(.vertical, 4)
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            if showsLocation {
                Label(locationText, systemImage: "mappin.and.ellipse")
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("maintenance.request.location.\(request.id)")
            }

            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "clock")
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
                    .padding(.top, 2)
                Text(MaintenanceDateFormat.dateTime(request.lastEventAt ?? request.createdAt))
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }

            Label(nextStep, systemImage: request.statusValue == .cancelled ? "lock.fill" : "arrow.right.circle.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.hpGreenDark)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.hpGreenSoft.opacity(0.62))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                .stroke(Color.hpLine, lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: HPRadius.card))
    }
}

struct MaintenanceComposerView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: MaintenanceComposerModel
    @State private var showLeaveConfirmation = false

    private let context: MaintenanceContext
    private let onDone: () -> Void
    private let onView: (MaintenanceSubmissionResult) -> Void

    init(
        context: MaintenanceContext,
        currentUserID: String,
        service: MaintenanceDataServicing,
        tokenProvider: @escaping () async throws -> String,
        onDone: @escaping () -> Void,
        onView: @escaping (MaintenanceSubmissionResult) -> Void
    ) {
        self.context = context
        self.onDone = onDone
        self.onView = onView
        _model = StateObject(wrappedValue: MaintenanceComposerModel(
            context: context, currentUserID: currentUserID,
            service: service, tokenProvider: tokenProvider
        ))
    }

    var body: some View {
        Group {
            if case let .succeeded(result) = model.phase {
                success(result)
            } else {
                form
            }
        }
        .background(Color.hpCanvas)
        .navigationTitle(app.mt(model.didSucceed ? MKey.successTitle : MKey.formTitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(app.text(.commonCancel)) { requestClose() }
                    .buttonStyle(HPServiceToolbarButtonStyle())
                    .disabled(model.isBusy)
                    .accessibilityIdentifier("maintenance.composer-cancel")
            }
        }
        .interactiveDismissDisabled(model.isBusy)
        .alert(app.mt(MKey.leaveWarning), isPresented: $showLeaveConfirmation) {
            Button(app.text(.commonCancel), role: .cancel) {}
            Button(app.text(.commonDone), role: .destructive) { onDone() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("maintenance.composer")
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HPServicePageIntro(
                    icon: "wrench.and.screwdriver.fill",
                    title: app.mt(MKey.formTitle),
                    subtitle: app.mt(MKey.subtitle)
                )
                emergencyNotice

                HPServiceSection(title: app.mt(MKey.category), icon: "square.grid.2x2.fill") {
                    categorySection
                }

                HPServiceSection(title: app.mt(MKey.urgency), icon: "flag.fill") {
                    urgencySection
                }

                HPServiceSection(
                    title: CopyTable.text(.serviceSectionRequest, language: app.language),
                    icon: "text.alignleft"
                ) {
                    VStack(alignment: .leading, spacing: 15) {
                        descriptionSection
                        accessSection
                    }
                }

                HPServiceSection(
                    title: app.mt(MKey.photos),
                    icon: "photo.on.rectangle.angled",
                    content: { photosSection },
                    footnote: app.mt(MKey.photosHint)
                )

                privacyNote

                if let fieldError = model.fieldError {
                    HPStatePanel(
                        title: fieldError == .description ? app.mt(MKey.descriptionRequired) :
                            fieldError == .count ? app.mt(MKey.photoCount) : app.mt(MKey.photoInvalid),
                        message: "",
                        icon: "exclamationmark.circle.fill",
                        tone: .danger
                    )
                    .accessibilityIdentifier("maintenance.form.validation")
                }
                if let error = model.error {
                    HPStatePanel(
                        title: app.mt(error),
                        message: "",
                        icon: "exclamationmark.triangle.fill",
                        tone: .danger
                    )
                    .accessibilityIdentifier("maintenance.submit-error")
                }

                Button {
                    Task { await model.submit() }
                } label: {
                    HStack(spacing: 8) {
                        if model.isBusy { ProgressView().tint(.white) }
                        Text(submitTitle)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .disabled(!model.canSubmit)
                .accessibilityIdentifier("maintenance.submit")
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
    }

    private var submitTitle: String {
        switch model.phase {
        case .uploading: app.mt(MKey.uploading)
        case .submitting: app.mt(MKey.submitting)
        default:
            model.error == nil ? app.mt(MKey.submit) : app.mt(MKey.retrySubmit)
        }
    }

    private var emergencyNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(app.mt(MKey.emergencyTitle), systemImage: "exclamationmark.octagon.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.hpRed)
                .fixedSize(horizontal: false, vertical: true)
            Text(app.mt(MKey.emergencyBody))
                .font(.caption2)
                .foregroundStyle(Color.hpInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hpRedSoft)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .accessibilityIdentifier("maintenance.emergency-notice")
    }

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 8) {
                ForEach(MaintenanceCategory.allCases) { category in
                    Button {
                        if model.canEdit { model.category = category }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: category.icon).font(.caption2)
                            Text(app.mt(category.titleKey))
                                .font(.caption.weight(.medium))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 2)
                            if model.category == category {
                                Image(systemName: "checkmark.circle.fill").font(.caption2)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 46)
                        .foregroundStyle(model.category == category ? Color.hpGreenDark : Color.hpInk)
                        .background(model.category == category ? Color.hpGreenSoft : Color.hpPaper)
                        .clipShape(RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).stroke(model.category == category ? Color.hpGreen : Color.hpLine))
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.canEdit)
                    .accessibilityIdentifier("maintenance.category.\(category.rawValue)")
                }
            }
        }
    }

    private var urgencySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(MaintenanceUrgency.allCases) { urgency in
                Button {
                    if model.canEdit { model.urgency = urgency }
                } label: {
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: model.urgency == urgency ? "largecircle.fill.circle" : "circle")
                            .font(.caption)
                            .foregroundStyle(urgency == .emergency ? Color.hpRed : Color.hpGreen)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.mt(urgency.titleKey))
                                .font(.caption.weight(.semibold))
                            Text(app.mt(urgency.detailKey))
                                .font(.caption2)
                                .foregroundStyle(Color.hpMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                    }
                    .padding(11)
                    .frame(minHeight: 44)
                    .background(selectionBackground(for: urgency))
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(model.urgency == urgency ? selectionColor(for: urgency).opacity(0.45) : Color.hpLine, lineWidth: 1)
                    }
                }
                .buttonStyle(.plain)
                .disabled(!model.canEdit)
                .accessibilityIdentifier("maintenance.urgency.\(urgency.rawValue)")
            }
        }
    }

    private var descriptionSection: some View {
        HPServiceField(label: app.mt(MKey.description)) {
            TextField(app.mt(MKey.descriptionPlaceholder), text: $model.descriptionText, axis: .vertical)
                .lineLimit(4...8)
                .textInputAutocapitalization(.sentences)
                .padding(11)
                .background(Color.hpCanvas.opacity(0.72))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.hpLine, lineWidth: 1)
                }
                .disabled(!model.canEdit)
                .accessibilityIdentifier("maintenance.description")
        }
    }

    private var accessSection: some View {
        HPServiceField(label: app.mt(MKey.accessWindow)) {
            TextField(app.mt(MKey.accessPlaceholder), text: $model.accessWindow)
                .textInputAutocapitalization(.sentences)
                .padding(.horizontal, 11)
                .frame(minHeight: 46)
                .background(Color.hpCanvas.opacity(0.72))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.hpLine, lineWidth: 1)
                }
                .disabled(!model.canEdit)
                .accessibilityIdentifier("maintenance.access-window")
        }
    }

    private var photosSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), spacing: 8)], spacing: 8) {
                ForEach(model.photos) { photo in
                    ZStack(alignment: .topTrailing) {
                        if let image = UIImage(data: photo.data) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(height: 82)
                                .frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        if photo.storagePath != nil {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(Color.hpGreen)
                                .padding(5)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        }
                        Button { model.removePhoto(id: photo.id) } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.body)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.hpInk.opacity(0.72))
                        }
                        .disabled(!model.canEdit)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityLabel(Text(app.mt(MKey.removePhoto)))
                        .accessibilityIdentifier("maintenance.photo.remove.\(photo.id)")
                    }
                    .accessibilityIdentifier("maintenance.photo.\(photo.id)")
                }
                if model.photos.count < MaintenancePhotoPayload.maximumCount {
                    PhotosPicker(selection: $model.selectedPhotoItem, matching: .images, photoLibrary: .shared()) {
                        VStack(spacing: 5) {
                            Image(systemName: "photo.badge.plus")
                            Text(app.mt(MKey.addPhoto))
                                .font(.caption2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 82)
                        .foregroundStyle(Color.hpGreenDark)
                        .background(Color.hpGreenSoft.opacity(0.55))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hpGreen.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4])))
                    }
                    .disabled(!model.canEdit)
                    .accessibilityIdentifier("maintenance.add-photo")
                }
            }
        }
    }

    private var privacyNote: some View {
        Label(app.mt(MKey.privacy), systemImage: "lock.shield.fill")
            .font(.caption2.weight(.medium))
            .foregroundStyle(Color.hpMuted)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.hpGreenSoft.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func selectionColor(for urgency: MaintenanceUrgency) -> Color {
        switch urgency {
        case .routine: .hpGreen
        case .urgent: .hpAmber
        case .emergency: .hpRed
        }
    }

    private func selectionBackground(for urgency: MaintenanceUrgency) -> Color {
        guard model.urgency == urgency else { return Color.clear }
        switch urgency {
        case .routine: return .hpGreenSoft.opacity(0.65)
        case .urgent: return .hpAmberSoft.opacity(0.7)
        case .emergency: return .hpRedSoft.opacity(0.7)
        }
    }

    private func requestClose() {
        if model.isBusy { return }
        if !model.descriptionText.isEmpty || !model.photos.isEmpty {
            showLeaveConfirmation = true
        } else {
            onDone()
        }
    }

    private func success(_ result: MaintenanceSubmissionResult) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 42))
                        .foregroundStyle(Color.hpGreen)
                    Text(app.mt(MKey.successTitle))
                        .font(.title3.bold())
                    Text(app.mt(MKey.successBody))
                        .font(.caption)
                        .foregroundStyle(Color.hpMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(result.reference)
                        .font(.system(.title3, design: .monospaced).weight(.bold))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("maintenance.success.reference")
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.hpGreenSoft)
                .clipShape(RoundedRectangle(cornerRadius: 17))

                if model.urgency == .emergency {
                    Label(app.mt(MKey.successEmergency), systemImage: "exclamationmark.octagon.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.hpRed)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(12)
                        .background(Color.hpRedSoft)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityIdentifier("maintenance.success.emergency")
                }

                Button { onView(result) } label: {
                    Text(app.mt(MKey.viewDetails)).frame(maxWidth: .infinity)
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .accessibilityIdentifier("maintenance.success.view")
                Button(app.mt(MKey.done), action: onDone)
                    .buttonStyle(HPSecondaryButtonStyle())
                    .accessibilityIdentifier("maintenance.success.done")
            }
            .padding(18)
        }
    }
}

struct MaintenanceDetailView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: MaintenanceDetailModel
    @State private var preview: MaintenanceFilePreview?
    @State private var didInitialLoad = false

    let requestID: String
    private let messagesAvailable: Bool
    private let onOpenMessages: (MaintenanceRequest) -> Void

    struct MaintenanceFilePreview: Identifiable {
        let id: String
        let url: URL
    }

    init(
        requestID: String,
        context: MaintenanceContext,
        initialRequest: MaintenanceRequest? = nil,
        service: MaintenanceDataServicing,
        translationService: TranslationDataServicing? = nil,
        tokenProvider: @escaping () async throws -> String,
        messagesAvailable: Bool = true,
        onOpenMessages: @escaping (MaintenanceRequest) -> Void
    ) {
        self.requestID = requestID
        self.messagesAvailable = messagesAvailable
        self.onOpenMessages = onOpenMessages
        _model = StateObject(wrappedValue: MaintenanceDetailModel(
            requestID: requestID, context: context, initialRequest: initialRequest,
            service: service, translationService: translationService, tokenProvider: tokenProvider
        ))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let request = model.request {
                    requestHeader(request)

                    HPServiceSection(
                        title: CopyTable.text(.serviceSectionRequest, language: app.language),
                        icon: "text.alignleft"
                    ) {
                        descriptionCard(request)
                    }

                    if showsManagement(request) {
                        HPServiceSection(
                            title: CopyTable.text(.serviceSectionManagement, language: app.language),
                            icon: "slider.horizontal.3"
                        ) {
                            actionBar(request)
                        }
                    }

                    HPServiceSection(
                        title: CopyTable.text(.serviceSectionProgress, language: app.language),
                        icon: "clock.arrow.circlepath"
                    ) {
                        timeline(request)
                        if model.canWrite {
                            Divider()
                            commentComposer
                        }
                    }

                    if messagesAvailable, request.tenancyId?.nilIfEmpty != nil {
                        HPServiceSection(
                            title: CopyTable.text(.serviceSectionNotes, language: app.language),
                            icon: "bubble.left.and.bubble.right.fill"
                        ) {
                            messageButton(request)
                        }
                    }
                } else if model.isLoading {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large).tint(Color.hpGreen)
                        Text(app.text(.commonLoading))
                            .font(.caption)
                            .foregroundStyle(Color.hpMuted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 180)
                }

                if let error = model.error {
                    HStack(alignment: .top, spacing: 12) {
                        HPServiceIcon(systemName: "exclamationmark.triangle.fill", tone: .danger, size: 38)
                        VStack(alignment: .leading, spacing: 9) {
                            Text(app.mt(error))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.hpInk)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("maintenance.detail-error")
                            Button(app.text(.commonRetry)) { Task { await model.load() } }
                                .font(.caption.weight(.semibold))
                                .frame(minHeight: 44)
                                .foregroundStyle(Color.hpGreenDark)
                                .accessibilityIdentifier("maintenance.detail-retry")
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .background(Color.hpRedSoft.opacity(0.55))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                if let notice = model.notice {
                    Label(app.mt(MKey.staleReloaded), systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption)
                        .foregroundStyle(Color.hpAmber)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.hpAmberSoft.opacity(0.6))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityIdentifier("maintenance.stale-notice")
                        .onAppear {
                            Task {
                                try? await Task.sleep(for: .seconds(5))
                                if model.notice?.id == notice.id { model.dismissNotice() }
                            }
                        }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(Color.hpCanvas)
        .navigationTitle(model.request?.reference ?? app.mt(MKey.detailTitle))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refreshAfterForeground() }
        .onChange(of: app.language) { _, _ in model.languageDidChange() }
        .task {
            guard !didInitialLoad else { return }
            await model.load()
            didInitialLoad = true
        }
        .onChange(of: scenePhase) { old, new in
            handleScenePhase(from: old, to: new)
        }
        .sheet(item: $model.actionDraft) { draft in
            MaintenanceActionSheet(
                draft: draft, isSending: model.isSending,
                error: model.error.map { app.mt($0) }
            ) { text in
                model.actionDraft?.text = text
                Task { await model.confirmAction() }
            } onCancel: {
                model.cancelAction()
            }
            .environmentObject(app)
            .presentationDetents([.medium])
        }
        .sheet(item: $preview, onDismiss: {
            if let preview { model.cleanupDownload(preview.id) }
        }) { file in
            MaintenanceQuickLookView(url: file.url)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("maintenance.detail")
    }

    private func handleScenePhase(from old: ScenePhase, to new: ScenePhase) {
        guard old != .active, new == .active, didInitialLoad else { return }
        Task { await model.refreshAfterForeground() }
    }

    private func requestHeader(_ request: MaintenanceRequest) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                HPServiceIcon(
                    systemName: request.categoryValue?.icon ?? "wrench.fill",
                    tone: request.urgencyValue == .emergency ? .danger : .success,
                    size: 46
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.mt(MaintenanceRawCopy.category(request.category)))
                        .font(.headline)
                        .foregroundStyle(Color.hpInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(request.reference)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(Color.hpMuted)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 0)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { headerBadges(request) }
                VStack(alignment: .leading, spacing: 8) { headerBadges(request) }
            }

            HPServiceMetaRow(
                icon: "calendar.badge.clock",
                text: "\(app.mt(MKey.reportedAt)) \(MaintenanceDateFormat.dateTime(request.createdAt))"
            )
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [Color.hpGreenSoft.opacity(0.82), Color.hpPaper],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous)
                .stroke(Color.hpLine.opacity(0.8), lineWidth: 1)
        }
        .accessibilityIdentifier("maintenance.detail.header")
    }

    @ViewBuilder
    private func headerBadges(_ request: MaintenanceRequest) -> some View {
        if let status = request.statusValue {
            HPBadge(text: app.mt(status.titleKey), tone: status.tone)
        }
        HPBadge(text: app.mt(request.urgencyValue.titleKey), tone: request.urgencyValue.tone)
        if let unitName = request.unit?.name.nilIfEmpty {
            HPBadge(text: unitName, tone: .neutral)
        } else if request.unitId == nil {
            HPBadge(
                text: UIOverhaulCopy.text(app.language, zh: "公共区域 / 整栋", en: "Common area / Whole property"),
                tone: .neutral
            )
        }
    }

    private func descriptionCard(_ request: MaintenanceRequest) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HPServiceMetaRow(icon: "mappin.and.ellipse", text: locationText(request))
                .accessibilityIdentifier("maintenance.detail.location")
            Divider()
            if TranslationEligibility.hasSourceText(request.description) {
                TranslatableText(
                    translations: model.translations,
                    resource: TranslationResource(
                        scopeID: request.id,
                        kind: .maintenanceRequest,
                        resourceID: request.id,
                        target: app.language.translationTarget
                    ),
                    sourceText: request.description,
                    maxWidth: .infinity,
                    accessibilityPrefix: "maintenance.translate-request"
                ) { displayText in
                    Text(displayText)
                        .font(.body)
                        .foregroundStyle(Color.hpInk)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("maintenance.detail.description-text")
                }
            }
            if let access = request.accessWindow, !access.isEmpty {
                Divider()
                HPServiceMetaRow(
                    icon: "clock.badge.checkmark",
                    text: "\(app.mt(MKey.access)): \(access)"
                )
                .accessibilityIdentifier("maintenance.detail.access")
            }
            if request.urgencyValue == .emergency {
                Label(app.mt(MKey.emergencyBody), systemImage: "exclamationmark.octagon.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.hpRed)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.hpRedSoft.opacity(0.7))
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .accessibilityIdentifier("maintenance.detail.emergency")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func locationText(_ request: MaintenanceRequest) -> String {
        let property = request.property.name.nilIfEmpty ?? UIOverhaulCopy.text(
            app.language, zh: "房产", en: "Property"
        )
        let unit = request.unit?.name.nilIfEmpty ?? UIOverhaulCopy.text(
            app.language, zh: "公共区域 / 整栋", en: "Common area / Whole property"
        )
        return "\(property) · \(unit)"
    }

    private func showsManagement(_ request: MaintenanceRequest) -> Bool {
        guard let status = request.statusValue else { return false }
        if status == .cancelled { return true }
        guard model.canWrite else { return false }
        return model.isLandlord
            ? (status.canAcknowledge || status.canResolve || status.canClose || status.canCancel)
            : status.canReopen
    }

    @ViewBuilder
    private func actionBar(_ request: MaintenanceRequest) -> some View {
        if request.statusValue == .cancelled {
            Label(app.mt(MKey.cancelledReadonly), systemImage: "lock.fill")
                .font(.caption)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.hpCanvas.opacity(0.7))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityIdentifier("maintenance.cancelled-readonly")
        } else if model.canWrite, let status = request.statusValue {
            VStack(alignment: .leading, spacing: 10) {
                if model.isLandlord {
                    if status.canAcknowledge {
                        actionButton(.acknowledge, prominent: true)
                    }
                    if status.canResolve {
                        actionButton(.resolve, prominent: true)
                    }
                    if status.canClose {
                        actionButton(.close, prominent: false)
                    }
                    if status.canCancel {
                        actionButton(.cancel, prominent: false)
                    }
                } else if status.canReopen {
                    actionButton(.reopen, prominent: false)
                }
                if model.isSending {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(app.text(.commonLoading))
                            .font(.caption2)
                            .foregroundStyle(Color.hpMuted)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("maintenance.actions")
        }
    }

    private func actionButton(_ action: MaintenanceAction, prominent: Bool) -> some View {
        Button {
            if action == .acknowledge || action == .close {
                model.begin(action)
                Task { await model.confirmAction() }
            } else {
                model.begin(action)
            }
        } label: {
            Label(title(for: action), systemImage: icon(for: action))
                .frame(maxWidth: .infinity)
                .frame(minHeight: 46)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(
            action == .cancel
                ? AnyButtonStyle(MaintenanceQuietDangerButtonStyle())
                : prominent
                    ? AnyButtonStyle(HPPrimaryButtonStyle())
                    : AnyButtonStyle(HPSecondaryButtonStyle())
        )
        .disabled(model.isSending)
        .accessibilityIdentifier("maintenance.action.\(action.rawValue)")
    }

    private func icon(for action: MaintenanceAction) -> String {
        switch action {
        case .acknowledge: "hammer.fill"
        case .resolve: "checkmark.circle.fill"
        case .close: "archivebox.fill"
        case .reopen: "arrow.uturn.backward.circle.fill"
        case .cancel: "xmark.circle"
        case .comment: "bubble.left.fill"
        }
    }

    private func title(for action: MaintenanceAction) -> String {
        switch action {
        case .acknowledge: app.mt(MKey.acknowledge)
        case .resolve: app.mt(MKey.resolve)
        case .close: app.mt(MKey.close)
        case .reopen: app.mt(MKey.reopen)
        case .cancel: app.mt(MKey.cancelRequest)
        case .comment: app.mt(MKey.comment)
        }
    }

    private func timeline(_ request: MaintenanceRequest) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if request.timeline.isEmpty {
                Text(app.mt(MKey.noEvents))
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            }
            ForEach(Array(request.timeline.enumerated()), id: \.element.id) { index, event in
                MaintenanceEventRow(
                    event: event,
                    requestDescription: request.description,
                    requestID: request.id,
                    target: app.language.translationTarget,
                    translations: model.translations,
                    isLast: index == request.timeline.count - 1,
                    downloadState: model.downloads,
                    openAttachment: { attachment in
                        Task {
                            await model.download(attachment)
                            if let url = model.downloads[attachment.id]?.localURL {
                                preview = MaintenanceFilePreview(id: attachment.id, url: url)
                            }
                        }
                    },
                    retryAttachment: { attachment in
                        Task { await model.download(attachment) }
                    }
                )
                .environmentObject(app)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("maintenance.timeline")
    }

    private var commentComposer: some View {
        HPServiceField(label: app.mt(MKey.comment)) {
            HStack(alignment: .bottom, spacing: 9) {
                TextField(app.mt(MKey.commentPlaceholder), text: $model.comment, axis: .vertical)
                    .lineLimit(2...5)
                    .padding(11)
                    .background(Color.hpCanvas.opacity(0.72))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.hpLine, lineWidth: 1)
                    }
                    .accessibilityIdentifier("maintenance.comment-field")
                Button {
                    Task { await model.sendComment() }
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 46, height: 46)
                }
                .buttonStyle(MaintenanceIconButtonStyle())
                .disabled(model.isSending || model.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(Text(app.mt(MKey.sendComment)))
                .accessibilityIdentifier("maintenance.comment-send")
            }
        }
    }

    private func messageButton(_ request: MaintenanceRequest) -> some View {
        Button { onOpenMessages(request) } label: {
            Label(app.mt(MKey.messageContext), systemImage: "message.fill")
                .frame(maxWidth: .infinity)
                .frame(minHeight: 46)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(HPSecondaryButtonStyle())
        .accessibilityIdentifier("maintenance.open-tenancy-messages")
    }
}

private struct MaintenanceEventRow: View {
    @EnvironmentObject private var app: AppModel
    let event: MaintenanceEvent
    let requestDescription: String
    let requestID: String
    let target: TranslationTarget
    @ObservedObject var translations: TranslationCoordinator
    let isLast: Bool
    let downloadState: [String: MaintenanceDetailModel.AttachmentDownloadState]
    let openAttachment: (MaintenanceAttachment) -> Void
    let retryAttachment: (MaintenanceAttachment) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 3) {
                Image(systemName: event.type?.icon ?? "bubble.left.fill")
                    .font(.caption2)
                    .frame(width: 27, height: 27)
                    .background(Color.hpGreenSoft)
                    .foregroundStyle(Color.hpGreenDark)
                    .clipShape(Circle())
                if !isLast { Rectangle().fill(Color.hpLine).frame(width: 1) }
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 6) {
                    Text(event.type.map { app.mt($0.titleKey) } ?? app.mt(MKey.eventComment))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.hpInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Text(MaintenanceDateFormat.dateTime(event.createdAt))
                        .font(.caption2)
                        .foregroundStyle(Color.hpMuted)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(event.actorName?.nilIfEmpty ?? app.mt(MKey.unknownActor))
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
                if TranslationEligibility.canTranslate(event: event, requestDescription: requestDescription) {
                    TranslatableText(
                        translations: translations,
                        resource: TranslationResource(
                            scopeID: requestID,
                            kind: .maintenanceEvent,
                            resourceID: event.id,
                            target: target
                        ),
                        sourceText: event.body,
                        maxWidth: .infinity,
                        accessibilityPrefix: "maintenance.translate-event"
                    ) { displayText in
                        Text(displayText)
                            .font(.subheadline)
                            .foregroundStyle(Color.hpInk)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("maintenance.event-body.\(event.id)")
                    }
                }
                ForEach(event.attachments) { attachment in
                    AttachmentButton(
                        attachment: attachment,
                        state: downloadState[attachment.id],
                        open: { openAttachment(attachment) },
                        retry: { retryAttachment(attachment) }
                    )
                }
            }
            .padding(.bottom, 10)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("maintenance.event.\(event.id)")
    }
}

private struct AttachmentButton: View {
    @EnvironmentObject private var app: AppModel
    let attachment: MaintenanceAttachment
    let state: MaintenanceDetailModel.AttachmentDownloadState?
    let open: () -> Void
    let retry: () -> Void

    private var title: String {
        if attachment.isInvoice { return app.mt(MKey.attachmentInvoice) }
        if attachment.isCompletion { return app.mt(MKey.attachmentCompletion) }
        if attachment.isPDF { return app.mt(MKey.attachmentPDF) }
        return app.mt(MKey.attachmentPhoto)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: open) {
                HStack(spacing: 6) {
                    Image(systemName: attachment.isPDF || attachment.isInvoice ? "doc.fill" : "photo.fill")
                    Text(title)
                        .font(.caption2.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if state?.isLoading == true { ProgressView().controlSize(.mini) }
                }
                .padding(.horizontal, 11)
                .frame(minHeight: 44)
                .background(Color.hpCanvas.opacity(0.72))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Color.hpLine, lineWidth: 1)
                }
            }
            .disabled(state?.isLoading == true)
            .accessibilityIdentifier("maintenance.attachment.\(attachment.id)")
            if state?.failed == true {
                Text(app.mt(MKey.attachmentFailed))
                    .font(.caption2)
                    .foregroundStyle(Color.hpRed)
                    .fixedSize(horizontal: false, vertical: true)
                Button(app.mt(MKey.attachmentRetry), action: retry)
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 44)
                    .foregroundStyle(Color.hpGreenDark)
                    .accessibilityIdentifier("maintenance.attachment.retry.\(attachment.id)")
            }
        }
    }
}

private struct MaintenanceActionSheet: View {
    @EnvironmentObject private var app: AppModel
    let draft: MaintenanceActionDraft
    let isSending: Bool
    let error: String?
    let onConfirm: (String) -> Void
    let onCancel: () -> Void
    @State private var text = ""
    @State private var showValidation = false
    @FocusState private var noteFocused: Bool

    private var needsText: Bool {
        draft.action == .resolve || draft.action == .reopen || draft.action == .cancel
    }
    private var valid: Bool {
        switch draft.action {
        case .resolve:
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .reopen:
            text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 5
        default: true
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 12) {
                        HPServiceIcon(
                            systemName: draft.action == .cancel ? "xmark.circle.fill" : "checkmark.circle.fill",
                            tone: draft.action == .cancel ? .danger : .success,
                            size: 42
                        )
                        Text(title)
                            .font(.title3.bold())
                            .foregroundStyle(Color.hpInk)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 7)
                    }
                    if draft.action == .cancel {
                        Text(app.mt(MKey.cancelHint))
                            .font(.caption)
                            .foregroundStyle(Color.hpMuted)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.hpRedSoft.opacity(0.55))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if needsText {
                        TextField(placeholder, text: $text, axis: .vertical)
                            .lineLimit(draft.action == .cancel ? 2...4 : 4...8)
                            .padding(11)
                            .background(Color.hpCanvas)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.hpLine))
                            .focused($noteFocused)
                            .onChange(of: showValidation) { _, visible in
                                if visible {
                                    Task { @MainActor in noteFocused = true }
                                }
                            }
                            .accessibilityIdentifier("maintenance.action-note")
                        if draft.action == .reopen {
                            Text(app.mt(MKey.reasonHint)).font(.caption2).foregroundStyle(Color.hpMuted)
                        }
                        if showValidation && !valid {
                            Text(app.mt(draft.action == .resolve ? MKey.errorResolution : MKey.errorReopen))
                                .font(.caption)
                                .foregroundStyle(Color.hpRed)
                                .accessibilityIdentifier("maintenance.action-validation")
                        }
                    }
                    if let error {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(Color.hpRed)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("maintenance.action-error")
                    }
                    Button {
                        if valid { onConfirm(text) } else { showValidation = true }
                    } label: {
                        HStack {
                            if isSending { ProgressView().tint(.white) }
                            Text(app.mt(confirmTitle)).frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(
                        draft.action == .cancel
                            ? AnyButtonStyle(MaintenanceDangerButtonStyle())
                            : AnyButtonStyle(HPPrimaryButtonStyle())
                    )
                    .disabled(isSending)
                    .accessibilityIdentifier("maintenance.action-confirm")
                }
                .padding(18)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(app.mt(MKey.cancel), action: onCancel)
                        .disabled(isSending)
                        .accessibilityIdentifier("maintenance.action-cancel")
                }
            }
        }
    }

    private var title: String {
        switch draft.action {
        case .resolve: app.mt(MKey.resolveTitle)
        case .reopen: app.mt(MKey.reopenTitle)
        case .cancel: app.mt(MKey.cancelTitle)
        default: app.mt(MKey.detailTitle)
        }
    }

    private var placeholder: String {
        switch draft.action {
        case .resolve: app.mt(MKey.resolvePlaceholder)
        case .cancel: app.mt(MKey.cancelReasonPlaceholder)
        default: app.mt(MKey.reopenPlaceholder)
        }
    }

    private var confirmTitle: String {
        switch draft.action {
        case .resolve: MKey.resolveConfirm
        case .reopen: MKey.reopenConfirm
        case .cancel: MKey.cancelConfirm
        case .close: MKey.close
        case .acknowledge: MKey.acknowledge
        default: MKey.comment
        }
    }
}

private struct MaintenanceQuickLookView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

enum MaintenanceDateFormat {
    static func dateTime(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "" }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = formatter.date(from: value)
        if date == nil {
            formatter.formatOptions = [.withInternetDateTime]
            date = formatter.date(from: value)
        }
        guard let date else { return "" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct MaintenanceQuietDangerButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.hpRed)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .background(Color.hpPaper)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Color.hpRed.opacity(0.22), lineWidth: 1)
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
    }
}

private struct MaintenanceDangerButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.hpRed)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .background(Color.hpRedSoft)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Color.hpRed.opacity(0.2), lineWidth: 1)
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
    }
}

private struct MaintenanceIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.white)
            .background(Color.hpGreen)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.4)
    }
}

private struct AnyButtonStyle: ButtonStyle {
    private let makeBody: (Configuration) -> AnyView

    init<S: ButtonStyle>(_ style: S) {
        makeBody = { configuration in AnyView(style.makeBody(configuration: configuration)) }
    }

    func makeBody(configuration: Configuration) -> some View {
        makeBody(configuration)
    }
}
