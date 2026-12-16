import SwiftUI

struct NotificationPreferencesView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: NotificationCenterModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Text(app.text(.notificationPreferencesSubtitle))
                        .font(.caption)
                        .foregroundStyle(Color.hpMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    if model.preferencesError {
                        Label(app.text(.notificationPreferencesSaveError), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Color.hpRed)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("notification.preferences.error")
                    }

                    if model.isLoadingPreferences && model.preferences.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 120)
                    } else {
                        ForEach(NotificationCategory.allCases) { category in
                            preferenceCard(category)
                        }
                    }

                    Text(app.text(.notificationPreferencesPushUnavailable))
                        .font(.caption2)
                        .foregroundStyle(Color.hpSubtle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(18)
                .frame(maxWidth: 580)
                .frame(maxWidth: .infinity)
            }
            .background(Color.hpCanvas)
            .navigationTitle(app.text(.notificationPreferencesTitle))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(app.text(.notificationPreferencesDone)) { dismiss() }
                        .accessibilityIdentifier("notification.preferences.done")
                }
            }
            .task { await model.loadPreferences() }
            .refreshable { await model.loadPreferences() }
        }
        .accessibilityIdentifier("notification.preferences")
    }

    private func preferenceCard(_ category: NotificationCategory) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(app.text(category.preferenceKey), systemImage: category.icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.hpInk)
            ForEach(NotificationChannel.allCases) { channel in
                if let preference = model.preferences.first(where: {
                    $0.category == category && $0.channel == channel
                }) {
                    Toggle(isOn: Binding(
                        get: { preference.enabled },
                        set: { model.setPreference(category: category, channel: channel, enabled: $0) }
                    )) {
                        Text(app.text(channel.titleKey))
                            .font(.caption)
                    }
                    .tint(Color.hpGreen)
                    .accessibilityIdentifier("notification.preference.\(category.rawValue).\(channel.rawValue)")
                }
            }
        }
        .padding(15)
        .background(Color.hpPaper)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.hpLine))
    }
}
