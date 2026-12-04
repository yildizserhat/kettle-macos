import SwiftUI

/// Keep awake: one picker, one status line, one switch.
struct PopoverKeepAwake: View {
    @Environment(AppState.self) private var appState
    @State private var isAsking = false

    var body: some View {
        @Bindable var store = appState.settingsStore
        let manager = appState.keepAwake
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack {
                Label("Keep awake", systemImage: manager.isKeepingAwake ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .font(Theme.Fonts.body)
                    .foregroundStyle(manager.isKeepingAwake ? Theme.Colors.highlight : Theme.Colors.textPrimary)
                Spacer()
                Picker("Keep awake", selection: $store.settings.keepAwake) {
                    ForEach(KeepAwakeMode.allCases) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            Text(status(manager, mode: store.settings.keepAwake))
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textSecondary)
            if store.settings.keepAwake != .off {
                Toggle("Even with the lid closed", isOn: Binding(
                    get: { store.settings.keepAwakeWithLidClosed },
                    set: { setLidOption($0) }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(Theme.Fonts.caption)
                    .disabled(isAsking)
                    .help("Only while plugged in. Don't put the Mac in a bag while it's on.")
            }
        }
    }

    private func status(_ manager: KeepAwakeManager, mode: KeepAwakeMode) -> String {
        switch mode {
        case .off: return "The Mac sleeps as usual."
        case .always: return "The Mac won't sleep on its own."
        case .whileAIWorks:
            if let tool = manager.workingTools.sorted().first {
                return "Awake — \(AITool(rawValue: tool)?.displayName ?? tool) is working."
            }
            return manager.isKeepingAwake ? "Awake — AI was working a moment ago." : "Stays awake while AI is working."
        }
    }

    /// Turning it on asks for permission (once); if that's refused, the switch stays off.
    private func setLidOption(_ isOn: Bool) {
        guard isOn else {
            appState.settingsStore.update { $0.keepAwakeWithLidClosed = false }
            return
        }
        isAsking = true
        Task {
            let granted = await appState.wake.ensureLidAccess()
            isAsking = false
            if granted {
                appState.settingsStore.update { $0.keepAwakeWithLidClosed = true }
                appState.keepAwake.update()
            }
        }
    }
}
