import SwiftUI
import PhotosUI
import QuickLook
import UIKit

struct ChatView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var model: ChatModel
    let conversation: MessageConversation

    @State private var photoItem: PhotosPickerItem?
    @State private var previewImage: MessageImagePreview?
    @State private var didAppear = false
    @FocusState private var composerFocused: Bool

    private var state: ChatThreadState { model.currentState }

    var body: some View {
        VStack(spacing: 0) {
            contextHeader
            legalNote

            if state.refreshFailed {
                HStack(spacing: 8) {
                    Label(app.text(.messagesRefreshError), systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                        .font(.caption2)
                        .foregroundStyle(Color.hpAmber)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(app.text(.messagesRetry)) {
                        Task { await model.refreshPreservingContent() }
                    }
                    .font(.caption2.weight(.semibold))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .accessibilityIdentifier("messages.thread-refresh-error")
            }

            if let error = state.loadError, state.messages.isEmpty {
                Spacer()
                HPStatePanel(
                    title: app.text(.galleryErrorTitle),
                    message: app.text(.messagesRefreshError),
                    icon: "exclamationmark.triangle.fill",
                    tone: .danger
                )
                .padding(18)
                .accessibilityIdentifier("messages.thread-error")
                Button(app.text(.commonRetry)) {
                    Task { await model.retryInitialLoad() }
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier("messages.thread-retry")
                Spacer()
            } else {
                messageScroll
            }

            if state.failedImageIDs.isEmpty == false {
                Text(app.text(.messagesImageUnavailable))
                    .font(.caption2)
                    .foregroundStyle(Color.hpRed)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .accessibilityIdentifier("messages.image-unavailable")
            }

            composer
        }
        .background(Color.hpCanvas)
        .navigationTitle(conversation.scopeDisplayName)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard !didAppear else { return }
            didAppear = true
            await model.open(conversation)
        }
        .onAppear {
            model.setChatVisible(true)
            guard didAppear else { return }
            Task { await model.open(conversation) }
        }
        .onDisappear {
            model.setChatVisible(false)
            model.saveDraft()
            model.cleanupTemporaryFiles(tenancyID: conversation.id)
            previewImage = nil
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            if newPhase == .active {
                model.setChatVisible(true)
                guard oldPhase != .active, didAppear else { return }
                Task { await model.handleSceneActive() }
            } else {
                model.setChatVisible(false)
            }
        }
        .refreshable { await model.refreshPreservingContent() }
        .onChange(of: app.language) { _, _ in model.languageDidChange() }
        .sheet(item: $previewImage, onDismiss: { previewImage = nil }) { preview in
            MessageImageQuickLook(url: preview.url)
        }
        .accessibilityElement(children: .contain)
    }

    private var contextHeader: some View {
        HStack(spacing: 9) {
            Image(systemName: conversation.isLandlord ? "building.2.fill" : "key.fill")
                .foregroundStyle(Color.hpGreen)
            VStack(alignment: .leading, spacing: 2) {
                Text(conversation.property.name)
                    .font(.caption.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(app.text(conversation.isLandlord ? .messagesLandlord : .messagesTenant))
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
            }
            Spacer()
            if state.lastReadSeq > 0 {
                Label(app.text(.messagesRead), systemImage: "checkmark.circle")
                    .font(.caption2)
                    .foregroundStyle(Color.hpGreen)
                    .accessibilityIdentifier("messages.read-receipt")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(Color.hpPaper)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("messages.chat.\(conversation.id)")
    }

    private var legalNote: some View {
        Text(app.text(model.canSend ? .messagesLegalNote : .messagesEndedReadonly))
            .font(.caption2)
            .foregroundStyle(model.canSend ? Color.hpMuted : Color.hpAmber)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
    }

    private var messageScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if state.hasMore {
                        Button {
                            Task { await model.loadEarlier() }
                        } label: {
                            Text(app.text(state.isLoadingEarlier ? .messagesLoadingEarlier : .messagesLoadEarlier))
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 38)
                        }
                        .foregroundStyle(Color.hpGreen)
                        .disabled(state.isLoadingEarlier)
                        .accessibilityIdentifier("messages.load-earlier")
                    }

                    if state.isLoading && state.messages.isEmpty {
                        ProgressView(app.text(.commonLoading))
                            .frame(maxWidth: .infinity, minHeight: 120)
                    } else if state.messages.isEmpty && state.pending.isEmpty {
                        HPStatePanel(
                            title: app.text(.messagesEmptyThreadTitle),
                            message: app.text(.messagesEmptyThreadBody),
                            icon: "bubble.left.and.bubble.right.fill",
                            tone: .neutral
                        )
                        .padding(.top, 24)
                        .accessibilityIdentifier("messages.thread-empty")
                    }

                    ForEach(state.messages) { message in
                        if message.isSystem {
                            Text(app.text(MessageCopy.systemKey(eventCode: message.eventCode)))
                                .font(.caption2)
                                .foregroundStyle(Color.hpMuted)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(Text(app.text(MessageCopy.systemKey(eventCode: message.eventCode))))
                                .accessibilityIdentifier("messages.system.\(message.id)")
                        } else {
                            MessageBubble(
                                message: message,
                                own: model.isOwn(message),
                                target: app.language.translationTarget,
                                translations: model.translations,
                                receipt: model.isOwn(message) ? message.receipt : nil,
                                senderName: message.senderName,
                                highlightedMessageID: model.highlightedMessageID,
                                imageURL: message.attachment.flatMap { state.images[$0.id] },
                                isLoadingImage: message.attachment.map { state.loadingImageIDs.contains($0.id) } ?? false,
                                imageFailed: message.attachment.map { state.failedImageIDs.contains($0.id) } ?? false,
                                onOpenImage: {
                                    guard let attachment = message.attachment else { return }
                                    if let url = state.images[attachment.id] {
                                        previewImage = MessageImagePreview(url: url)
                                    } else {
                                        Task { await model.loadImage(attachmentID: attachment.id) }
                                    }
                                }
                            )
                            .id(message.id)
                            .background(model.highlightedMessageID == message.id
                                ? Color.hpGreenSoft.opacity(0.7)
                                : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .accessibilityElement(children: .contain)
                        }
                    }

                    ForEach(state.pending) { item in
                        PendingMessageBubble(item: item) {
                            Task { await model.retry(clientMessageID: item.clientMessageId) }
                        }
                        .id(item.id)
                    }

                    Color.clear.frame(height: 1).id("messages.bottom")
                        .onAppear { model.setBottomVisible(true) }
                        .onDisappear { model.setBottomVisible(false) }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .onChange(of: model.highlightedMessageID) { _, target in
                guard let target else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(target, anchor: .center) }
            }
            .onChange(of: state.messages.count) { _, count in
                guard count > 0 else { return }
                if let target = model.highlightedMessageID, state.messages.contains(where: { $0.id == target }) {
                    proxy.scrollTo(target, anchor: .center)
                } else {
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("messages.bottom", anchor: .bottom) }
                }
            }
            .onChange(of: state.pending.count) { _, count in
                guard count > 0 else { return }
                proxy.scrollTo("messages.bottom", anchor: .bottom)
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let image = model.selectedImage {
                HStack(spacing: 9) {
                    if let image = UIImage(data: image.data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    Text(app.text(.messagesAttachment))
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button(app.text(.messagesRemoveImage)) { model.removeSelectedImage() }
                        .font(.caption2.weight(.semibold))
                        .accessibilityIdentifier("messages.remove-selected-image")
                }
                .padding(8)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: 11))
            }

            if state.invalidImage {
                Text(app.text(.messagesInvalidImage))
                    .font(.caption2)
                    .foregroundStyle(Color.hpRed)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("messages.invalid-image")
            }

            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.title3)
                        .frame(width: 38, height: 38)
                }
                .foregroundStyle(model.canSend ? Color.hpGreen : Color.hpSubtle)
                .disabled(!model.canSend || state.isSending)
                .accessibilityLabel(Text(app.text(.messagesAddImage)))
                .accessibilityIdentifier("messages.add-image")
                .onChange(of: photoItem) { _, item in
                    guard let item else { return }
                    Task {
                        if let data = try? await item.loadTransferable(type: Data.self) {
                            _ = model.chooseImage(data: data)
                        } else {
                            _ = model.chooseImage(data: Data())
                        }
                        photoItem = nil
                    }
                }

                TextField(app.text(.messagesPlaceholder), text: $model.draft, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($composerFocused)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(Color.hpPaper)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.hpLine))
                    .disabled(!model.canSend)
                    .accessibilityIdentifier("messages.composer")

                Button {
                    Task { await model.submit() }
                } label: {
                    Group {
                        if state.isSending {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 16, weight: .bold))
                        }
                    }
                    .frame(width: 38, height: 38)
                    .background(model.canSubmit ? Color.hpGreen : Color.hpLine)
                    .foregroundStyle(.white)
                    .clipShape(Circle())
                    .shadow(color: model.canSubmit ? Color.hpGreen.opacity(0.18) : .clear, radius: 5, y: 2)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!model.canSubmit)
                .accessibilityLabel(Text(app.text(.messagesSend)))
                .accessibilityIdentifier("messages.send")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
        .accessibilityElement(children: .contain)
    }
}

private struct MessageBubble: View {
    @EnvironmentObject private var app: AppModel
    let message: ChatMessage
    let own: Bool
    let target: TranslationTarget
    @ObservedObject var translations: TranslationCoordinator
    let receipt: MessageReceiptSummary?
    let senderName: String?
    let highlightedMessageID: String?
    let imageURL: URL?
    let isLoadingImage: Bool
    let imageFailed: Bool
    let onOpenImage: () -> Void

    var body: some View {
        HStack {
            if own { Spacer(minLength: 44) }
            VStack(alignment: own ? .trailing : .leading, spacing: 4) {
                Text(own ? app.text(.messagesMe) : (senderName?.nilIfEmpty ?? app.text(.messagesTenant)))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.hpMuted)
                if TranslationEligibility.canTranslate(message: message) {
                    TranslatableText(
                        translations: translations,
                        resource: TranslationResource(
                            scopeID: message.tenancyId,
                            kind: .message,
                            resourceID: message.id,
                            target: target
                        ),
                        sourceText: message.body,
                        alignment: own ? .trailing : .leading,
                        maxWidth: 300,
                        labelColor: Color.hpMuted,
                        errorColor: Color.hpRed,
                        actionColor: Color.hpGreen,
                        accessibilityPrefix: "messages.translate"
                    ) { displayText in
                        Text(displayText)
                            .font(.caption)
                            .foregroundStyle(own ? .white : Color.hpInk)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 300, alignment: own ? .trailing : .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(own ? Color.hpGreen : Color.hpPaper)
                            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 15)
                                    .stroke(own ? Color.clear : Color.hpLine)
                            )
                            .accessibilityIdentifier(highlightedMessageID == message.id
                                ? "messages.notification-target.\(message.id)"
                                : "messages.bubble.\(message.id)")
                            .accessibilityAddTraits(.isStaticText)
                    }
                }
                if message.attachment != nil {
                    Button(action: onOpenImage) {
                        ZStack {
                            if let imageURL, let image = UIImage(contentsOfFile: imageURL.path) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                VStack(spacing: 5) {
                                    if isLoadingImage {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: imageFailed ? "photo.badge.exclamationmark" : "photo")
                                    }
                                    Text(app.text(imageFailed ? .messagesImageUnavailable : .messagesImage))
                                        .font(.caption2)
                                        .multilineTextAlignment(.center)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(width: 168, height: 104)
                                .background(Color.hpGreenSoft)
                                .foregroundStyle(Color.hpGreen)
                            }
                        }
                        .frame(width: 168, height: 104)
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(app.text(.messagesOpenImage)))
                    .accessibilityIdentifier("messages.image.\(message.attachment?.id ?? message.id)")
                }
                HStack(spacing: 5) {
                    if let receipt, receipt.recipientCount > 0 {
                        Text(receiptText(receipt))
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(receipt.readCount > 0 ? Color.hpGreen : Color.hpMuted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("messages.receipt.\(message.id)")
                    }
                    Text(MessageDateFormat.time(message.createdAt))
                        .font(.system(size: 8))
                        .foregroundStyle(Color.hpSubtle)
                }
            }
            .frame(maxWidth: 300, alignment: own ? .trailing : .leading)
            if !own { Spacer(minLength: 44) }
        }
        .frame(maxWidth: .infinity, alignment: own ? .trailing : .leading)
    }

    private func receiptText(_ receipt: MessageReceiptSummary) -> String {
        let key: CopyKey = receipt.readCount > 0 ? .messagesReceiptRead : .messagesReceiptDelivered
        return app.text(key, replacing: [
            "count": "\(receipt.readCount > 0 ? receipt.readCount : receipt.deliveredCount)",
            "total": "\(receipt.recipientCount)"
        ])
    }
}

private struct PendingMessageBubble: View {
    @EnvironmentObject private var app: AppModel
    let item: PendingChatMessage
    let retry: () -> Void

    var body: some View {
        HStack {
            Spacer(minLength: 44)
            VStack(alignment: .trailing, spacing: 5) {
                if !item.body.isEmpty {
                    Text(item.body)
                        .font(.caption)
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 300, alignment: .trailing)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color.hpGreen.opacity(item.status == .failed ? 0.65 : 0.85))
                        .clipShape(RoundedRectangle(cornerRadius: 15))
                }
                if let image = item.image, let uiImage = UIImage(data: image.data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 120, height: 90)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                HStack(spacing: 7) {
                    Text(statusText)
                        .font(.caption2)
                        .foregroundStyle(item.status == .failed ? Color.hpRed : Color.hpMuted)
                        .accessibilityIdentifier("messages.pending-status.\(item.clientMessageId)")
                    if item.status == .failed {
                        Button(app.text(.messagesRetry), action: retry)
                            .font(.caption2.weight(.semibold))
                            .accessibilityIdentifier("messages.retry.\(item.clientMessageId)")
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var statusText: String {
        switch item.status {
        case .uploading: app.text(.messagesUploading)
        case .sending: app.text(.messagesSending)
        case .failed: app.text(.messagesSendFailed)
        }
    }
}

private struct MessageImagePreview: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct MessageImageQuickLook: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {}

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

enum MessageDateFormat {
    static func time(_ value: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = formatter.date(from: value)
        if date == nil {
            formatter.formatOptions = [.withInternetDateTime]
            date = formatter.date(from: value)
        }
        guard let date else { return "" }
        return date.formatted(date: .omitted, time: .shortened)
    }
}
