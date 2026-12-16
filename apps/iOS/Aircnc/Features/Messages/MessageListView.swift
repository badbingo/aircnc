import SwiftUI
import Combine

struct MessageListView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var listModel: MessageListModel
    @StateObject private var chatModel: ChatModel
    @State private var path: [String] = []
    @State private var didCompleteInitialLoad = false

    private let onDone: (() -> Void)?
    private let propertyID: String?
    private let unitID: String?
    private let initialTenancyID: String?
    private let initialMessageID: String?

    init(
        propertyID: String? = nil,
        unitID: String?,
        service: MessagesDataServicing,
        realtime: MessagesRealtimeServicing? = nil,
        currentUserID: String,
        tokenProvider: @escaping () async throws -> String,
        translationService: TranslationDataServicing? = nil,
        initialTenancyID: String? = nil,
        initialMessageID: String? = nil,
        onDone: (() -> Void)? = nil
    ) {
        self.propertyID = propertyID?.nilIfEmpty
        self.unitID = unitID?.nilIfEmpty
        self.initialTenancyID = initialTenancyID?.nilIfEmpty
        self.initialMessageID = initialMessageID
        _listModel = StateObject(wrappedValue: MessageListModel(
            propertyID: propertyID,
            unitID: unitID,
            tenancyID: initialTenancyID,
            service: service,
            tokenProvider: tokenProvider
        ))
        let chat = ChatModel(
            currentUserID: currentUserID,
            service: service,
            realtime: realtime,
            translationService: translationService,
            tokenProvider: tokenProvider
        )
        _chatModel = StateObject(wrappedValue: chat)
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(alignment: .leading, spacing: 12) {
                subtitle
                searchField

                if listModel.isLoading && !listModel.hasLoadedOnce {
                    ProgressView(app.text(.commonLoading))
                        .frame(maxWidth: .infinity, minHeight: 140)
                }

                if let error = listModel.error {
                    refreshError(error)
                }

                if !listModel.scopedConversations.isEmpty {
                    conversationList
                } else if !listModel.isLoading && listModel.error == nil {
                    emptyState
                }
            }
            .padding(18)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity, alignment: .center)
            .background(Color.hpCanvas)
            .navigationTitle(app.text(.messagesTitle))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if let onDone {
                        Button(app.text(.commonDone)) { onDone() }
                            .accessibilityIdentifier("messages.done")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await listModel.refreshPreservingRows() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel(Text(app.text(.commonRefresh)))
                    .accessibilityIdentifier("messages.refresh")
                }
            }
            .navigationDestination(for: String.self) { tenancyID in
                if let conversation = listModel.scopedConversations.first(where: { $0.id == tenancyID }) {
                    ChatView(model: chatModel, conversation: conversation)
                        .environmentObject(app)
                }
            }
        }
        .task {
            chatModel.onMessagesRead = { tenancyID, seq in
                Task { @MainActor in app.messageCenter?.markRead(tenancyID: tenancyID, seq: seq) }
            }
            guard !didCompleteInitialLoad else { return }
            await listModel.load()
            chatModel.sync(conversations: listModel.scopedConversations)
            didCompleteInitialLoad = true
            if let initialTenancyID,
               let conversation = listModel.scopedConversations.first(where: {
                   $0.id == initialTenancyID
               }) {
                await chatModel.open(conversation)
                if let initialMessageID {
                    await chatModel.revealMessage(initialMessageID)
                }
                path = [conversation.id]
            }
        }
        .onChange(of: listModel.conversations) { _, _ in
            chatModel.sync(conversations: listModel.scopedConversations)
        }
        .onReceive(
            app.messageCenter?.$conversations.eraseToAnyPublisher()
            ?? Empty<[MessageConversation], Never>().eraseToAnyPublisher()
        ) { rows in
            // The global center can publish its initial empty snapshot before
            // its first refresh. Never let that erase a completed local load.
            guard didCompleteInitialLoad || !rows.isEmpty else { return }
            listModel.applyGlobalConversations(rows.filter { row in
                row.belongs(toPropertyID: propertyID, unitID: unitID)
                    && (initialTenancyID == nil || row.id == initialTenancyID)
            })
        }
        .onChange(of: chatModel.currentTenancyID) { _, tenancyID in
            app.messageCenter?.setActiveTenancy(tenancyID)
        }
        .onDisappear {
            app.messageCenter?.setActiveTenancy(nil)
        }
        .onAppear {
            app.messageCenter?.setActiveTenancy(chatModel.currentTenancyID)
            guard didCompleteInitialLoad else { return }
            Task { await listModel.refreshPreservingRows() }
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            guard oldPhase != .active, newPhase == .active, didCompleteInitialLoad else { return }
            Task { await listModel.refreshPreservingRows() }
        }
        .refreshable { await listModel.refreshPreservingRows() }
    }

    private var subtitle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(app.text(.messagesTitle))
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
            Text(app.text(.messagesSubtitle))
                .font(.caption)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.hpMuted)
            TextField(app.text(.messagesSearch), text: $listModel.searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("messages.search-field")
            if !listModel.searchText.isEmpty {
                Button {
                    listModel.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .foregroundStyle(Color.hpMuted)
                .accessibilityLabel(Text(app.text(.commonCancel)))
                .accessibilityIdentifier("messages.clear-search")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.hpLine))
    }

    private var conversationList: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(listModel.filteredConversations) { conversation in
                    Button {
                        chatModel.saveDraft()
                        Task { await chatModel.open(conversation) }
                        path.append(conversation.id)
                    } label: {
                        ConversationRow(conversation: conversation)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("messages.conversation.\(conversation.id)")
                }
            }
            .padding(.bottom, 20)
        }
    }

    private var emptyState: some View {
        HPStatePanel(
            title: app.text(.messagesEmptyTitle),
            message: app.text(.messagesEmptyBody),
            icon: "message.fill",
            tone: .neutral
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("messages.empty")
    }

    private func refreshError(_ error: MessageServiceError) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(app.text(.messagesRefreshError), systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(Color.hpAmber)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("messages.list-error")
            Button(app.text(.commonRetry)) {
                Task { await listModel.load() }
            }
            .font(.caption.weight(.semibold))
            .accessibilityIdentifier("messages.list-retry")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ConversationRow: View {
    @EnvironmentObject private var app: AppModel
    let conversation: MessageConversation

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: conversation.isLandlord ? "building.2.fill" : "key.fill")
                .font(.subheadline)
                .frame(width: 40, height: 40)
                .background(conversation.isLandlord ? Color.hpBlueSoft : Color.hpGreenSoft)
                .foregroundStyle(conversation.isLandlord ? Color.hpBlue : Color.hpGreen)
                .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(conversation.scopeDisplayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.hpInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if conversation.unreadCount > 0 {
                        Text("\(conversation.unreadCount)")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .frame(minHeight: 20)
                            .background(Color.hpGreen)
                            .clipShape(Capsule())
                            .accessibilityLabel(Text(app.text(.messagesUnread)
                                .replacingOccurrences(of: "{count}", with: "\(conversation.unreadCount)")))
                            .accessibilityIdentifier("messages.unread.\(conversation.id)")
                    }
                }
                Text(conversation.property.name)
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                lastMessagePreview
                    .font(.caption)
                    .foregroundStyle(conversation.unreadCount > 0 ? Color.hpInk : Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(3)
                if !conversation.isActive {
                    Text(app.text(.messagesEndedReadonly))
                        .font(.caption2)
                        .foregroundStyle(Color.hpAmber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.hpLine))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var lastMessagePreview: some View {
        if let message = conversation.lastMessage, !message.isSystem, !message.body.isEmpty {
            Text(message.body)
        } else if let key = MessageCopy.lastMessageKey(conversation.lastMessage) {
            Text(app.text(key))
        } else {
            Text(app.text(.messagesEmptyThreadTitle))
        }
    }
}
