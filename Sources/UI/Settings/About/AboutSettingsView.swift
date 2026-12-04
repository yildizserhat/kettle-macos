import SwiftUI

/// Settings → About: what the app does, in plain words. (File paths and logs live in General → Advanced
/// and the README.)
struct AboutSettingsView: View {
    var body: some View {
        SettingsPage(title: AppInfo.name, subtitle: "Version \(AppInfo.version)") {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                row("checklist", "Runs your tasks at the times you set, like a short AI prompt to start your usage window early.")
                row("alarm", "With “Wake Mac” on, it wakes your Mac from sleep just before the task.")
                row("moon.zzz", "Keep \(AppInfo.name) running. If you quit it, tasks don't run.")
            }
            .themedCard()
            if let copyright = AppInfo.copyright {
                Text(copyright)
                    .font(Theme.Fonts.callout)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
        }
    }

    private func row(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Image(systemName: icon)
                .foregroundStyle(Theme.Colors.accent)
                .frame(width: 18)
            Text(text)
                .font(Theme.Fonts.body)
                .foregroundStyle(Theme.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
