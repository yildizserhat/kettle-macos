import SwiftUI

/// The task's recent runs, shown on its page (replaces the separate History tab).
/// Click a run to see its full output.
struct TaskRunsSection: View {
    let taskID: UUID
    @Environment(AppState.self) private var appState
    @State private var expandedRunID: UUID?
    @State private var isConfirmingClear = false

    private static let limit = 10

    var body: some View {
        let runs = appState.history.records.filter { $0.taskId == taskID }
        let isRunning = appState.scheduler.isRunning(taskID)
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack {
                SectionLabel(text: "Runs")
                Spacer()
                if !runs.isEmpty {
                    Button("Clear") { isConfirmingClear = true }
                        .buttonStyle(.subtle)
                        .confirmationDialog("Clear this task's runs?", isPresented: $isConfirmingClear) {
                            Button("Clear", role: .destructive) { Task { await appState.history.clear(taskID: taskID) } }
                        }
                }
            }
            if isRunning {
                Label("Running…", systemImage: "hourglass")
                    .font(Theme.Fonts.callout)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
            if runs.isEmpty && !isRunning {
                Text("Not run yet.")
                    .font(Theme.Fonts.callout)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
            ForEach(runs.prefix(Self.limit)) { run in
                row(run)
            }
        }
        .themedCard()
        .onChange(of: appState.router.focusedRunID, initial: true) { _, id in
            guard let id, runs.contains(where: { $0.id == id }) else { return }
            expandedRunID = id
            appState.router.focusedRunID = nil
        }
    }

    private func row(_ run: RunRecord) -> some View {
        let isExpanded = expandedRunID == run.id
        return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Button {
                expandedRunID = isExpanded ? nil : run.id
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                    Image(systemName: run.status.symbolName)
                        .foregroundStyle(run.status.historyTint)
                        .accessibilityLabel(run.status.displayName)
                    Text(HistoryFormat.shortDateTime(run.startedAt))
                        .font(Theme.Fonts.timeSmall)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .fixedSize()
                    Text(Self.headline(run))
                        .font(Theme.Fonts.callout)
                        .foregroundStyle(Theme.Colors.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Text(Self.fullText(run))
                    .font(Theme.Fonts.mono)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Spacing.s)
                    .background(Theme.Colors.surface, in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    /// Success → first line of the reply; otherwise the status and the first line of the error.
    static func headline(_ run: RunRecord) -> String {
        if run.status == .success {
            return run.stdout.flatMap { $0.split(whereSeparator: \.isNewline).first.map(String.init) } ?? "Done"
        }
        return [run.status.displayName, run.summaryLine].compactMap { $0 }.joined(separator: ": ")
    }

    static func fullText(_ run: RunRecord) -> String {
        let parts = [run.errorMessage, run.stderr, run.stdout]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "(no output)" : parts.joined(separator: "\n\n")
    }
}
