import SwiftUI

/// The fields of the task editor, bound to the page's draft copy (nothing is saved from here).
struct TaskEditorForm: View {
    @Binding var draft: ScheduledTask
    let isPaused: Bool

    /// Collapsed by default.
    @State private var showsAdvanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            header
            scheduleSection
            actionSection
            advancedSection
        }
    }

    // MARK: Name, enabled, next run

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(spacing: Theme.Spacing.s) {
                TextField("Task name", text: $draft.name)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.Fonts.headline)
                    .accessibilityLabel("Name")
                Toggle("Enabled", isOn: $draft.isEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .help(draft.isEnabled ? "Enabled: runs on schedule" : "Disabled: won't run on schedule")
                    .accessibilityLabel("Enabled")
            }
            TaskNextRunLabel(task: draft, isPaused: isPaused)
        }
    }

    // MARK: Schedule

    private var scheduleSection: some View {
        TaskEditorSection(title: "Schedule") {
            TaskEditorField(label: "Time") {
                DatePicker("Time", selection: timeBinding, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .datePickerStyle(.stepperField)
                    .fixedSize()
            }
            TaskEditorField(label: "Days") {
                WeekdayToggles(selection: $draft.schedule.weekdays)
                HStack(spacing: Theme.Spacing.xs) {
                    preset("Every day", Weekday.all)
                    preset("Weekdays", Weekday.weekdays)
                    preset("Weekends", Weekday.weekends)
                }
                .padding(.top, Theme.Spacing.xxs)
            }
            TaskWakeToggle(draft: $draft)
        }
    }

    private func preset(_ title: String, _ days: Set<Weekday>) -> some View {
        let isActive = draft.schedule.weekdays == days
        return Button(title) { draft.schedule.weekdays = days }
            .buttonStyle(TaskPresetButtonStyle(isActive: isActive))
            .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var timeBinding: Binding<Date> {
        Binding(
            get: { TaskTimeConversion.date(from: draft.schedule.time) },
            set: { draft.schedule.time = TaskTimeConversion.time(from: $0) }
        )
    }

    // MARK: Action

    private var actionSection: some View {
        TaskEditorSection(title: "Action") {
            Picker("Type", selection: kindBinding) {
                ForEach(TaskActionKind.allCases) { kind in
                    Label(kind.displayName, systemImage: kind.symbolName).tag(kind)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityLabel("Action type")
            .fixedSize()

            actionConfig
        }
    }

    /// Switching type starts from that type's default config (keeping the working directory between Claude and
    /// Shell). Simple approach, by design: `requiresNetwork` is reset to the new type's default on every type
    /// change instead of tracking whether the user had changed it; it's visible under Advanced.
    private var kindBinding: Binding<TaskActionKind> {
        Binding(
            get: { draft.action.kind },
            set: { kind in
                guard kind != draft.action.kind else { return }
                let workingDirectory = draft.action.editorWorkingDirectory
                var action = TaskAction.defaultAction(for: kind)
                switch action {
                case .claude(var config):
                    config.workingDirectory = workingDirectory
                    action = .claude(config)
                case .shell(var config):
                    config.workingDirectory = workingDirectory
                    action = .shell(config)
                case .openURL, .openApp, .notify:
                    break
                }
                draft.action = action
                draft.requiresNetwork = kind.requiresNetworkByDefault
            }
        )
    }

    @ViewBuilder
    private var actionConfig: some View {
        switch draft.action {
        case .claude(let config):
            claudeFields(config: binding(config) { if case .claude(let c) = $0 { c } else { nil } } embed: { .claude($0) })
        case .shell(let config):
            shellFields(config: binding(config) { if case .shell(let c) = $0 { c } else { nil } } embed: { .shell($0) })
        case .openURL(let config):
            let url = binding(config) { if case .openURL(let c) = $0 { c } else { nil } } embed: { .openURL($0) }
            TaskEditorField(label: "URL", help: "Any URL macOS can open, e.g. https://… or an app link like obsidian://…") {
                TextField("https://example.com", text: url.url)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("URL")
            }
        case .openApp(let config):
            let app = binding(config) { if case .openApp(let c) = $0 { c } else { nil } } embed: { .openApp($0) }
            TaskEditorField(label: "Application") {
                TaskAppPickerField(appPath: app.appPath)
            }
        case .notify(let config):
            let note = binding(config) { if case .notify(let c) = $0 { c } else { nil } } embed: { .notify($0) }
            TaskEditorField(label: "Title") {
                TextField("Reminder", text: note.title)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Notification title")
            }
            TaskEditorField(label: "Body") {
                TextField("Optional message", text: note.body, axis: .vertical)
                    .lineLimit(2...5)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Notification body")
            }
        }
    }

    private func claudeFields(config: Binding<ClaudeActionConfig>) -> some View {
        Group {
            TaskEditorField(label: "Tool") {
                Picker("Tool", selection: config.tool) {
                    ForEach(AITool.allCases) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }
            TaskEditorField(label: "Prompt", help: "Sent as \(config.wrappedValue.tool.commandSummary).") {
                TextField("hi", text: config.prompt, axis: .vertical)
                    .lineLimit(2...6)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Prompt")
            }
            TaskEditorField(
                label: "Extra arguments",
                help: "Optional, e.g. --model sonnet."
            ) {
                TaskArgumentsEditor(arguments: config.extraArguments)
            }
            TaskEditorField(label: "Working directory", help: "Optional. Empty = your home folder.") {
                TaskFolderField(path: config.workingDirectory)
            }
        }
    }

    private func shellFields(config: Binding<ShellActionConfig>) -> some View {
        Group {
            TaskEditorField(label: "Command", help: "Runs with /bin/zsh -lc, using your login shell's PATH.") {
                TextField("echo hello", text: config.command, axis: .vertical)
                    .lineLimit(1...6)
                    .font(Theme.Fonts.mono)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Command")
            }
            TaskEditorField(label: "Working directory", help: "Optional. Empty = your home folder.") {
                TaskFolderField(path: config.workingDirectory)
            }
        }
    }

    /// A binding to one case's config inside `draft.action`. `current` is the fallback if the case changed
    /// under the binding (e.g. a type switch while a text field still holds focus).
    private func binding<Config>(
        _ current: Config,
        extract: @escaping (TaskAction) -> Config?,
        embed: @escaping (Config) -> TaskAction
    ) -> Binding<Config> {
        let draft = $draft
        return Binding(
            get: { extract(draft.wrappedValue.action) ?? current },
            set: { newValue in
                guard extract(draft.wrappedValue.action) != nil else { return }
                draft.wrappedValue.action = embed(newValue)
            }
        )
    }

    // MARK: Advanced

    private var advancedSection: some View {
        DisclosureGroup(isExpanded: $showsAdvanced) {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                TaskNumberField(
                    label: "Timeout", value: $draft.timeoutSeconds,
                    range: ScheduledTask.Limits.timeoutSeconds, step: 5, unit: "s"
                )
                TaskNumberField(label: "Retries", value: $draft.retryCount, range: ScheduledTask.Limits.retryCount)
                TaskNumberField(
                    label: "Retry delay", value: $draft.retryDelaySeconds,
                    range: ScheduledTask.Limits.retryDelaySeconds, step: 5, unit: "s"
                )
                Divider().overlay(Theme.Colors.border)
                Toggle("Requires network", isOn: $draft.requiresNetwork)
                    .help("Wait for a network connection before running.")
                Toggle("Notify on success", isOn: $draft.notifyOnSuccess)
                Toggle("Notify on failure", isOn: $draft.notifyOnFailure)
            }
            .toggleStyle(.checkbox)
            .font(Theme.Fonts.body)
            .padding(.top, Theme.Spacing.s)
        } label: {
            SectionLabel(text: "Advanced")
        }
        .themedCard()
    }
}

/// Small capsule button for the weekday presets; filled when the preset matches the selected days.
struct TaskPresetButtonStyle: ButtonStyle {
    let isActive: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.caption)
            .lineLimit(1)
            .foregroundStyle(isActive ? Theme.Colors.textOnAccent : Theme.Colors.textPrimary)
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, Theme.Spacing.xxs + 1)
            .background(
                Capsule().fill(isActive ? Theme.Colors.accent : Theme.Colors.surfaceRaised)
                    .opacity(configuration.isPressed ? 0.75 : 1)
            )
            .overlay(Capsule().strokeBorder(Theme.Colors.borderStrong, lineWidth: isActive ? 0 : Theme.Metrics.borderWidth))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

extension TaskAction {
    /// Working directory of the actions that have one (carried over when switching Claude ↔ Shell).
    var editorWorkingDirectory: String? {
        switch self {
        case .claude(let config): config.workingDirectory
        case .shell(let config): config.workingDirectory
        case .openURL, .openApp, .notify: nil
        }
    }
}
