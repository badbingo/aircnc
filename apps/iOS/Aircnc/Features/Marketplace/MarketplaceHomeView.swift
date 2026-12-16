import SwiftUI
import UIKit

enum MarketplaceRoute: Hashable {
    case listing(String)
    case myApplications
    case application(String)
    case inquiries
    case inquiry(String)
    case listingInquiry(String)
    case landlord
    case listingApplications(String)
}

enum MarketplaceCopy {
    static func t(_ chinese: String, _ english: String, language: AppLanguage) -> String {
        language == .zhHans ? chinese : english
    }
}

@MainActor
final class MarketplaceBrowseModel: ObservableObject {
    @Published var listings: [MarketListing] = []
    @Published var isLoading = false
    @Published var error: MarketplaceError?
    @Published var hasLoaded = false

    private let service: (any MarketplaceAPIProviding)?
    private var generation = 0

    init(service: (any MarketplaceAPIProviding)?) {
        self.service = service
    }

    func load(filters: MarketplaceSearchFilters) async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        generation += 1
        let current = generation
        defer {
            if current == generation { isLoading = false }
        }
        do {
            let validated = try filters.validated()
            guard let service else { throw MarketplaceError.configuration }
            let rows = try await service.searchListings(validated)
            guard current == generation else { return }
            listings = rows
            hasLoaded = true
        } catch is CancellationError {
        } catch let error as MarketplaceError {
            guard current == generation else { return }
            self.error = error
            hasLoaded = true
        } catch {
            guard current == generation else { return }
            self.error = MarketplaceError(error)
            hasLoaded = true
        }
    }
}

struct MarketplaceHomeView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model: MarketplaceBrowseModel
    @State private var path = NavigationPath()
    @State private var filters = MarketplaceSearchFilters()
    @State private var showFilters = false
    @State private var hasAppeared = false

    private let service: (any MarketplaceAPIProviding)?
    private let isSignedIn: Bool
    private let onSignIn: (String?) -> Void
    private let initialListingID: String?
    private let onClose: (() -> Void)?
    @State private var openedInitialListingID: String?

    init(
        service: (any MarketplaceAPIProviding)?,
        isSignedIn: Bool,
        onSignIn: @escaping (String?) -> Void,
        initialListingID: String? = nil,
        onClose: (() -> Void)? = nil
    ) {
        self.service = service
        self.isSignedIn = isSignedIn
        self.onSignIn = onSignIn
        self.initialListingID = initialListingID
        self.onClose = onClose
        _model = StateObject(wrappedValue: MarketplaceBrowseModel(service: service))
    }

    init(config: PublicSupabaseConfig, tokenProvider: @escaping MarketplaceTokenProvider, isSignedIn: Bool, onSignIn: @escaping (String?) -> Void) {
        let api = MarketplaceAPI(config: config, tokenProvider: tokenProvider)
        self.init(service: api, isSignedIn: isSignedIn, onSignIn: onSignIn)
    }

    /// Configuration failures are rendered as an unavailable state, not fake data.
    init(tokenProvider: @escaping MarketplaceTokenProvider, isSignedIn: Bool, onSignIn: @escaping (String?) -> Void) {
        let api = try? MarketplaceAPI(tokenProvider: tokenProvider)
        self.init(service: api, isSignedIn: isSignedIn, onSignIn: onSignIn)
    }

    private var zh: Bool { app.language == .zhHans }
    private func t(_ zhText: String, _ en: String) -> String {
        MarketplaceCopy.t(zhText, en, language: app.language)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    heading
                    searchPanel
                    content
                    privacyNote
                }
                .padding(16)
            }
            .background(Color.hpCanvas)
            .navigationDestination(for: MarketplaceRoute.self) { route in
                destination(route)
            }
            .toolbar {
                if let onClose {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { onClose() } label: {
                            Label(t("关闭市场", "Close market"), systemImage: "xmark")
                        }
                        .accessibilityIdentifier("market.public.close")
                    }
                }
            }
            .task {
                openInitialListingIfNeeded()
                guard !hasAppeared else { return }
                hasAppeared = true
                await model.load(filters: filters)
            }
            .onChange(of: initialListingID) { _, _ in openInitialListingIfNeeded() }
            .refreshable { await model.load(filters: filters) }
        }
    }

    private func openInitialListingIfNeeded() {
        guard let initialListingID, openedInitialListingID != initialListingID else { return }
        openedInitialListingID = initialListingID
        path = NavigationPath()
        path.append(MarketplaceRoute.listing(initialListingID))
    }

    @ViewBuilder
    private func destination(_ route: MarketplaceRoute) -> some View {
        switch route {
        case .listing(let id):
            MarketplaceListingDetailView(
                listingID: id,
                service: service,
                isSignedIn: isSignedIn,
                onSignIn: { onSignIn(id) },
                onInquiry: { path.append(MarketplaceRoute.listingInquiry($0)) }
            )
        case .myApplications:
            MyApplicationsView(service: service, isSignedIn: isSignedIn, onSignIn: { onSignIn(nil) })
        case .application(let id):
            MarketplaceApplicationDetailView(applicationID: id, service: service)
        case .inquiries:
            MarketInquiryListView(service: service, isSignedIn: isSignedIn, onSignIn: { onSignIn(nil) })
        case .inquiry(let id):
            MarketInquiryConversationView(inquiryID: id, service: service)
        case .listingInquiry(let listingID):
            MarketInquiryConversationView(listingID: listingID, service: service)
        case .landlord:
            LandlordListingsView(
                service: service,
                isSignedIn: isSignedIn,
                onSignIn: { onSignIn(nil) }
            )
        case .listingApplications(let id):
            ListingApplicationsView(listingID: id, service: service)
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("公开租赁市场", "Public rental marketplace"))
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.hpGreen)
            Text(t("找一个家，而不是一份资料", "Find a home, not a profile"))
                .font(.title2.bold())
                .foregroundStyle(Color.hpInk)
                .fixedSize(horizontal: false, vertical: true)
            Text(t("仅展示已发布房源的城市/片区、租金、户型与公开照片。", "Published homes with city-level location, rent, layout and public photos."))
                .font(.caption)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button {
                    path.append(MarketplaceRoute.myApplications)
                } label: {
                    Label(t("我的申请", "My applications"), systemImage: "doc.text")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 42)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier("market.home.my-applications")

                Button {
                    path.append(MarketplaceRoute.inquiries)
                } label: {
                    Label(t("房源咨询", "Inquiries"), systemImage: "bubble.left.and.bubble.right")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 42)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier("market.home.inquiries")

                Button {
                    path.append(MarketplaceRoute.landlord)
                } label: {
                    Label(t("房东工作台", "Landlord workspace"), systemImage: "building.2")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 42)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier("market.home.landlord")
            }
        }
    }

    private var searchPanel: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.hpMuted)
                TextField(t("标题、描述或片区", "Title, description or area"), text: $filters.query)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit { Task { await model.load(filters: filters) } }
                    .accessibilityIdentifier("market.search.query")
                if !filters.query.isEmpty {
                    Button {
                        filters.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .accessibilityLabel(Text(t("清除关键词", "Clear keyword")))
                    .accessibilityIdentifier("market.search.clear-query")
                }
            }
            .padding(12)
            .background(Color.hpPaper)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.hpLine))

            if showFilters {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        marketplaceTextField(t("城市", "City"), text: $filters.city, id: "city")
                        marketplaceTextField(t("州/省", "State"), text: $filters.state, id: "state")
                    }
                    HStack(spacing: 10) {
                        marketplaceDecimalField(t("最低租金", "Min rent"), value: $filters.minRent, id: "min-rent")
                        marketplaceDecimalField(t("最高租金", "Max rent"), value: $filters.maxRent, id: "max-rent")
                    }
                    HStack(spacing: 10) {
                        marketplaceDoubleField(t("至少卧室", "Min bedrooms"), value: $filters.bedrooms, id: "bedrooms")
                        marketplaceDoubleField(t("至少浴室", "Min bathrooms"), value: $filters.bathrooms, id: "bathrooms")
                    }
                    Toggle(t("仅允许宠物", "Pets allowed only"), isOn: $filters.petsOnly)
                        .font(.caption)
                        .accessibilityIdentifier("market.search.pets-only")
                }
            }

            HStack(spacing: 10) {
                Button {
                    showFilters.toggle()
                } label: {
                    Label(t("筛选", "Filters"), systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HPSecondaryButtonStyle())
                .accessibilityIdentifier("market.search.toggle-filters")

                Button {
                    Task { await model.load(filters: filters) }
                } label: {
                    if model.isLoading {
                        ProgressView().tint(.white)
                    } else {
                        Text(t("搜索", "Search"))
                    }
                }
                .buttonStyle(HPPrimaryButtonStyle())
                .disabled(model.isLoading)
                .accessibilityIdentifier("market.search.submit")

                Button {
                    filters = MarketplaceSearchFilters()
                    Task { await model.load(filters: filters) }
                } label: {
                    Text(t("重置", "Reset"))
                }
                .font(.caption.weight(.semibold))
                .frame(minHeight: 44)
                .accessibilityIdentifier("market.search.reset")
            }
        }
        .hpCard()
    }

    private func marketplaceTextField(_ title: String, text: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption2).foregroundStyle(Color.hpMuted)
            TextField(title, text: text)
                .textInputAutocapitalization(.never)
                .padding(9)
                .background(Color.hpCanvas)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .accessibilityIdentifier("market.search.\(id)")
        }
    }

    private func marketplaceDecimalField(_ title: String, value: Binding<Decimal?>, id: String) -> some View {
        let text = Binding<String>(
            get: { value.wrappedValue.map { NSDecimalNumber(decimal: $0).stringValue } ?? "" },
            set: { value.wrappedValue = Decimal(string: $0) }
        )
        return marketplaceTextField(title, text: text, id: id)
            .keyboardType(.numberPad)
    }

    private func marketplaceDoubleField(_ title: String, value: Binding<Double?>, id: String) -> some View {
        let text = Binding<String>(
            get: { value.wrappedValue.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "" },
            set: { value.wrappedValue = Double($0) }
        )
        return marketplaceTextField(title, text: text, id: id)
            .keyboardType(.decimalPad)
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading && !model.hasLoaded {
            ProgressView(t("正在加载已发布房源…", "Loading published homes…"))
                .frame(maxWidth: .infinity, minHeight: 150)
        } else if let error = model.error {
            HPStatePanel(
                title: t("市场暂不可用", "Marketplace unavailable"),
                message: error.message(isChinese: zh),
                icon: "exclamationmark.triangle.fill",
                tone: .warning
            )
            .accessibilityIdentifier("market.home.error")
            Button(t("重试", "Try again")) {
                Task { await model.load(filters: filters) }
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .accessibilityIdentifier("market.home.retry")
        } else if model.listings.isEmpty && model.hasLoaded {
            HPStatePanel(
                title: t("没有符合条件的已发布房源", "No published homes match these filters"),
                message: t("可放宽租金或减少筛选。草稿、暂停和关闭的房源不会出现在公开市场。", "Try a wider rent range or fewer filters. Draft, paused and closed homes are never shown."),
                icon: "house.lodge",
                tone: .neutral
            )
            .accessibilityIdentifier("market.home.empty")
        } else {
            LazyVStack(spacing: 14) {
                ForEach(model.listings) { listing in
                    Button {
                        path.append(MarketplaceRoute.listing(listing.id))
                    } label: {
                        MarketplaceListingCard(listing: listing, language: app.language, service: service)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("market.listing.\(listing.id)")
                }
            }
        }
    }

    private var privacyNote: some View {
        Label(
            t("仅显示城市/片区。街道地址、联系方式、购置资料和申请答案不属于公开数据。", "Only city/region is public. Street addresses, contact details, purchase information and application answers stay private."),
            systemImage: "lock.shield"
        )
        .font(.caption2)
        .foregroundStyle(Color.hpMuted)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("market.home.privacy-note")
    }
}

private struct MarketplaceListingCard: View {
    let listing: MarketListing
    let language: AppLanguage
    let service: (any MarketplaceAPIProviding)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MarketplacePhotoView(
                path: listing.coverPhoto?.publicPath ?? listing.photos.first?.publicPath,
                caption: listing.title,
                service: service,
                height: 176
            )
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(listing.displayRent)
                        .font(.headline)
                        .foregroundStyle(Color.hpGreen)
                    Text(MarketplaceCopy.t("/ 月", "/ month", language: language))
                        .font(.caption2)
                        .foregroundStyle(Color.hpMuted)
                    Spacer()
                    if listing.petsAllowed {
                        HPBadge(text: MarketplaceCopy.t("可养宠物", "Pets", language: language), tone: .success)
                    }
                }
                Text(listing.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.hpInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text(listing.areaSummary ?? MarketplaceCopy.t("片区待补充", "Area unavailable", language: language))
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                HStack(spacing: 8) {
                    if let bedrooms = MarketplaceFormat.number(listing.bedrooms) {
                        HPBadge(text: "\(bedrooms) \(MarketplaceCopy.t("卧", "bd", language: language))")
                    }
                    if let bathrooms = MarketplaceFormat.number(listing.bathrooms) {
                        HPBadge(text: "\(bathrooms) \(MarketplaceCopy.t("卫", "ba", language: language))")
                    }
                    if let area = listing.squareFeet {
                        HPBadge(text: "\(area) sq ft")
                    }
                }
            }
            .padding(14)
        }
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HPRadius.card, style: .continuous).stroke(Color.hpLine)
        }
    }
}

@MainActor
final class MarketplacePhotoModel: ObservableObject {
    @Published var image: UIImage?
    @Published var failed = false
    private let service: (any MarketplaceAPIProviding)?

    init(service: (any MarketplaceAPIProviding)?) { self.service = service }

    func load(path: String?) async {
        guard let path, let service, image == nil else {
            if path == nil { failed = true }
            return
        }
        do {
            let data = try await service.loadPhotoData(publicPath: path)
            guard let image = UIImage(data: data) else { failed = true; return }
            self.image = image
        } catch {
            failed = true
        }
    }
}

struct MarketplacePhotoView: View {
    let path: String?
    let caption: String
    let service: (any MarketplaceAPIProviding)?
    var height: CGFloat = 210
    @StateObject private var model: MarketplacePhotoModel

    init(path: String?, caption: String, service: (any MarketplaceAPIProviding)?, height: CGFloat = 210) {
        self.path = path
        self.caption = caption
        self.service = service
        self.height = height
        _model = StateObject(wrappedValue: MarketplacePhotoModel(service: service))
    }

    var body: some View {
        ZStack {
            Color.hpGreenSoft
            if let image = model.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                VStack(spacing: 7) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.title2)
                    Text(model.failed
                         ? MarketplaceCopy.t("公开照片暂不可用", "Photo unavailable", language: .en)
                         : MarketplaceCopy.t("暂无公开照片", "No public photo", language: .en))
                        .font(.caption2)
                }
                .foregroundStyle(Color.hpMuted)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipped()
        .accessibilityLabel(Text(caption))
        .task(id: path) { await model.load(path: path) }
    }
}
