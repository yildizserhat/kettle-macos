import SwiftUI

/// "Wake Mac" switch. Unlike the other fields it takes effect immediately (no Save needed), so the switch
/// always shows what's really scheduled: on = the Mac is woken before this task, off = it isn't.
/// The first time it's turned on, macOS asks for permission once (see `WakeAccess`); if that's cancelled,
/// the switch stays off.
struct TaskWakeToggle: View {
    @Binding var draft: ScheduledTask
    @Environment(AppState.self) private var appState
    @State private var isAsking = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.s) {
                Toggle(isOn: Binding(get: { draft.wakesMac }, set: { turn($0) })) {
                    Text("Wake Mac")
                        .font(Theme.Fonts.body)
                        .foregroundStyle(Theme.Colors.textPrimary)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(isAsking)
                status
            }
            if let problem {
                Text(problem)
                    .font(Theme.Fonts.callout)
                    .foregroundStyle(Theme.Colors.warning)
            }
        }
        .padding(.top, Theme.Spacing.xs)
    }

    @ViewBuilder private var status: some View {
        if isAsking {
            ProgressView().controlSize(.small)
        } else if !draft.wakesMac {
            StatusChip(text: "Off", systemImage: "alarm", tint: Theme.Colors.textSecondary)
        } else if appState.wake.access == .notSetUp {
            Button("Allow…") { Task { await allowAndTurnOn() } }
                .buttonStyle(.subtle)
                .help("macOS needs your permission once before \(AppInfo.name) can wake the Mac")
        } else if !draft.isEnabled {
            StatusChip(text: "Task is off", systemImage: "alarm", tint: Theme.Colors.textSecondary)
        } else {
            let lead = appState.settingsStore.settings.wakeLeadMinutes
            StatusChip(text: "On · wakes at \(draft.schedule.time.adding(minutes: -lead).time.formatted)",
                       systemImage: "alarm.fill", tint: Theme.Colors.highlight)
        }
    }

    private func turn(_ isOn: Bool) {
        problem = nil
        if isOn && appState.wake.access != .authorized {
            Task { await allowAndTurnOn() }
        } else {
            apply(isOn)
        }
    }

    private func allowAndTurnOn() async {
        isAsking = true
        let (granted, _) = await appState.wake.ensureAccess()
        isAsking = false
        if granted {
            apply(true)
        } else {
            apply(false)
            problem = "No permission, so the Mac won't be woken."
        }
    }

    /// Saves just this switch right away, keeping any other unsaved edits in the draft.
    private func apply(_ isOn: Bool) {
        let store = appState.taskStore
        if var stored = store.task(id: draft.id), !store.isReadOnly {
            stored.wakesMac = isOn
            store.update(stored)
            draft.updatedAt = store.task(id: draft.id)?.updatedAt ?? draft.updatedAt
        }
        draft.wakesMac = isOn
    }
}
