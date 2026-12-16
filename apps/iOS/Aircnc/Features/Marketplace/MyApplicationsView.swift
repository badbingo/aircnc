import SwiftUI

@MainActor
final class MyApplicationsModel: ObservableObject {
    @Published var applications: [MarketplaceApplication] = []
    @Published var isLoading = false
    @Published var error: MarketplaceError?
    @Published var didLoad = false

    private let service: (any MarketplaceAPIProviding)?
    init(service: (any MarketplaceAPIProviding)?) { self.service = service }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        guard let service else { error = .configuration; didLoad = true; return }
        do {
            applications = try await service.listMyApplications()
            didLoad = true
        } catch let error as MarketplaceError {
            self.error = error
            didLoad = true
        } catch {
            self.error = MarketplaceError(error)
            didLoad = true
        }
    }
}

struct MyApplicationsView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model: MyApplicationsModel
    private let service: (any MarketplaceAPIProviding)?
    private let isSignedIn: Bool
    private let onSignIn: () -> Void

    init(service: (any MarketplaceAPIProviding)?, isSignedIn: Bool, onSignIn: @escaping () -> Void) {
        self.service = service
        self.isSignedIn = isSignedIn
        self.onSignIn = onSignIn
        _model = StateObject(wrappedValue: MyApplicationsModel(service: service))
    }

    private var zh: Bool { app.language == .zhHans }
    private func t(_ zhText: String, _ en: String) -> String {
        MarketplaceCopy.t(zhText, en, language: app.language)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !isSignedIn {
                    HPStatePanel(title: t("登录后查看申请", "Sign in to view applications"), message: t("申请状态、房东留言和撤回操作仅对申请人可见。", "Application status, landlord messages and withdrawal are private to the applicant."), icon: "lock.fill")
                    Button(t("去登录", "Sign in"), action: onSignIn)
                        .buttonStyle(HPPrimaryButtonStyle())
                        .accessibilityIdentifier("market.my-applications.sign-in")
                } else if model.isLoading && !model.didLoad {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 180)
                } else if let error = model.error {
                    HPStatePanel(title: t("无法读取申请", "Unable to load applications"), message: error.message(isChinese: zh), icon: "exclamationmark.triangle.fill", tone: .warning)
                    Button(t("重试", "Retry")) { Task { await model.load() } }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .accessibilityIdentifier("market.my-applications.retry")
                } else if model.applications.isEmpty && model.didLoad {
                    HPStatePanel(title: t("还没有申请", "No applications yet"), message: t("在公开市场打开一个已发布房源，即可查看申请表。", "Open a published home in the marketplace to view its application form."), icon: "doc.text", tone: .neutral)
                        .accessibilityIdentifier("market.my-applications.empty")
                } else {
                    ForEach(model.applications) { application in
                        NavigationLink(value: MarketplaceRoute.application(application.id)) {
                            VStack(alignment: .leading, spacing: 9) {
                                HStack {
                                    HPBadge(
                                        text: MarketplaceFormat.status(application.status, isChinese: zh),
                                        tone: statusTone(application.status)
                                    )
                                    Spacer()
                                    Text(MarketplaceDates.shortDate(application.submittedAt, isChinese: zh))
                                        .font(.caption2)
                                        .foregroundStyle(Color.hpMuted)
                                }
                                Text(t("房源申请", "Listing application"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.hpInk)
                                Text(String(application.listingID.prefix(8)).uppercased())
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(Color.hpMuted)
                                Text(t("查看答案、留言与可执行操作", "View answers, messages and available actions"))
                                    .font(.caption)
                                    .foregroundStyle(Color.hpMuted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .hpCard()
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("market.application-row.\(application.id)")
                    }
                }
            }
            .padding(16)
        }
        .background(Color.hpCanvas)
        .navigationTitle(t("我的申请", "My applications"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if isSignedIn { await model.load() } }
        .refreshable { if isSignedIn { await model.load() } }
    }

    private func statusTone(_ status: MarketplaceApplicationStatus) -> HPBadgeTone {
        switch status {
        case .shortlisted, .accepted: .success
        case .rejected: .danger
        case .withdrawn: .neutral
        case .reviewing: .info
        default: .warning
        }
    }
}

@MainActor
final class ApplicationDetailModel: ObservableObject {
    @Published var application: MarketplaceApplication?
    @Published var messages: [MarketplaceApplicationMessage] = []
    @Published var messageText = ""
    @Published var isLoading = false
    @Published var isSending = false
    @Published var isTransitioning = false
    @Published var error: MarketplaceError?
    @Published var actionError: MarketplaceError?
    @Published var didWithdraw = false

    let messageGuard = MarketplaceSubmissionGuard()
    private let service: (any MarketplaceAPIProviding)?
    private let applicationID: String

    init(applicationID: String, service: (any MarketplaceAPIProviding)?) {
        self.applicationID = applicationID
        self.service = service
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        guard let service else { error = .configuration; return }
        do {
            guard let application = try await service.getApplication(id: applicationID) else {
                throw MarketplaceError.notFound
            }
            self.application = application
            messages = try await service.listMessages(applicationID: applicationID)
        } catch let error as MarketplaceError {
            self.error = error
        } catch {
            self.error = MarketplaceError(error)
        }
    }

    func withdraw() async {
        guard let application, !isTransitioning else { return }
        isTransitioning = true
        actionError = nil
        defer { isTransitioning = false }
        do {
            self.application = try await service?.transitionApplication(id: application.id, to: .withdrawn)
            didWithdraw = true
        } catch let error as MarketplaceError {
            actionError = error
        } catch {
            actionError = MarketplaceError(error)
        }
    }

    func send() async {
        let trimmed = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSending,
              let key = application?.id,
              let id = await messageGuard.begin(key: "message:\(key)") else { return }
        isSending = true
        actionError = nil
        defer { isSending = false }
        do {
            if let message = try await service?.sendMessage(applicationID: key, body: trimmed, clientMessageID: id) {
                messages.append(message)
                messageText = ""
            }
            await messageGuard.end(key: "message:\(key)")
        } catch let error as MarketplaceError {
            actionError = error
            await messageGuard.end(key: "message:\(key)")
        } catch {
            actionError = MarketplaceError(error)
            await messageGuard.end(key: "message:\(key)")
        }
    }
}

struct MarketplaceApplicationDetailView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model: ApplicationDetailModel
    @State private var confirmWithdraw = false
    private let service: (any MarketplaceAPIProviding)?

    init(applicationID: String, service: (any MarketplaceAPIProviding)?) {
        self.service = service
        _model = StateObject(wrappedValue: ApplicationDetailModel(applicationID: applicationID, service: service))
    }

    private var zh: Bool { app.language == .zhHans }
    private func t(_ zhText: String, _ en: String) -> String {
        MarketplaceCopy.t(zhText, en, language: app.language)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if model.isLoading && model.application == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 180)
                } else if let error = model.error {
                    HPStatePanel(title: t("无法打开申请", "Unable to open application"), message: error.message(isChinese: zh), icon: "exclamationmark.triangle.fill", tone: .danger)
                    Button(t("重试", "Retry")) { Task { await model.load() } }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .accessibilityIdentifier("market.application-detail.retry")
                } else if let application = model.application {
                    statusCard(application)
                    answersCard(application)
                    messagesCard(application)
                }
            }
            .padding(16)
        }
        .background(Color.hpCanvas)
        .navigationTitle(t("申请详情", "Application"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .refreshable { await model.load() }
        .confirmationDialog(t("确认撤回申请？", "Withdraw this application?"), isPresented: $confirmWithdraw) {
            Button(t("撤回申请", "Withdraw application"), role: .destructive) {
                Task { await model.withdraw() }
            }
            .accessibilityIdentifier("market.application-detail.confirm-withdraw")
            Button(t("取消", "Cancel"), role: .cancel) {}
                .accessibilityIdentifier("market.application-detail.cancel-withdraw")
        } message: {
            Text(t("房东尚未开始评估时可撤回；撤回后不能继续留言。", "Available before landlord evaluation. Messaging closes after withdrawal."))
        }
    }

    private func statusCard(_ application: MarketplaceApplication) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HPBadge(text: MarketplaceFormat.status(application.status, isChinese: zh), tone: .info)
                Spacer()
                Text(MarketplaceDates.shortDate(application.submittedAt, isChinese: zh))
                    .font(.caption2).foregroundStyle(Color.hpMuted)
            }
            if let last = application.lastStatusAt {
                Text(t("最近状态更新：\(MarketplaceDates.shortDate(last, isChinese: zh))", "Last status update: \(MarketplaceDates.shortDate(last, isChinese: zh))"))
                    .font(.caption).foregroundStyle(Color.hpMuted)
            }
            if application.status.canWithdraw {
                Button {
                    confirmWithdraw = true
                } label: {
                    Text(model.isTransitioning ? t("处理中…", "Updating…") : t("撤回申请", "Withdraw application"))
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .disabled(model.isTransitioning)
                .accessibilityIdentifier("market.application-detail.withdraw")
            }
            if model.didWithdraw {
                Text(t("申请已撤回，未接受的邀请和出租要约已失效；已接受的要约及租约记录不受影响。", "Your application was withdrawn. Unused invitations and rental offers are now invalid; accepted offers and tenancy records were not changed."))
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                    .accessibilityIdentifier("market.application-detail.withdraw-notice")
            }
            if let error = model.actionError {
                Text(error.message(isChinese: zh)).font(.caption).foregroundStyle(Color.hpRed)
            }
        }
        .hpCard()
    }

    private func answersCard(_ application: MarketplaceApplication) -> some View {
        let fields = application.formSnapshot?.fields ?? []
        return VStack(alignment: .leading, spacing: 10) {
            Text(t("我提交的答案", "My answers")).font(.headline)
            if fields.isEmpty {
                ForEach(application.answers.keys.sorted(), id: \.self) { key in
                    answerRow(key, application.answers[key]?.displayText)
                }
            } else {
                ForEach(fields) { field in
                    answerRow(field.label, application.answers[field.key]?.displayText)
                }
            }
        }
        .hpCard()
    }

    private func answerRow(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2).foregroundStyle(Color.hpMuted)
            Text(value?.isEmpty == false ? value! : "—")
                .font(.caption)
                .foregroundStyle(Color.hpInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func messagesCard(_ application: MarketplaceApplication) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("与房东沟通", "Messages with landlord")).font(.headline)
            if model.messages.isEmpty {
                Text(t("还没有留言。仅申请双方可见。", "No messages yet. Only the applicant and landlord can read them."))
                    .font(.caption).foregroundStyle(Color.hpMuted)
            } else {
                ForEach(model.messages) { message in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(message.body).font(.caption).foregroundStyle(Color.hpInk)
                        Text(MarketplaceDates.shortDate(message.createdAt, isChinese: zh))
                            .font(.caption2).foregroundStyle(Color.hpMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color.hpCanvas)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .accessibilityIdentifier("market.message.\(message.id)")
                }
            }
            if application.status.canMessage {
                TextField(t("给房东留言（1–4000 字）", "Message the landlord (1–4000 chars)"), text: $model.messageText, axis: .vertical)
                    .lineLimit(2...5)
                    .padding(10)
                    .background(Color.hpPaper)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hpLine))
                    .accessibilityIdentifier("market.application-detail.message-input")
                Button {
                    Task { await model.send() }
                } label: {
                    Text(model.isSending ? t("发送中…", "Sending…") : t("发送留言", "Send message"))
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .disabled(model.isSending || model.messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("market.application-detail.send-message")
            } else {
                Text(t("申请已结束，留言已关闭。", "Messaging is closed for this application."))
                    .font(.caption).foregroundStyle(Color.hpMuted)
            }
        }
        .hpCard()
    }
}
