import AppKit
import SwiftUI

/// Settings → General: launch at login, notifications, history length; the rest (Claude path, timing,
/// shell environment, data folder) sits under a collapsed "Advanced".
struct GeneralSettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var showsAdvanced = false

    var body: some View {
        SettingsPage(title: "General") {
            GeneralLoginItemSection()
            GeneralNotificationsSection()
            GeneralHistorySection()
            // Everything a typical setup never needs to touch.
            DisclosureGroup(isExpanded: $showsAdvanced) {
                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    GeneralClaudeSection()
                    GeneralSchedulingSection()
                    GeneralShellEnvironmentSection()
                    GeneralDataSection()
                }
                .padding(.top, Theme.Spacing.s)
            } label: {
                Text("Advanced")
                    .font(Theme.Fonts.body)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
            if let error = appState.settingsStore.lastError {
                PrefMessage(.failure, error)
            }
        }
        .tint(Theme.Colors.accent)
    }
}

// MARK: - Launch at login

struct GeneralLoginItemSection: View {
    @Environment(AppState.self) private var appState
    @State private var errorMessage: String?

    var body: some View {
        let loginItem = appState.loginItem
        let status = loginItem.status
        PrefCard("Launch at login") {
            PrefSwitchRow(
                title: "Open \(AppInfo.name) when you log in",
                isOn: Binding(get: { appState.loginItem.status.isOn }, set: { setEnabled($0) })
            )

            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
                PrefMessage(tone(for: status), "Status: \(status.displayText)")
                Spacer(minLength: 0)
                if status == .requiresApproval || status == .notFound || errorMessage != nil {
                    Button("Open Login Items Settings…") { loginItem.openSystemSettingsLoginItems() }
                        .buttonStyle(.subtle)
                }
            }
            if let errorMessage {
                PrefMessage(.failure, errorMessage)
            }

            let bundlePath = Bundle.main.bundleURL.path
            if bundlePath.hasPrefix("/Applications/") {
                PrefFootnote("Registers this copy of the app: \(bundlePath).")
            } else {
                PrefMessage(.warning, "This registers the copy of \(AppInfo.name) that is running now (\(AppPaths.abbreviated(Bundle.main.bundleURL))). macOS remembers the login item by path, so turn this on from the copy in /Applications.")
            }
        }
        .onAppear { loginItem.refresh() }
        // The user can change this in System Settings at any time; re-read when they come back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appState.loginItem.refresh()
        }
    }

    /// Only the user's toggle calls this (never a refresh), so `SMAppService.register()` runs on request only.
    private func setEnabled(_ enabled: Bool) {
        do {
            try appState.loginItem.setEnabled(enabled)
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't \(enabled ? "turn on" : "turn off") launch at login: \(error.localizedDescription)"
        }
    }

    private func tone(for status: LoginItemStatus) -> PrefTone {
        switch status {
        case .enabled: .success
        case .notRegistered: .neutral
        case .requiresApproval: .warning
        case .notFound: .failure
        }
    }
}

// MARK: - Shell environment

/// The captured login-shell environment. `ShellEnvironment` is an actor and not observable, so the
/// status and PATH are copied into view state when the page opens and after a re-capture.
struct GeneralShellEnvironmentSection: View {
    @Environment(AppState.self) private var appState
    @State private var status: ShellEnvironment.CaptureStatus?
    @State private var path: String?
    @State private var isCapturing = false
    @State private var showsFullPath = false

    var body: some View {
        PrefCard("Shell environment") {
            PrefFootnote("Apps opened from Finder don't get your terminal's PATH, so \(AppInfo.name) runs your login shell (zsh -il) once and uses its environment for Claude and shell tasks.")
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
                statusMessage
                Spacer(minLength: 0)
                if isCapturing { ProgressView().controlSize(.small) }
                Button("Re-capture") { recapture() }
                    .buttonStyle(.subtle)
                    .disabled(isCapturing)
            }
            if let path {
                let entries = path.split(separator: ":").map(String.init)
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    HStack {
                        Text("PATH (\(entries.count) entries)")
                            .font(Theme.Fonts.callout)
                            .foregroundStyle(Theme.Colors.textSecondary)
                        Spacer()
                        Button(showsFullPath ? "Show less" : "Show all") { showsFullPath.toggle() }
                            .buttonStyle(.link)
                            .font(Theme.Fonts.callout)
                    }
                    if showsFullPath {
                        PrefMonoBlock(text: entries.joined(separator: "\n"))
                    } else {
                        Text(path)
                            .font(Theme.Fonts.mono)
                            .foregroundStyle(Theme.Colors.textPrimary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.Spacing.s)
                            .background(
                                RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius, style: .continuous)
                                    .fill(Theme.Colors.outputBackground)
                            )
                    }
                }
            }
        }
        .task { await load() }
    }

    @ViewBuilder
    private var statusMessage: some View {
        switch status {
        case .captured(let date):
            PrefMessage(.success, "Captured from your login shell at \(date.formatted(date: .omitted, time: .shortened)).")
        case .fellBack(let date, let reason):
            PrefMessage(.warning, "Couldn't capture at \(date.formatted(date: .omitted, time: .shortened)): \(reason). Using a fallback PATH.")
        case .notCaptured, nil:
            if isCapturing {
                PrefMessage(.neutral, "Capturing…")
            } else {
                PrefMessage(.neutral, "Not captured yet.")
            }
        }
    }

    private func load() async {
        isCapturing = true
        let env = await appState.shellEnvironment.environment()
        path = env["PATH"]
        status = await appState.shellEnvironment.status
        isCapturing = false
    }

    private func recapture() {
        isCapturing = true
        Task {
            status = await appState.shellEnvironment.recapture()
            path = await appState.shellEnvironment.environment()["PATH"]
            isCapturing = false
        }
    }
}

// MARK: - Scheduling & history

struct GeneralSchedulingSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var store = appState.settingsStore
        PrefCard("Scheduling") {
            PrefNumberRow(
                title: "Grace window",
                detail: "A run missed while the Mac slept or the app was closed still starts if it is at most this many minutes late; otherwise it is skipped.",
                value: $store.settings.graceWindowMinutes,
                range: AppSettings.Limits.graceWindowMinutes,
                unit: "min"
            )
            Divider().overlay(Theme.Colors.border)
            PrefNumberRow(
                title: "Wake lead time",
                detail: "Tasks with “Wake Mac” on wake the Mac this many minutes before they run.",
                value: $store.settings.wakeLeadMinutes,
                range: AppSettings.Limits.wakeLeadMinutes,
                unit: "min"
            )
        }
    }
}

struct GeneralHistorySection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var store = appState.settingsStore
        PrefCard("History") {
            PrefNumberRow(
                title: "Keep history for",
                value: $store.settings.historyRetentionDays,
                range: AppSettings.Limits.historyRetentionDays,
                unit: "days"
            )
        }
    }
}

// MARK: - Data

struct GeneralDataSection: View {
    @State private var errorMessage: String?

    var body: some View {
        PrefCard("Data") {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
                Text(AppPaths.abbreviated(AppPaths.supportDirectory))
                    .font(Theme.Fonts.mono)
                    .textSelection(.enabled)
                Spacer(minLength: Theme.Spacing.s)
                Button("Open data folder") { openDataFolder() }
                    .buttonStyle(.subtle)
            }
            if let errorMessage {
                PrefMessage(.failure, errorMessage)
            }
        }
    }

    private func openDataFolder() {
        let url = AppPaths.supportDirectory
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            errorMessage = nil
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            errorMessage = "Couldn't create \(AppPaths.abbreviated(url)): \(error.localizedDescription)"
        }
    }
}
