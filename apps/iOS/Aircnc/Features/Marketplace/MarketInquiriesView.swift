import SwiftUI

@MainActor
final class MarketInquiryListModel: ObservableObject {
    @Published var inquiries: [MarketInquiry] = []
    @Published var scope: MarketInquiryScope = .all
    @Published var isLoading = false
    @Published var didLoad = false
    @Published var error: MarketplaceError?

    private let service: (any MarketplaceAPIProviding)?
    init(service: (any MarketplaceAPIProviding)?) { self.service = service }

    func load() async {
        guard !isLoading, let service else {
            if service == nil { error = .configuration }
            didLoad = true
            return
        }
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            inquiries = try await service.listMarketInquiries(scope: scope)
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

struct MarketInquiryListView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model: MarketInquiryListModel
    private let service: (any MarketplaceAPIProviding)?
    private let isSignedIn: Bool
    private let onSignIn: () -> Void

    init(service: (any MarketplaceAPIProviding)?, initialScope: MarketInquiryScope = .all, isSignedIn: Bool, onSignIn: @escaping () -> Void) {
        self.service = service
        self.isSignedIn = isSignedIn
        self.onSignIn = onSignIn
        let listModel = MarketInquiryListModel(service: service)
        listModel.scope = initialScope
        _model = StateObject(wrappedValue: listModel)
    }

    private var zh: Bool { app.language == .zhHans }
    private func t(_ zhText: String, _ en: String) -> String {
        MarketplaceCopy.t(zhText, en, language: app.language)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker(t("咨询范围", "Conversation scope"), selection: $model.scope) {
                    Text(t("全部", "All")).tag(MarketInquiryScope.all)
                    Text(t("我咨询的", "My inquiries")).tag(MarketInquiryScope.mine)
                    Text(t("我收到的", "From applicants")).tag(MarketInquiryScope.landlord)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("market.inquiries.scope")

                if !isSignedIn {
                    HPStatePanel(
                        title: t("登录后查看咨询", "Sign in to view inquiries"),
                        message: t("房源咨询仅对咨询人和该房源管理者可见，不同于申请留言和租后聊天。", "Listing inquiries are private to you and the listing managers. They are separate from application and tenancy messages."),
                        icon: "bubble.left.and.bubble.right",
                        tone: .neutral
                    )
                    Button(t("去登录", "Sign in"), action: onSignIn)
                        .buttonStyle(HPPrimaryButtonStyle())
                        .accessibilityIdentifier("market.inquiries.sign-in")
                } else if model.isLoading && !model.didLoad {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 180)
                } else if let error = model.error {
                    HPStatePanel(title: t("无法读取咨询", "Unable to load inquiries"), message: error.message(isChinese: zh), icon: "exclamationmark.triangle.fill", tone: .warning)
                    Button(t("重试", "Retry")) { Task { await model.load() } }
                        .buttonStyle(HPSecondaryButtonStyle())
                } else if model.inquiries.isEmpty && model.didLoad {
                    HPStatePanel(
                        title: t("还没有咨询", "No inquiries yet"),
                        message: t("打开公开房源并选择“咨询房东”，无需先提交申请。", "Open a published home and choose “Ask the landlord”. No application is required."),
                        icon: "bubble.left",
                        tone: .neutral
                    )
                    .accessibilityIdentifier("market.inquiries.empty")
                } else {
                    ForEach(model.inquiries) { inquiry in
                        NavigationLink(value: MarketplaceRoute.inquiry(inquiry.id)) {
                            inquiryRow(inquiry)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("market.inquiry-row.\(inquiry.id)")
                    }
                }
            }
            .padding(16)
        }
        .background(Color.hpCanvas)
        .navigationTitle(t("房源咨询", "Listing inquiries"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if isSignedIn { await model.load() } }
        .refreshable { if isSignedIn { await model.load() } }
        .onDisappear { if isSignedIn { Task { await model.load() } } }
        .onChange(of: model.scope) { _, _ in
            model.didLoad = false
            Task { await model.load() }
        }
    }

    private func inquiryRow(_ inquiry: MarketInquiry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(inquiry.listingTitle.isEmpty ? t("房源咨询", "Listing inquiry") : inquiry.listingTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.hpInk)
                    .lineLimit(1)
                Spacer()
                if inquiry.unreadCount > 0 {
                    Text("\(inquiry.unreadCount)")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.hpGreen)
                        .clipShape(Capsule())
                        .accessibilityIdentifier("market.inquiry.unread.\(inquiry.id)")
                }
            }
            if let area = inquiry.areaSummary, !area.isEmpty {
                Text(area).font(.caption2).foregroundStyle(Color.hpMuted)
            }
            if let last = inquiry.lastMessageBody, !last.isEmpty {
                Text(last).font(.caption).foregroundStyle(Color.hpMuted).lineLimit(2)
            }
            HStack {
                Text(statusText(inquiry.status))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(inquiry.isClosed ? Color.hpMuted : Color.hpGreen)
                Spacer()
                Text(inquiry.isLandlord ? t("房东视角", "Landlord") : t("咨询人视角", "Applicant"))
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hpCard()
    }

    private func statusText(_ status: MarketInquiryStatus) -> String {
        switch status {
        case .waitingLandlord: t("等待房东回复", "Waiting for landlord")
        case .waitingApplicant: t("等待咨询人回复", "Waiting for applicant")
        case .closed: t("已关闭", "Closed")
        }
    }
}

@MainActor
final class MarketInquiryConversationModel: ObservableObject {
    @Published var inquiry: MarketInquiry?
    @Published var messages: [MarketInquiryMessage] = []
    @Published var draft = ""
    @Published var isLoading = false
    @Published var isSending = false
    @Published var isClosing = false
    @Published var error: MarketplaceError?
    @Published var actionError: MarketplaceError?

    let messageGuard = MarketplaceSubmissionGuard()
    private let service: (any MarketplaceAPIProviding)?
    private let listingID: String?
    private var inquiryID: String?

    init(inquiryID: String, service: (any MarketplaceAPIProviding)?) {
        self.inquiryID = inquiryID
        self.listingID = nil
        self.service = service
    }

    init(listingID: String, service: (any MarketplaceAPIProviding)?) {
        self.inquiryID = nil
        self.listingID = listingID
        self.service = service
    }

    var isClosed: Bool { inquiry?.isClosed == true }
    var isStarting: Bool { inquiryID == nil }

    func load() async {
        guard !isLoading, let service else {
            if service == nil { error = .configuration }
            return
        }
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            if inquiryID == nil, let listingID {
                let mine = try await service.listMarketInquiries(scope: .mine)
                inquiry = mine.first(where: { $0.listingID.lowercased() == listingID.lowercased() })
                inquiryID = inquiry?.id
            }
            guard let inquiryID else { return }
            let loaded = try await service.getMarketInquiry(id: inquiryID)
            inquiry = loaded
            messages = try await service.listMarketInquiryMessages(inquiryID: inquiryID)
            try? await service.markMarketInquiryRead(id: inquiryID)
            inquiry?.unreadCount = 0
        } catch let error as MarketplaceError {
            self.error = error
        } catch {
            self.error = MarketplaceError(error)
        }
    }

    func send(reopen: Bool = false) async {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSending, let service,
              let key = listingID ?? inquiryID,
              let clientID = await messageGuard.begin(key: "inquiry:\(key)") else { return }
        guard trimmed.count <= 4_000 else {
            actionError = .invalidMessage
            return
        }
        isSending = true
        actionError = nil
        defer { isSending = false }
        do {
            if let inquiryID {
                let sent = try await service.sendMarketInquiryMessage(
                    inquiryID: inquiryID, body: trimmed, clientMessageID: clientID, reopen: reopen
                )
                if let status = sent.inquiryStatus { inquiry?.status = status }
                if !messages.contains(where: { $0.id == sent.id }) {
                    messages.append(sent)
                }
                try? await service.markMarketInquiryRead(id: inquiryID)
            } else if let listingID {
                let started = try await service.startMarketInquiry(
                    listingID: listingID, body: trimmed, clientMessageID: clientID
                )
                inquiry = started
                inquiryID = started.id
                messages = (try? await service.listMarketInquiryMessages(inquiryID: started.id)) ?? []
                try? await service.markMarketInquiryRead(id: started.id)
            }
            draft = ""
            await messageGuard.reset(key: "inquiry:\(key)")
        } catch let error as MarketplaceError {
            actionError = error
            await messageGuard.end(key: "inquiry:\(key)")
        } catch {
            actionError = MarketplaceError(error)
            await messageGuard.end(key: "inquiry:\(key)")
        }
    }

    func close() async {
        guard let inquiryID, let service, !isClosing else { return }
        isClosing = true
        actionError = nil
        defer { isClosing = false }
        do {
            inquiry = try await service.closeMarketInquiry(id: inquiryID)
        } catch let error as MarketplaceError {
            actionError = error
        } catch {
            actionError = MarketplaceError(error)
        }
    }
}

struct MarketInquiryConversationView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model: MarketInquiryConversationModel

    init(inquiryID: String, service: (any MarketplaceAPIProviding)?) {
        _model = StateObject(wrappedValue: MarketInquiryConversationModel(inquiryID: inquiryID, service: service))
    }

    init(listingID: String, service: (any MarketplaceAPIProviding)?) {
        _model = StateObject(wrappedValue: MarketInquiryConversationModel(listingID: listingID, service: service))
    }

    private var zh: Bool { app.language == .zhHans }
    private func t(_ zhText: String, _ en: String) -> String {
        MarketplaceCopy.t(zhText, en, language: app.language)
    }

    var body: some View {
        VStack(spacing: 0) {
            privacyBanner
            if model.isLoading && model.inquiry == nil && !model.isStarting {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = model.error {
                HPStatePanel(title: t("无法打开咨询", "Unable to open inquiry"), message: error.message(isChinese: zh), icon: "exclamationmark.triangle.fill", tone: .warning)
                    .padding(16)
                Spacer()
            } else {
                messageList
                composer
            }
        }
        .background(Color.hpCanvas)
        .navigationTitle(model.inquiry?.listingTitle ?? t("房源咨询", "Listing inquiry"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .toolbar {
            if let inquiry = model.inquiry, !inquiry.isClosed {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("关闭", "Close")) { Task { await model.close() } }
                        .disabled(model.isClosing)
                        .accessibilityIdentifier("market.inquiry.close")
                }
            }
        }
    }

    private var privacyBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.shield").foregroundStyle(Color.hpGreen)
            Text(t("仅沟通公开房源。咨询不会创建租约，也不会开放门牌、申请答案或维修权限。", "Ask about this public home only. An inquiry creates no tenancy and grants no address, application-answer or maintenance access."))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.hpPaper)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var messageList: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if model.isStarting && model.messages.isEmpty {
                    HPStatePanel(
                        title: t("先发送一条咨询", "Start with a question"),
                        message: t("无需提交申请。可询问入住时间、租期或公开房源信息；请勿发送电话、邮箱或详细门牌。", "No application is needed. Ask about availability, lease terms or public listing details. Please do not share contact details or a street address."),
                        icon: "bubble.left.and.text.bubble.right",
                        tone: .neutral
                    )
                    .padding(.top, 18)
                }
                ForEach(model.messages) { message in
                    HStack {
                        if message.mine { Spacer(minLength: 42) }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(message.mine ? t("我", "You") : (message.senderRole == "landlord" ? t("房东", "Landlord") : t("咨询人", "Applicant")))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.hpMuted)
                            Text(message.body)
                                .font(.caption)
                                .foregroundStyle(message.mine ? .white : Color.hpInk)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(MarketplaceDates.shortDate(message.createdAt, isChinese: zh))
                                .font(.caption2)
                                .foregroundStyle(message.mine ? .white.opacity(0.72) : Color.hpMuted)
                        }
                        .padding(11)
                        .background(message.mine ? Color.hpGreen : Color.hpPaper)
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                        .overlay {
                            if !message.mine {
                                RoundedRectangle(cornerRadius: 13).stroke(Color.hpLine)
                            }
                        }
                        .accessibilityIdentifier("market.inquiry.message.\(message.id)")
                        if !message.mine { Spacer(minLength: 42) }
                    }
                }
                if let actionError = model.actionError {
                    Text(actionError.message(isChinese: zh))
                        .font(.caption)
                        .foregroundStyle(Color.hpRed)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("market.inquiry.error")
                }
            }
            .padding(16)
        }
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if model.isClosed {
                Text(t("咨询已关闭。输入内容并重新打开后发送。", "This inquiry is closed. Write a message and reopen it to send."))
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(alignment: .bottom, spacing: 10) {
                TextField(
                    model.isClosed
                        ? t("重新打开并留言…", "Reopen with a message…")
                        : t("输入咨询内容（1–4000 字）", "Write a message (1–4000 chars)"),
                    text: $model.draft,
                    axis: .vertical
                )
                .lineLimit(1...5)
                .padding(10)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.hpLine))
                .accessibilityIdentifier("market.inquiry.input")

                Button {
                    Task { await model.send(reopen: model.isClosed) }
                } label: {
                    if model.isSending {
                        ProgressView()
                    } else {
                        Image(systemName: model.isClosed ? "arrow.uturn.forward.circle.fill" : "paperplane.fill")
                            .font(.title3)
                    }
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .disabled(model.isSending || model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(Text(model.isClosed ? t("重新打开并发送", "Reopen and send") : t("发送咨询", "Send inquiry")))
                .accessibilityIdentifier(model.isClosed ? "market.inquiry.reopen-send" : "market.inquiry.send")
            }
        }
        .padding(12)
        .background(Color.hpPaper)
        .overlay(alignment: .top) { Divider() }
    }
}
