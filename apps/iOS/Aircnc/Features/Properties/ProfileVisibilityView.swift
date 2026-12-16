import SwiftUI

struct ProfileVisibilityView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: ProfileVisibilityModel
    @State private var hasCompletedInitialLoad = false
    let unitName: String
    let propertyName: String

    init(
        propertyId: String,
        unitId: String? = nil,
        unitName: String? = nil,
        propertyName: String = "",
        initialTenancyId: String? = nil,
        service: ProfileVisibilityDataServicing,
        tokenProvider: @escaping () async throws -> String
    ) {
        self.unitName = unitName?.nilIfEmpty ?? propertyName
        self.propertyName = propertyName
        _model = StateObject(wrappedValue: ProfileVisibilityModel(
            propertyId: propertyId,
            unitId: unitId,
            initialTenancyId: initialTenancyId,
            service: service,
            tokenProvider: tokenProvider
        ))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                heading

                if let error = model.error {
                    HPStatePanel(
                        title: app.text(.galleryErrorTitle),
                        message: app.text(.visibilityError),
                        icon: "exclamationmark.triangle.fill",
                        tone: .danger
                    )
                    .accessibilityIdentifier("visibility.error")
                    Button(app.text(.commonRetry)) { Task { await model.load() } }
                        .buttonStyle(HPSecondaryButtonStyle())
                }
                if let notice = model.notice {
                    Label(app.text(notice), systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.hpGreen)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("visibility.notice")
                }

                if model.isLoading && model.tenancies.isEmpty {
                    ProgressView(app.text(.commonLoading))
                        .frame(maxWidth: .infinity, minHeight: 150)
                } else if !model.hasActiveTenancy {
                    HPStatePanel(
                        title: app.text(.visibilityTitle),
                        message: app.text(.visibilityNoTenancy),
                        icon: "person.badge.key.fill",
                        tone: .warning
                    )
                    .accessibilityIdentifier("visibility.no-tenancy")
                } else {
                    controls
                    itemList
                    privacyNote
                }
            }
            .padding(18)
        }
        .background(Color.hpCanvas)
        .tint(Color.hpGreen)
        .navigationTitle(app.text(.visibilityTitle))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refreshWhenActive() }
        .task {
            guard !hasCompletedInitialLoad else { return }
            await model.load()
            hasCompletedInitialLoad = true
        }
        .onAppear {
            guard hasCompletedInitialLoad else { return }
            Task { await model.refreshWhenActive() }
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            guard oldPhase != .active, newPhase == .active, hasCompletedInitialLoad else { return }
            Task { await model.refreshWhenActive() }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(unitName)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text(app.text(.visibilitySubtitle))
                .font(.caption)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(app.text(.visibilityTenancy))
                    .font(.caption.weight(.semibold))
                Picker(app.text(.visibilityTenancy), selection: $model.selectedTenancyId) {
                    ForEach(model.activeTenancies) { tenancy in
                        Text(tenancyLabel(tenancy))
                            .lineLimit(2)
                            .tag(tenancy.id)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onChange(of: model.selectedTenancyId) { _, _ in
                    Task { await model.tenancyChanged() }
                }
                .accessibilityIdentifier("visibility.tenancy-picker")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(app.text(.visibilityAudience))
                    .font(.caption.weight(.semibold))
                Picker(app.text(.visibilityAudience), selection: $model.selectedMemberId) {
                    Text(app.text(.visibilityAllMembers)).tag("")
                    ForEach(model.members) { member in
                        Text(memberLabel(member)).tag(member.id)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onChange(of: model.selectedMemberId) { _, _ in model.memberChanged() }
                .disabled(model.isLoadingAudience || model.isWorking)
                .accessibilityIdentifier("visibility.member-picker")
            }

            Text(app.text(model.isTenancyWide ? .visibilityTenancyScopeHint : .visibilityMemberScopeHint))
                .font(.caption2)
                .foregroundStyle(Color.hpMuted)
                .fixedSize(horizontal: false, vertical: true)

            if model.isTenancyWide {
                Text(app.text(.visibilityBulk))
                    .font(.caption.weight(.semibold))
                VStack(spacing: 8) {
                    Button { Task { await model.bulkSet(.recommended) } } label: {
                        Label(app.text(.visibilityRecommended), systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 42)
                    }
                    .buttonStyle(HPSecondaryButtonStyle())
                    .accessibilityIdentifier("visibility.bulk-recommended")

                    HStack(spacing: 8) {
                        Button { Task { await model.bulkSet(.all) } } label: {
                            Text(app.text(.visibilityShareAll))
                                .font(.caption.weight(.semibold))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity, minHeight: 42)
                        }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .accessibilityIdentifier("visibility.bulk-all")

                        Button { Task { await model.bulkSet(.none) } } label: {
                            Text(app.text(.visibilityHideAll))
                                .font(.caption.weight(.semibold))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity, minHeight: 42)
                        }
                        .buttonStyle(HPSecondaryButtonStyle())
                        .accessibilityIdentifier("visibility.bulk-none")
                    }
                }
                .disabled(model.isWorking)
            }
        }
        .hpCard(padding: 16)
    }

    private var itemList: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.isLoadingAudience && model.grants.isEmpty {
                ProgressView().frame(maxWidth: .infinity, minHeight: 70)
            } else if model.items.isEmpty {
                Text(app.text(.visibilityNoItems))
                    .font(.caption)
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .hpCard(padding: 16)
                    .accessibilityIdentifier("visibility.no-items")
            } else {
                ForEach(model.items) { item in
                    itemRow(item)
                }
            }
        }
    }

    private func itemRow(_ item: VisibilityItem) -> some View {
        let category = item.exactCategory ?? .other
        let inherited = model.hasInheritedTenancyGrant(item)
        return HStack(alignment: .top, spacing: 11) {
            Image(systemName: category.rentalIconName)
                .font(.caption)
                .foregroundStyle(Color.hpGreen)
                .frame(width: 32, height: 32)
                .background(Color.hpGreenSoft)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                Text(app.text(category.rentalTitleKey))
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.hpMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(item.title)
                    .font(.caption.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                HPBadge(
                    text: item.isShareable
                        ? app.text(model.isVisible(item) ? .visibilityShared : .visibilityPrivate)
                        : app.text(.visibilityPermanentlyPrivate),
                    tone: !item.isShareable ? .warning : model.isVisible(item) ? .success : .neutral
                )
                .accessibilityIdentifier("visibility.status.\(item.id)")
                if inherited {
                    Text(app.text(.visibilityInheritedGrant))
                        .font(.system(size: 9))
                        .foregroundStyle(Color.hpMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if item.isShareable {
                Toggle(isOn: Binding(
                    get: { model.isVisible(item) },
                    set: { enabled in Task { await model.setGrant(item, enabled: enabled) } }
                )) {
                    Text(app.text(.visibilityShareItem).replacingOccurrences(of: "{title}", with: item.title))
                }
                .labelsHidden()
                .tint(Color.hpGreen)
                .disabled(model.isWorking || model.isLoadingAudience)
                .accessibilityLabel(Text(app.text(.visibilityShareItem).replacingOccurrences(of: "{title}", with: item.title)))
                .accessibilityIdentifier("visibility.item.\(item.id)")
            } else {
                Image(systemName: "lock.fill")
                    .foregroundStyle(Color.hpAmber)
                    .frame(width: 32, height: 32)
                    .accessibilityLabel(Text(app.text(.visibilityPermanentlyPrivate)))
                    .accessibilityIdentifier("visibility.locked.\(item.id)")
            }
        }
        .padding(14)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.hpLine))
        .accessibilityElement(children: .contain)
    }

    private var privacyNote: some View {
        Label(app.text(.visibilityPrivateExplanation), systemImage: "lock.shield.fill")
            .font(.caption2)
            .foregroundStyle(Color.hpMuted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.hpAmberSoft.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func tenancyLabel(_ tenancy: VisibilityTenancy) -> String {
        let date = tenancy.startDate?.formatted(date: .abbreviated, time: .omitted) ?? "—"
        return app.text(.visibilityTenancyOption)
            .replacingOccurrences(of: "{date}", with: date)
    }

    private func memberLabel(_ member: VisibilityMember) -> String {
        let role = member.role == "co_tenant"
            ? app.text(.visibilityCoTenant)
            : app.text(.homeRoleTenant)
        if let joined = UnitInvitation.date(member.joinedAt) {
            return "\(role) · \(joined.formatted(date: .abbreviated, time: .omitted))"
        }
        return role
    }
}
