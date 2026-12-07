import SwiftUI

struct RolePreviewView: View {
    @EnvironmentObject private var app: AppModel
    let role: UserRole

    private var isLandlord: Bool { role == .landlord }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: 0x8ba48e)).frame(width: 6, height: 6)
                        Text(app.text(.previewSample)).font(.system(size: 9, weight: .bold)).tracking(1)
                    }
                    .foregroundStyle(Color.hpMuted)
                    Spacer()
                    HPLanguageToggle()
                }

                HStack(spacing: 12) {
                    Text(isLandlord ? "O" : "J")
                        .font(.headline)
                        .frame(width: 43, height: 43)
                        .background(Color.hpGreenSoft)
                        .foregroundStyle(Color.hpGreenDark)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(app.text(isLandlord ? .previewLandlordGreeting : .previewTenantGreeting))
                            .font(.title3.bold())
                            .tracking(-0.4)
                        Text(app.text(isLandlord ? .previewLandlordSubtitle : .previewTenantSubtitle))
                            .font(.caption)
                            .foregroundStyle(Color.hpMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 8)

                if isLandlord {
                    landlordContent
                } else {
                    tenantContent
                }

                HPSectionTitle(title: app.text(.previewMessages))
                HStack(spacing: 11) {
                    Text(isLandlord ? "J" : "O")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 37, height: 37)
                        .background(Color.hpGreenSoft)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(isLandlord ? "Jessica" : "Owen").font(.subheadline.weight(.semibold))
                        Text(app.text(.previewMessageBody))
                            .font(.caption)
                            .foregroundStyle(Color.hpMuted)
                            .lineLimit(2)
                    }
                    Spacer()
                    Circle().fill(Color.hpGreen).frame(width: 8, height: 8)
                }
                .hpCard()

                Button(app.text(.previewBackToRoles)) { app.returnToWelcome() }
                    .buttonStyle(HPSecondaryButtonStyle())
                    .padding(.top, 4)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 34)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color(hex: 0xf6f6f1))
        .navigationBarBackButtonHidden(true)
    }

    private var landlordContent: some View {
        VStack(spacing: 12) {
            HStack(spacing: 11) {
                MetricCard(title: app.text(.previewPortfolio), value: "2", detail: app.text(.previewPortfolioSummary))
                MetricCard(title: app.text(.previewRepairRequest), value: "1", detail: app.text(.previewUpdatedMinutes), emphasized: true)
            }
            HPSectionTitle(title: app.text(.previewPortfolio), action: {}, actionIcon: "plus")
            UnitCard(icon: "house.fill", title: app.text(.previewMainHouse), status: app.text(.previewOccupied), tone: .success)
            UnitCard(icon: "building.2.fill", title: app.text(.previewAdu), status: app.text(.previewVacant), tone: .neutral, warm: true)
        }
    }

    private var tenantContent: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [Color(hex: 0x1d5e4e), Color(hex: 0x173e35)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().stroke(Color(hex: 0xd9edab).opacity(0.13), lineWidth: 1).frame(width: 160, height: 160).offset(x: 115, y: -55)
                Image(systemName: "house.fill")
                    .font(.system(size: 68))
                    .foregroundStyle(Color(hex: 0xd9edab).opacity(0.18))
                    .offset(x: 115, y: -45)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(app.text(.previewLandlordContact)).font(.caption).foregroundStyle(Color(hex: 0xc0d5c9))
                        Text(app.text(.previewMainHouse)).font(.title2.bold()).foregroundStyle(.white)
                        Text(app.text(.previewTenantName)).font(.caption).foregroundStyle(Color(hex: 0xd3e0d8))
                    }
                    Spacer()
                    HPBadge(text: app.text(.previewOccupied), tone: .success)
                }
                .padding(19)
            }
            .frame(height: 176)
            .clipShape(RoundedRectangle(cornerRadius: HPRadius.card))

            TenantAction(icon: "house.fill", title: app.text(.previewSharedProfile), detail: app.text(.previewHomeInfo))
            TenantAction(icon: "wrench.and.screwdriver.fill", title: app.text(.previewRepairHistory), detail: app.text(.previewRepairCount), badge: app.text(.previewUpdatedMinutes))
        }
    }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let detail: String
    var emphasized = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.caption).foregroundStyle(Color.hpMuted)
            Text(value).font(.system(size: 31, weight: .medium, design: .rounded)).foregroundStyle(emphasized ? Color.hpGreen : Color.hpInk)
            Text(detail).font(.caption2).foregroundStyle(Color.hpMuted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 126, alignment: .leading)
        .hpCard(padding: 16)
        .background(emphasized ? Color(hex: 0xeef4e7) : Color.hpPaper)
    }
}

private struct UnitCard: View {
    let icon: String
    let title: String
    let status: String
    var tone: HPBadgeTone = .neutral
    var warm = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .frame(width: 42, height: 42)
                .background(warm ? Color(hex: 0xf3ecdf) : Color.hpGreenSoft)
                .foregroundStyle(warm ? Color(hex: 0x9b773e) : Color.hpGreen)
                .clipShape(RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold))
                Text("1234 La Jolla Ave · San Diego").font(.caption2).foregroundStyle(Color.hpMuted).lineLimit(1)
                HPBadge(text: status, tone: tone)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.hpSubtle)
        }
        .hpCard()
    }
}

private struct TenantAction: View {
    let icon: String
    let title: String
    let detail: String
    var badge: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 28).foregroundStyle(Color.hpGreen)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption2).foregroundStyle(Color.hpMuted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let badge { HPBadge(text: badge, tone: .info) } else { Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.hpSubtle) }
        }
        .hpCard()
    }
}
