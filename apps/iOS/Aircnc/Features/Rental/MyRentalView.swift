import SwiftUI
import QuickLook
import UIKit

struct MyRentalView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: MyRentalModel
    @State private var preview: RentalFilePreview?
    @State private var selectedPhoto: RentalPhoto?
    @State private var hasCompletedInitialLoad = false

    init(
        tenancyId: String? = nil,
        service: MyRentalDataServicing,
        tokenProvider: @escaping () async throws -> String
    ) {
        _model = StateObject(wrappedValue: MyRentalModel(
            tenancyId: tenancyId,
            service: service,
            tokenProvider: tokenProvider
        ))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            heading

            if let rental = model.rental {
                addressCard(rental)
                photoGallery
                guideHeader
                searchControls

                if model.isSearching {
                    ProgressView(app.text(.commonLoading))
                        .frame(maxWidth: .infinity, minHeight: 64)
                } else if model.showsNoSearchResults {
                    emptyState(
                        title: app.text(.rentalNoResultsTitle),
                        body: app.text(.rentalNoResultsBody)
                            .replacingOccurrences(of: "{query}", with: model.appliedQuery),
                        icon: "magnifyingglass"
                    )
                } else if model.isEmptyGuide {
                    emptyState(
                        title: app.text(.rentalEmptyTitle),
                        body: app.text(.rentalEmptyBody),
                        icon: "house.lodge"
                    )
                } else {
                    ForEach(model.groups) { group in
                        categoryGroup(group)
                    }
                }
            } else if model.isLoading {
                ProgressView(app.text(.commonLoading))
                    .frame(maxWidth: .infinity, minHeight: 130)
                    .hpCard()
            }

            if let error = model.error {
                if model.hasLoadedRental {
                    Label(app.text(.rentalRefreshError), systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                        .font(.caption)
                        .foregroundStyle(Color.hpAmber)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("rental.refresh-error")
                    Button(app.text(.commonRetry)) { Task { await model.load() } }
                        .font(.caption.weight(.semibold))
                        .accessibilityIdentifier("rental.refresh-retry")
                } else {
                    HPStatePanel(
                        title: app.text(.galleryErrorTitle),
                        message: error == .notShared ? app.text(.rentalDownloadError) : app.text(.propertyLoadError),
                        icon: "exclamationmark.triangle.fill",
                        tone: .danger
                    )
                    .accessibilityIdentifier("rental.error")
                    Button(app.text(.commonRetry)) { Task { await model.load() } }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .accessibilityIdentifier("rental.retry")
                }
            }

            if model.downloadFailed {
                Label(app.text(.rentalDownloadError), systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    .font(.caption2)
                    .foregroundStyle(Color.hpAmber)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("rental.download-error")
                Button(app.text(.commonDone)) { model.clearDownloadError() }
                    .font(.caption.weight(.semibold))
                    .accessibilityIdentifier("rental.download-error-dismiss")
            }

            Text(app.text(.rentalSeparateNote))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
                .accessibilityIdentifier("rental.separate-note")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            guard !hasCompletedInitialLoad else { return }
            await model.load()
            hasCompletedInitialLoad = true
        }
        .onAppear {
            guard hasCompletedInitialLoad else { return }
            Task { await model.refreshPreservingSearch() }
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            guard oldPhase != .active, newPhase == .active, hasCompletedInitialLoad else { return }
            Task { await model.refreshPreservingSearch() }
        }
        .refreshable { await model.refreshPreservingSearch() }
        .sheet(item: $preview, onDismiss: {
            if let file = preview { model.cleanupTemporaryFile(file.url) }
        }) { file in
            RentalQuickLookView(url: file.url)
        }
        .sheet(item: $selectedPhoto) { photo in
            RentalPhotoViewer(photo: photo, model: model)
                .environmentObject(app)
        }
        .onDisappear { model.cancelPhotoLoadingAndCleanup() }
    }

    private var photoGallery: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(app.text(.rentalPhotosTitle), systemImage: "photo.on.rectangle.angled")
                    .font(.caption.weight(.bold))
                Spacer()
                Text(app.text(.rentalPhotoCount, replacing: ["count": "\(model.photos.count)"]))
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
            }
            Text(app.text(.rentalPhotosSubtitle))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
            if model.photos.isEmpty {
                Text(app.text(.rentalPhotosEmpty))
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.hpPaper)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.hpLine))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(model.photos) { photo in
                            Button { selectedPhoto = photo } label: {
                                RentalPhotoThumbnail(photo: photo, model: model, height: 142)
                                    .frame(width: 214)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(photo.caption.isEmpty ? app.text(.rentalPhotoViewer) : photo.caption))
                            .accessibilityIdentifier("rental.photo.\(photo.id)")
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("rental.photos")
    }

    private var heading: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(app.text(.rentalYourHome))
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1.1)
                    .foregroundStyle(Color.hpGreen)
                Text(app.text(.rentalTitle))
                    .font(.title3.bold())
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button { Task { await model.load() } } label: {
                Image(systemName: "arrow.clockwise")
                    .frame(width: 36, height: 36)
                    .background(Color.hpPaper)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hpLine))
            }
            .foregroundStyle(Color.hpGreen)
            .accessibilityLabel(Text(app.text(.commonRefresh)))
            .accessibilityIdentifier("rental.refresh")
            .disabled(model.isLoading)
        }
    }

    private func addressCard(_ rental: RentalDetails) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(rental.property.name, systemImage: "building.2.fill")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(rental.property.addressSummary)
                .font(.caption)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { unitBadges(rental) }
                VStack(alignment: .leading, spacing: 7) { unitBadges(rental) }
            }
            if let squareFeet = rental.unit?.squareFeet {
                Text("\(squareFeet) \(app.text(.propertySquareFeet))")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.hpMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            LinearGradient(colors: [Color(hex: 0xe9f2ea), Color.hpPaper], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).stroke(Color.hpGreen.opacity(0.2)))
        .accessibilityIdentifier("rental.address")
    }

    @ViewBuilder
    private func unitBadges(_ rental: RentalDetails) -> some View {
        if let unit = rental.unit {
            HPBadge(text: unit.name, tone: .success)
            if let bedrooms = unit.bedrooms {
                HPBadge(text: "\(formatNumber(bedrooms)) \(app.text(.propertyBedrooms))", tone: .neutral)
            }
            if let bathrooms = unit.bathrooms {
                HPBadge(text: "\(formatNumber(bathrooms)) \(app.text(.propertyBathrooms))", tone: .neutral)
            }
        }
    }

    private var guideHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(app.text(.rentalGuideTitle)).font(.headline)
                Spacer(minLength: 8)
                Text(app.text(.rentalSharedCount).replacingOccurrences(of: "{count}", with: "\(model.sharedCount)"))
                    .font(.caption2)
                    .foregroundStyle(Color.hpMuted)
            }
            Text(app.text(.rentalGuideSubtitle))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("rental.guide-header")
    }

    private var searchControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.hpMuted)
                TextField(app.text(.rentalSearchPlaceholder), text: $model.query)
                    .onChange(of: model.query) { _, value in
                        if value.count > 120 { model.query = String(value.prefix(120)) }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { Task { await model.search() } }
                    .accessibilityLabel(Text(app.text(.rentalSearchLabel)))
                    .accessibilityIdentifier("rental.search-field")
                if !model.query.isEmpty {
                    Button { model.clearSearch() } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .foregroundStyle(Color.hpMuted)
                    .accessibilityLabel(Text(app.text(.rentalClearSearch)))
                    .accessibilityIdentifier("rental.clear-search")
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Color.hpPaper)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.hpLine))

            Button { Task { await model.search() } } label: {
                Text(app.text(.rentalSearch))
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(HPSecondaryButtonStyle())
            .disabled(model.isSearching)
            .accessibilityIdentifier("rental.search-button")
        }
    }

    private func categoryGroup(_ group: RentalCategoryGroup) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(app.text(group.category.rentalTitleKey), systemImage: group.category.rentalIconName)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.hpGreenDark)
                .accessibilityIdentifier("rental.category.\(group.category.rawValue)")

            ForEach(group.items) { item in
                itemCard(item)
            }
        }
    }

    private func itemCard(_ item: RentalItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("rental.item.\(item.id)")
            Text(item.body)
                .font(.caption)
                .foregroundStyle(Color.hpInk.opacity(0.82))
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(item.attachments) { attachment in
                Button {
                    Task {
                        if let download = await model.download(attachment) {
                            preview = RentalFilePreview(url: download.url)
                        }
                    }
                } label: {
                    HStack(spacing: 9) {
                        if model.downloadingAttachmentId == attachment.id {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: attachment.isPDF ? "doc.richtext.fill" : "paperclip")
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(attachment.originalName)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text(RentalFormatting.attachmentSize(attachment.sizeBytes))
                                .font(.system(size: 9))
                                .foregroundStyle(Color.hpMuted)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.down.circle")
                    }
                    .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.hpGreen)
                .disabled(model.downloadingAttachmentId != nil)
                .accessibilityLabel(Text(app.text(.rentalDownloadAttachment).replacingOccurrences(of: "{name}", with: attachment.originalName)))
                .accessibilityIdentifier("rental.attachment.\(attachment.id)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.hpLine))
    }

    private func emptyState(title: String, body: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Color.hpGreen)
            Text(title).font(.subheadline.weight(.semibold))
            Text(body)
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
            if model.searchIds != nil {
                Button(app.text(.rentalClearSearch)) { model.clearSearch() }
                    .buttonStyle(HPSecondaryButtonStyle())
                    .accessibilityIdentifier("rental.empty-clear-search")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(17)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.hpLine))
        .accessibilityIdentifier("rental.empty-state")
    }

    private func formatNumber(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }
}

struct RentalPhotoThumbnail: View {
    let photo: RentalPhoto
    @ObservedObject var model: MyRentalModel
    let height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Color.hpPaper
                if let data = model.photoData(for: photo), let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: height)
                        .clipped()
                } else if model.failedPhotoIDs.contains(photo.id) {
                    VStack(spacing: 7) {
                        Image(systemName: "photo.badge.exclamationmark").font(.title3)
                        Text(app.text(.rentalPhotoLoadError))
                            .font(.caption2)
                            .multilineTextAlignment(.center)
                        Button(app.text(.commonRetry)) { model.retryPhoto(photo) }
                            .font(.caption.weight(.semibold))
                    }
                    .padding(10)
                } else {
                    ProgressView(app.text(.commonLoading))
                }
            }
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.hpLine))
            .onAppear { Task { await model.loadPhotoIfNeeded(photo) } }

            if !photo.caption.isEmpty {
                Text(photo.caption)
                    .font(.caption2)
                    .foregroundStyle(Color.hpInk)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if photo.isCover {
                HPBadge(text: app.text(.rentalPhotoCoverLabel), tone: .success)
            }
        }
    }

    @EnvironmentObject private var app: AppModel
}

private struct RentalPhotoViewer: View {
    let photo: RentalPhoto
    @ObservedObject var model: MyRentalModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                RentalPhotoThumbnail(photo: photo, model: model, height: 360)
                    .padding(16)
                if !photo.caption.isEmpty {
                    Text(photo.caption)
                        .font(.body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                }
            }
            .navigationTitle(app.text(.rentalPhotoViewer))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(app.text(.commonDone)) { dismiss() }
                }
            }
        }
    }
}

private struct RentalFilePreview: Identifiable {
    let url: URL
    var id: String { url.path }
}

private struct RentalQuickLookView: UIViewControllerRepresentable {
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
