import SwiftUI

@MainActor
final class MarketplaceListingDetailModel: ObservableObject {
    @Published var listing: MarketListing?
    @Published var form: MarketplaceApplicationForm?
    @Published var isLoading = false
    @Published var error: MarketplaceError?

    private let service: (any MarketplaceAPIProviding)?
    private let listingID: String

    init(listingID: String, service: (any MarketplaceAPIProviding)?) {
        self.listingID = listingID
        self.service = service
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        guard let service else {
            error = .configuration
            return
        }
        do {
            guard let row = try await service.getListing(id: listingID) else {
                throw MarketplaceError.notFound
            }
            listing = row
            form = try? await service.getApplicationForm(listingID: listingID)
        } catch let error as MarketplaceError {
            self.error = error
        } catch {
            self.error = MarketplaceError(error)
        }
    }
}

struct MarketplaceListingDetailView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: MarketplaceListingDetailModel
    @State private var showApplication = false
    @State private var showLoginNotice = false
    @State private var showInquiryLoginNotice = false

    private let listingID: String
    private let service: (any MarketplaceAPIProviding)?
    private let isSignedIn: Bool
    private let onSignIn: () -> Void
    private let onInquiry: (String) -> Void

    init(
        listingID: String,
        service: (any MarketplaceAPIProviding)?,
        isSignedIn: Bool,
        onSignIn: @escaping () -> Void,
        onInquiry: @escaping (String) -> Void
    ) {
        self.listingID = listingID
        self.service = service
        self.isSignedIn = isSignedIn
        self.onSignIn = onSignIn
        self.onInquiry = onInquiry
        _model = StateObject(wrappedValue: MarketplaceListingDetailModel(listingID: listingID, service: service))
    }

    private var zh: Bool { app.language == .zhHans }
    private func t(_ zhText: String, _ en: String) -> String {
        MarketplaceCopy.t(zhText, en, language: app.language)
    }

    var body: some View {
        ScrollView {
            if let listing = model.listing {
                content(listing)
            } else if model.isLoading {
                ProgressView(t("正在加载房源…", "Loading home…"))
                    .frame(maxWidth: .infinity, minHeight: 260)
            } else if let error = model.error {
                VStack(spacing: 14) {
                    HPStatePanel(
                        title: t("无法打开房源", "Unable to open listing"),
                        message: error.message(isChinese: zh),
                        icon: "exclamationmark.triangle.fill",
                        tone: .warning
                    )
                    Button(t("重试", "Try again")) { Task { await model.load() } }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .accessibilityIdentifier("market.detail.retry")
                }
                .padding(16)
            }
        }
        .background(Color.hpCanvas)
        .navigationTitle(t("房源详情", "Listing"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .sheet(isPresented: $showApplication) {
            if let form = model.form {
                NavigationStack {
                    MarketplaceApplicationFormView(
                        listing: model.listing,
                        form: form,
                        service: service
                    )
                }
                .environmentObject(app)
            }
        }
        .alert(t("请先登录", "Sign in required"), isPresented: $showLoginNotice) {
            Button(t("去登录", "Sign in")) { onSignIn() }
                .accessibilityIdentifier("market.detail.sign-in")
            Button(t("取消", "Cancel"), role: .cancel) {}
                .accessibilityIdentifier("market.detail.login-cancel")
        } message: {
            Text(t("登录后才能填写并提交申请。浏览公开房源不需要登录。", "Sign in to apply. Public browsing does not require an account."))
        }
        .alert(t("登录后咨询房东", "Sign in to ask"), isPresented: $showInquiryLoginNotice) {
            Button(t("去登录", "Sign in")) { onSignIn() }
                .accessibilityIdentifier("market.detail.inquiry-sign-in")
            Button(t("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(t("咨询无需申请，但需要登录以保护双方沟通。咨询不会创建租约或开放私有资料。", "No application is required, but sign-in protects the conversation. An inquiry does not create a tenancy or expose private records."))
        }
    }

    private func content(_ listing: MarketListing) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            MarketplacePhotoGallery(listing: listing, service: service)

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(listing.displayRent)
                        .font(.title2.bold())
                        .foregroundStyle(Color.hpGreen)
                    Text(t("/ 月", "/ month"))
                        .font(.caption)
                        .foregroundStyle(Color.hpMuted)
                    Spacer()
                    if listing.petsAllowed {
                        HPBadge(text: t("可养宠物", "Pets allowed"), tone: .success)
                    }
                }
                Text(listing.title).font(.title3.bold()).foregroundStyle(Color.hpInk)
                Label(
                    listing.areaSummary ?? t("城市/片区未提供", "City/area not provided"),
                    systemImage: "mappin.and.ellipse"
                )
                .font(.caption)
                .foregroundStyle(Color.hpMuted)

                HStack(spacing: 8) {
                    if let bedrooms = MarketplaceFormat.number(listing.bedrooms) {
                        HPBadge(text: "\(bedrooms) \(t("卧室", "bedrooms"))")
                    }
                    if let bathrooms = MarketplaceFormat.number(listing.bathrooms) {
                        HPBadge(text: "\(bathrooms) \(t("浴室", "bathrooms"))")
                    }
                    if let area = listing.squareFeet {
                        HPBadge(text: "\(area) sq ft")
                    }
                }

                Divider()

                factGrid(listing)

                if !listing.description.isEmpty {
                    Text(t("房源介绍", "About this home"))
                        .font(.headline)
                        .foregroundStyle(Color.hpInk)
                    Text(listing.description)
                        .font(.subheadline)
                        .foregroundStyle(Color.hpMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !listing.highlights.isEmpty {
                    Text(t("房源亮点", "Highlights"))
                        .font(.headline)
                        .foregroundStyle(Color.hpInk)
                    MarketplaceHighlightChips(items: listing.highlights)
                }

                HPStatePanel(
                    title: t("公开信息边界", "Public information boundary"),
                    message: t("这里不提供街道门牌、电话、邮箱或购置资料。房东可能在后续申请流程中通过独立披露流程请求必要信息。", "No street address, phone, email or purchase documents are shown here. The landlord may request necessary information later through a separate disclosure flow."),
                    icon: "lock.shield"
                )

                inquirySection
                applicationSection
            }
            .padding(16)
        }
    }

    private func factGrid(_ listing: MarketListing) -> some View {
        VStack(spacing: 8) {
            factRow(t("最早可入住", "Available from"), MarketplaceDates.shortDate(listing.availableFrom, isChinese: zh))
            if let rentalType = listing.rentalType {
                factRow(t("出租方式", "Rental type"), rentalType.replacingOccurrences(of: "_", with: " ").capitalized)
            }
            if let propertyType = listing.propertyType {
                factRow(t("房屋类型", "Property type"), propertyType.replacingOccurrences(of: "_", with: " ").capitalized)
            }
            if let published = listing.lastPublishedAt ?? listing.publishedAt {
                factRow(t("发布时间", "Published"), MarketplaceDates.shortDate(published, isChinese: zh))
            }
        }
    }

    private func factRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.caption).foregroundStyle(Color.hpMuted)
            Spacer()
            Text(value).font(.caption.weight(.medium)).foregroundStyle(Color.hpInk)
                .multilineTextAlignment(.trailing)
        }
    }

    private var inquirySection: some View {
        Button {
            if isSignedIn {
                onInquiry(listingID)
            } else {
                showInquiryLoginNotice = true
            }
        } label: {
            Label(t("咨询房东（无需先申请）", "Ask the landlord (no application needed)"), systemImage: "bubble.left.and.bubble.right")
        }
        .buttonStyle(HPSecondaryButtonStyle())
        .accessibilityIdentifier("market.detail.inquiry")
    }

    @ViewBuilder
    private var applicationSection: some View {
        Divider()
        if model.form != nil {
            Button {
                if isSignedIn {
                    showApplication = true
                } else {
                    showLoginNotice = true
                }
            } label: {
                Label(t("填写并提交申请", "Apply for this home"), systemImage: "paperplane.fill")
            }
            .buttonStyle(HPPrimaryButtonStyle())
            .accessibilityIdentifier("market.detail.apply")
        } else {
            HPStatePanel(
                title: t("暂未开放申请", "Applications unavailable"),
                message: t("房东尚未发布有效申请表。你仍可浏览该公开房源。", "The landlord has not published an application form. You can still browse this home."),
                icon: "doc.text.magnifyingglass",
                tone: .warning
            )
            Button(t("刷新申请表", "Reload form")) {
                Task {
                    if let service {
                        model.form = try? await service.getApplicationForm(listingID: listingID)
                    }
                }
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .accessibilityIdentifier("market.detail.reload-form")
        }
        Button(t("返回市场", "Back to results")) { dismiss() }
            .font(.caption.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityIdentifier("market.detail.back")
    }
}

private struct MarketplacePhotoGallery: View {
    let listing: MarketListing
    let service: (any MarketplaceAPIProviding)?

    private var photos: [MarketPhoto] {
        let visible = listing.visiblePhotos
        if !visible.isEmpty { return visible }
        if let cover = listing.coverPhoto { return [cover] }
        return []
    }

    var body: some View {
        if photos.count <= 1, let photo = photos.first {
            MarketplacePhotoView(path: photo.publicPath, caption: photo.caption.isEmpty ? listing.title : photo.caption, service: service, height: 245)
        } else if photos.isEmpty {
            MarketplacePhotoView(path: nil, caption: listing.title, service: service, height: 180)
        } else {
            TabView {
                ForEach(photos) { photo in
                    MarketplacePhotoView(path: photo.publicPath, caption: photo.caption.isEmpty ? listing.title : photo.caption, service: service, height: 245)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .automatic))
            .frame(height: 245)
        }
    }
}

private struct MarketplaceHighlightChips: View {
    let items: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HPBadge(text: item, tone: .info)
            }
        }
    }
}

@MainActor
final class MarketplaceApplicationFormModel: ObservableObject {
    @Published var textValues: [String: String] = [:]
    @Published var selections: [String: Set<String>] = [:]
    @Published var errors: [String: String] = [:]
    @Published var isSubmitting = false
    @Published var serverError: MarketplaceError?
    @Published var didSubmit = false

    let submissionGuard = MarketplaceSubmissionGuard()
    private let service: (any MarketplaceAPIProviding)?

    init(service: (any MarketplaceAPIProviding)?) { self.service = service }

    func toggle(_ option: String, for key: String) {
        var current = selections[key] ?? []
        if current.contains(option) { current.remove(option) } else { current.insert(option) }
        selections[key] = current
        errors[key] = nil
    }

    func submit(listing: MarketListing?, form: MarketplaceApplicationForm) async {
        guard !isSubmitting, !didSubmit else { return }
        errors = form.validate(textValues: textValues, selections: selections)
        guard errors.isEmpty else { return }
        guard let listing else {
            serverError = .invalidResponse
            return
        }
        guard let service else {
            serverError = .configuration
            return
        }
        let key = "\(listing.id):\(form.versionID)"
        guard let submissionID = await submissionGuard.begin(key: key) else { return }
        isSubmitting = true
        serverError = nil
        defer { isSubmitting = false }
        do {
            _ = try await service.submitApplication(
                listingID: listing.id,
                expectedPropertyID: listing.propertyID,
                expectedUnitID: listing.unitID,
                formVersionID: form.versionID,
                answers: form.answers(textValues: textValues, selections: selections),
                clientSubmissionID: submissionID
            )
            didSubmit = true
            await submissionGuard.end(key: key)
        } catch let error as MarketplaceError {
            serverError = error
            await submissionGuard.end(key: key)
        } catch is CancellationError {
            await submissionGuard.end(key: key)
        } catch {
            serverError = MarketplaceError(error)
            await submissionGuard.end(key: key)
        }
    }
}

struct MarketplaceApplicationFormView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let listing: MarketListing?
    let form: MarketplaceApplicationForm
    @StateObject private var model: MarketplaceApplicationFormModel
    @State private var closeGuard = UnsavedFormCloseGuard()
    private var hasAnswers: Bool {
        model.textValues.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            || model.selections.values.contains { !$0.isEmpty }
    }

    init(listing: MarketListing?, form: MarketplaceApplicationForm, service: (any MarketplaceAPIProviding)?) {
        self.listing = listing
        self.form = form
        _model = StateObject(wrappedValue: MarketplaceApplicationFormModel(service: service))
    }

    private var zh: Bool { app.language == .zhHans }
    private func t(_ zhText: String, _ en: String) -> String {
        MarketplaceCopy.t(zhText, en, language: app.language)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(listing?.title ?? t("租赁申请", "Rental application"))
                    .font(.title3.bold())
                Text(t("申请表 v\(form.version)。必填答案会提交给房东；公开浏览者无法读取你的答案。", "Form v\(form.version). Required answers are shared with the landlord; public visitors cannot read them."))
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)

                if model.didSubmit {
                    HPStatePanel(
                        title: t("申请已提交", "Application submitted"),
                        message: t("可在“我的申请”中查看状态、撤回（房东评估前）或给房东留言。", "Track status, withdraw before evaluation, or message the landlord in My applications."),
                        icon: "checkmark.circle.fill",
                        tone: .success
                    )
                    Button(t("完成", "Done")) { dismiss() }
                        .buttonStyle(HPPrimaryButtonStyle())
                        .accessibilityIdentifier("market.application-form.done")
                } else {
                    ForEach(form.fields) { field in
                        fieldView(field)
                    }
                    if let error = model.serverError {
                        HPStatePanel(title: t("提交失败", "Submission failed"), message: error.message(isChinese: zh), icon: "exclamationmark.triangle.fill", tone: .danger)
                    }
                    Button {
                        Task { await model.submit(listing: listing, form: form) }
                    } label: {
                        if model.isSubmitting {
                            ProgressView().tint(.white)
                        } else {
                            Text(t("确认提交申请", "Submit application"))
                        }
                    }
                    .buttonStyle(HPPrimaryButtonStyle())
                    .disabled(model.isSubmitting)
                    .accessibilityIdentifier("market.application-form.submit")
                }
            }
            .padding(16)
        }
        .background(Color.hpCanvas)
        .interactiveDismissDisabled(hasAnswers && !model.didSubmit || model.isSubmitting)
        .unsavedFormCloseAlert($closeGuard, language: app.language)
        .navigationTitle(t("申请表", "Application"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(t("关闭", "Close")) {
                    closeGuard.requestClose(isDirty: hasAnswers && !model.didSubmit, isSaving: model.isSubmitting) { dismiss() }
                }
                .disabled(model.isSubmitting)
                .accessibilityIdentifier("market.application-form.close")
            }
        }
    }

    @ViewBuilder
    private func fieldView(_ field: MarketplaceApplicationField) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(field.label + (field.required ? " *" : ""))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.hpInk)

            switch field.type {
            case .text, .number, .date:
                TextField(placeholder(field), text: textBinding(field))
                    .textInputAutocapitalization(field.type == .text ? .sentences : .never)
                    .keyboardType(field.type == .number ? .decimalPad : .default)
                    .padding(11)
                    .background(Color.hpPaper)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hpLine))
                    .accessibilityIdentifier("market.application-field.\(field.key)")
            case .textarea:
                TextField(field.label, text: textBinding(field), axis: .vertical)
                    .lineLimit(4...8)
                    .padding(11)
                    .background(Color.hpPaper)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hpLine))
                    .accessibilityIdentifier("market.application-field.\(field.key)")
            case .select:
                Picker(field.label, selection: textBinding(field)) {
                    Text(t("请选择", "Select…")).tag("")
                    ForEach(field.options, id: \.self) { option in
                        Text(option).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color.hpPaper)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityIdentifier("market.application-field.\(field.key)")
            case .multiselect:
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(field.options, id: \.self) { option in
                        Button {
                            model.toggle(option, for: field.key)
                        } label: {
                            HStack {
                                Image(systemName: (model.selections[field.key] ?? []).contains(option) ? "checkmark.square.fill" : "square")
                                Text(option).font(.caption)
                                Spacer()
                            }
                        }
                        .foregroundStyle(Color.hpInk)
                        .accessibilityIdentifier("market.application-field.\(field.key).\(option)")
                    }
                }
            }

            if let error = model.errors[field.key] {
                Text(error == "required" ? t("此题为必填项", "This field is required") : t("请检查输入或选项", "Check the value or choice"))
                    .font(.caption2)
                    .foregroundStyle(Color.hpRed)
            }
        }
    }

    private func placeholder(_ field: MarketplaceApplicationField) -> String {
        switch field.type {
        case .date: return "YYYY-MM-DD"
        case .number: return t("请输入数字", "Enter a number")
        default: return t("请输入", "Enter")
        }
    }

    private func textBinding(_ field: MarketplaceApplicationField) -> Binding<String> {
        Binding(
            get: { model.textValues[field.key] ?? "" },
            set: { value in
                model.textValues[field.key] = value
                model.errors[field.key] = nil
            }
        )
    }
}
