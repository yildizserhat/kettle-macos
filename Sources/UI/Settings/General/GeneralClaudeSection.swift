import AppKit
import SwiftUI

/// Claude CLI path, detection, version and the one-shot "Test".
struct GeneralClaudeSection: View {
    @Environment(AppState.self) private var appState

    /// The override text being edited; committed to settings on Return, focus loss, Choose… or Detect.
    @State private var overrideText = ""
    @FocusState private var isOverrideFocused: Bool

    @State private var detection: GeneralClaudeDetection?
    @State private var isDetecting = false

    @State private var isConfirmingTest = false
    @State private var test: GeneralClaudeTestState = .idle

    /// The Test sends the same prompt a new Claude task would.
    private static let testConfig = ClaudeActionConfig()

    var body: some View {
        PrefCard("Claude CLI") {
            overrideRow
            PrefFootnote("Leave empty to auto-detect: your login shell's PATH (like \"command -v claude\"), then ~/.local/bin, ~/.claude/local, /opt/homebrew/bin and /usr/local/bin.")

            detectionView

            Divider().overlay(Theme.Colors.border)
            testView
        }
        .task {
            overrideText = appState.settingsStore.settings.claudePathOverride ?? ""
            await detect()
        }
        .onChange(of: isOverrideFocused) { _, focused in
            if !focused { commitOverride() }
        }
        .confirmationDialog(
            "Send a real prompt to Claude?",
            isPresented: $isConfirmingTest
        ) {
            Button("Send \"\(Self.testConfig.prompt)\" once") { runTest() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: "This runs claude -p \"\(Self.testConfig.prompt)\" exactly like a task would. It uses your Claude usage.")
        }
    }

    // MARK: Override path

    private var overrideRow: some View {
        HStack(spacing: Theme.Spacing.s) {
            Text("Custom path")
                .font(Theme.Fonts.body)
            TextField("Custom Claude path", text: $overrideText, prompt: Text("Auto-detect"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .font(Theme.Fonts.mono)
                .focused($isOverrideFocused)
                .onSubmit { commitOverride() }
            Button("Choose…") { chooseExecutable() }
                .buttonStyle(.subtle)
            if !overrideText.isEmpty {
                Button {
                    overrideText = ""
                    commitOverride()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.Colors.textSecondary)
                .help("Clear the custom path and auto-detect")
                .accessibilityLabel("Clear custom Claude path")
            }
        }
    }

    /// Saves the override (empty → nil = auto-detect) and re-detects if it changed.
    private func commitOverride() {
        let trimmed = overrideText.trimmingCharacters(in: .whitespacesAndNewlines)
        let newValue: String? = trimmed.isEmpty ? nil : trimmed
        guard newValue != appState.settingsStore.settings.claudePathOverride else { return }
        appState.settingsStore.update { $0.claudePathOverride = newValue }
        Task { await detect() }
    }

    private func chooseExecutable() {
        // NSOpenPanel: the standard macOS file chooser. Hidden files are shown because ~/.local is hidden.
        let panel = NSOpenPanel()
        panel.title = "Choose the claude executable"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = AppPaths.homeDirectory.appending(path: ".local/bin", directoryHint: .isDirectory)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        overrideText = url.path
        commitOverride()
    }

    // MARK: Detection

    @ViewBuilder
    private var detectionView: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                if let detection {
                    if let resolution = detection.resolution {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                            Text("Using")
                                .font(Theme.Fonts.callout)
                                .foregroundStyle(Theme.Colors.textSecondary)
                            Text(resolution.path)
                                .font(Theme.Fonts.mono)
                                .textSelection(.enabled)
                            StatusChip(text: resolution.source.displayName, systemImage: "scope", tint: Theme.Colors.accent)
                        }
                        if let version = detection.version {
                            PrefMessage(.success, "Version: \(version)")
                        } else {
                            PrefMessage(.warning, "\"claude --version\" didn't answer. The file may not be the Claude CLI.")
                        }
                        if detection.overrideIgnored {
                            PrefMessage(.warning, "The custom path isn't an executable file, so the auto-detected one is used.")
                        }
                    } else {
                        PrefMessage(.failure, "Claude CLI not found. Install it, or set a custom path above.")
                    }
                } else if !isDetecting {
                    PrefMessage(.neutral, "Not detected yet.")
                }
            }
            Spacer(minLength: 0)
            if isDetecting { ProgressView().controlSize(.small) }
            Button("Detect") {
                commitOverride()
                Task { await detect() }
            }
            .buttonStyle(.subtle)
            .disabled(isDetecting)
        }
    }

    /// Resolves the CLI and asks it for `--version` (harmless; never sends a prompt).
    private func detect() async {
        guard !isDetecting else { return }
        isDetecting = true
        defer { isDetecting = false }
        let resolution = await appState.resolveClaude()
        var version: String?
        if let resolution {
            let env = await appState.shellEnvironment.environment()
            version = await appState.claudeLocator.version(at: resolution.path, environment: env)
        }
        let override = appState.settingsStore.settings.claudePathOverride?.trimmingCharacters(in: .whitespaces) ?? ""
        detection = GeneralClaudeDetection(
            resolution: resolution,
            version: version,
            overrideIgnored: !override.isEmpty && resolution?.source != .override
        )
    }

    // MARK: Test

    @ViewBuilder
    private var testView: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            PrefMessage(.warning, "Test sends the prompt \"\(Self.testConfig.prompt)\" to Claude once, like a real task. It uses your Claude usage.")
            Spacer(minLength: 0)
            Button("Test…") { isConfirmingTest = true }
                .buttonStyle(.subtle)
                .disabled(test.isRunning)
        }
        switch test {
        case .idle:
            EmptyView()
        case .running:
            HStack(spacing: Theme.Spacing.s) {
                ProgressView().controlSize(.small)
                Text("Waiting for Claude (up to 2 minutes)…")
                    .font(Theme.Fonts.callout)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
        case .notFound:
            PrefMessage(.failure, "Claude CLI not found, so nothing was sent.")
        case .finished(let result):
            GeneralClaudeTestResultView(result: result)
        }
    }

    /// The only caller of `testPrompt`: the confirmation dialog's button.
    private func runTest() {
        test = .running
        Task {
            guard let resolution = await appState.resolveClaude() else {
                test = .notFound
                return
            }
            let env = await appState.shellEnvironment.environment()
            let clock = ContinuousClock()
            let start = clock.now
            let outcome = await appState.claudeLocator.testPrompt(
                claudePath: resolution.path, config: Self.testConfig, environment: env
            )
            test = .finished(GeneralClaudeTestResult(path: resolution.path, outcome: outcome, duration: clock.now - start))
        }
    }
}

struct GeneralClaudeDetection: Equatable {
    let resolution: ClaudeResolution?
    let version: String?
    /// An override is set but isn't executable, so auto-detection was used.
    let overrideIgnored: Bool
}

struct GeneralClaudeTestResult: Equatable {
    let path: String
    let outcome: ActionOutcome
    let duration: Duration
}

enum GeneralClaudeTestState: Equatable {
    case idle, running, notFound
    case finished(GeneralClaudeTestResult)

    var isRunning: Bool { self == .running }
}

/// Status line plus stdout/stderr of a test run.
struct GeneralClaudeTestResultView: View {
    let result: GeneralClaudeTestResult

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            PrefMessage(tone, statusText)
            if let stdout = nonEmpty(result.outcome.stdout) {
                outputBlock("Output", stdout)
            }
            if let stderr = nonEmpty(result.outcome.stderr) {
                outputBlock("Errors (stderr)", stderr)
            }
        }
    }

    private var tone: PrefTone {
        switch result.outcome.result {
        case .success: .success
        case .failure: .failure
        case .timedOut: .warning
        }
    }

    private var statusText: String {
        let seconds = Double(result.duration.components.seconds)
            + Double(result.duration.components.attoseconds) / 1e18
        let took = String(format: "%.1f s", seconds)
        let exit = result.outcome.exitCode.map { ", exit code \($0)" } ?? ""
        var text: String = switch result.outcome.result {
        case .success: "Succeeded in \(took)\(exit)."
        case .failure: "Failed after \(took)\(exit)."
        case .timedOut: "Timed out after \(took)."
        }
        if let message = nonEmpty(result.outcome.errorMessage) { text += " \(message)" }
        return text
    }

    private func outputBlock(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(title)
                .font(Theme.Fonts.callout)
                .foregroundStyle(Theme.Colors.textSecondary)
            PrefMonoBlock(text: text, maxHeight: 160)
        }
    }

    private func nonEmpty(_ string: String?) -> String? {
        guard let trimmed = string?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
