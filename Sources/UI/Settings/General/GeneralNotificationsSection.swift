import AppKit
import SwiftUI
import UserNotifications

/// Notification permission status + a way to (re)enable it. Needed because the first-launch explainer has a
/// "Not now" button: without this card there'd be no way back to failure notifications.
struct GeneralNotificationsSection: View {
    @Environment(AppState.self) private var appState
    @State private var status: UNAuthorizationStatus?

    var body: some View {
        PrefCard("Notifications") {
            Text("\(AppInfo.name) notifies you when a run fails, and on success for tasks where you turn that on.")
                .font(Theme.Fonts.callout)
                .foregroundStyle(Theme.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            switch status {
            case .authorized, .provisional, .ephemeral:
                PrefMessage(.success, "Allowed")
            case .denied:
                PrefMessage(.warning, "Turned off in System Settings.")
                Button("Open Notification Settings…") {
                    // Deep link to System Settings → Notifications.
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.subtle)
            case .notDetermined:
                Button("Allow notifications…") {
                    Task {
                        _ = await appState.notifications.requestAuthorizationIfNeeded()
                        await refresh()
                    }
                }
                .buttonStyle(.accent)
            default:
                PrefMessage(.neutral, "Checking…")
            }
        }
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
    }

    private func refresh() async {
        guard !AppInfo.isRunningTests else { return }
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
