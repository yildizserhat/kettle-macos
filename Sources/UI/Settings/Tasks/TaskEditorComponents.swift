import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Building blocks for the Tasks page. All prefixed `Task…` to avoid clashes with other pages.

// MARK: - Layout

/// Label above its field. The editor column is narrow (~270pt at the default window size), so the page
/// doesn't use a two-column `Form`.
struct TaskEditorField<Content: View>: View {
    let label: String
    var help: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(label)
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textSecondary)
            content
            if let help {
                Text(help)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A titled card grouping related editor fields.
struct TaskEditorSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            SectionLabel(text: title)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedCard()
    }
}

/// Banner for tasks.json problems (read-only file, failed save, quarantined file).
struct TaskStoreBanner: View {
    let message: String
    let isReadOnly: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.s) {
            Image(systemName: isReadOnly ? "lock.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.Colors.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                if isReadOnly {
                    Text("Tasks are read-only")
                        .font(Theme.Fonts.headline)
                        .foregroundStyle(Theme.Colors.textPrimary)
                }
                Text(message)
                    .font(Theme.Fonts.callout)
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.m)
        .background(
            RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius, style: .continuous)
                .fill(Theme.Colors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius, style: .continuous)
                .strokeBorder(Theme.Colors.warning.opacity(0.45), lineWidth: Theme.Metrics.borderWidth)
        )
        .accessibilityElement(children: .combine)
    }
}

/// Compact list of validation problems (from `ScheduledTask.validationErrors`).
struct TaskValidationList: View {
    let errors: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            ForEach(errors, id: \.self) { error in
                Label {
                    Text(error)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.circle")
                }
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.warning)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Problems: \(errors.joined(separator: " "))")
    }
}

// MARK: - Fields

/// Integer field + stepper, e.g. "Timeout [120] ⇅ s". Typed values outside `range` are kept as typed, so the
/// editor's validation can explain them; the stepper itself stays inside `range`.
///
/// Uses a text buffer parsed on every keystroke instead of `TextField(value:format:)`: on macOS the latter only
/// commits on Return or focus loss, and clicking Save (buttons don't take focus) would save the old number.
/// Text that isn't a whole number leaves the value unchanged and is replaced by the value when the field loses
/// focus, so what's shown is always what will be saved.
struct TaskNumberField: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    var unit: String?

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text(label)
                .font(Theme.Fonts.body)
                .foregroundStyle(Theme.Colors.textPrimary)
            Spacer(minLength: Theme.Spacing.s)
            TextField(label, text: $text)
                .onAppear { text = String(value) }
                .onChange(of: text) { _, newText in
                    if let parsed = Int(newText.trimmingCharacters(in: .whitespaces)), parsed != value { value = parsed }
                }
                .onChange(of: value) { _, newValue in
                    if Int(text.trimmingCharacters(in: .whitespaces)) != newValue { text = String(newValue) }
                }
                .focused($isFocused)
                .onChange(of: isFocused) { _, focused in
                    if !focused { text = String(value) }
                }
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .font(Theme.Fonts.time)
                .frame(width: 58)
            Stepper(label, value: $value, in: range, step: step)
                .labelsHidden()
            Text(unit ?? "")
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textSecondary)
                .frame(width: 10, alignment: .leading)
        }
    }
}

/// Optional folder path: free text (absolute or `~/…`) plus a "Choose…" folder picker. Empty means nil (home).
struct TaskFolderField: View {
    @Binding var path: String?

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            TextField("Home folder", text: Binding(
                get: { path ?? "" },
                set: { path = $0.isEmpty ? nil : $0 }
            ))
            .textFieldStyle(.roundedBorder)
            .font(Theme.Fonts.mono)
            .accessibilityLabel("Working directory")
            Button("Choose…") {
                if let url = TaskFilePanels.chooseFolder(startingAt: path) { path = url.path }
            }
            .buttonStyle(.subtle)
            .accessibilityLabel("Choose working directory")
        }
    }
}

/// The chosen application (Finder icon + name + path) and a "Choose…" button.
struct TaskAppPickerField: View {
    @Binding var appPath: String

    private var exists: Bool { FileManager.default.fileExists(atPath: appPath) }

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Group {
                if appPath.isEmpty {
                    Image(systemName: "app.dashed")
                        .font(Theme.Fonts.title)
                        .foregroundStyle(Theme.Colors.textSecondary)
                } else {
                    // Finder's icon for the bundle (a generic icon if the path no longer exists).
                    Image(nsImage: NSWorkspace.shared.icon(forFile: appPath))
                        .resizable()
                        .interpolation(.high)
                }
            }
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(appPath.isEmpty ? "No application chosen" : OpenAppActionConfig(appPath: appPath).appName)
                    .font(Theme.Fonts.body)
                    .foregroundStyle(appPath.isEmpty ? Theme.Colors.textSecondary : Theme.Colors.textPrimary)
                    .lineLimit(1)
                if !appPath.isEmpty {
                    Text(exists ? appPath : "Not found: \(appPath)")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(exists ? Theme.Colors.textSecondary : Theme.Colors.warning)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(appPath)
                }
            }
            Spacer(minLength: Theme.Spacing.xs)
            Button("Choose…") {
                if let url = TaskFilePanels.chooseApplication(current: appPath) { appPath = url.path }
            }
            .buttonStyle(.subtle)
            .accessibilityLabel("Choose application")
        }
    }
}

/// Extra Claude arguments edited as text, one argument per line.
///
/// Keeps its own text buffer: a direct `[String]` ↔ text binding would drop the empty line the user just
/// created with Return (it parses to nothing), making it impossible to type a second argument.
struct TaskArgumentsEditor: View {
    @Binding var arguments: [String]
    @State private var text = ""

    var body: some View {
        TextEditor(text: $text)
            .font(Theme.Fonts.mono)
            .scrollContentBackground(.hidden)
            .padding(Theme.Spacing.xs)
            .frame(minHeight: 52, maxHeight: 96)
            .background(
                RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius, style: .continuous)
                    .fill(Theme.Colors.outputBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius, style: .continuous)
                    .strokeBorder(Theme.Colors.borderStrong, lineWidth: Theme.Metrics.borderWidth)
            )
            .accessibilityLabel("Extra arguments")
            .onAppear { text = TaskArgumentLines.format(arguments) }
            .onChange(of: text) { _, newText in
                let parsed = TaskArgumentLines.parse(newText)
                if parsed != arguments { arguments = parsed }
            }
            .onChange(of: arguments) { _, newArguments in
                // External change (Revert, type switch): rewrite the buffer unless it already says the same.
                if TaskArgumentLines.parse(text) != newArguments { text = TaskArgumentLines.format(newArguments) }
            }
    }
}

/// "Next run: Tue 05:30 · in 13h 58m" for the task being edited; refreshes every minute.
struct TaskNextRunLabel: View {
    let task: ScheduledTask
    let isPaused: Bool

    var body: some View {
        TimelineView(.everyMinute) { context in
            let (text, symbol, isActive) = describe(now: context.date)
            Label {
                Text(text)
                    .font(Theme.Fonts.time)
            } icon: {
                Image(systemName: symbol)
            }
            .foregroundStyle(isActive ? Theme.Colors.highlight : Theme.Colors.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
    }

    private func describe(now: Date) -> (String, String, Bool) {
        if !task.isEnabled { return ("Off: won't run on schedule", "moon.zzz", false) }
        if task.schedule.weekdays.isEmpty { return ("No days selected", "calendar.badge.exclamationmark", false) }
        let calculator = NextFireCalculator.system()
        guard let next = calculator.nextFire(for: task.schedule, after: now) else {
            return ("Not scheduled", "moon.zzz", false)
        }
        let text = "Next run: " + TaskNextRunText.describe(next: next, now: now, calendar: calculator.calendar)
        return isPaused ? (text + " · paused", "pause.circle", false) : (text, "moon.stars", true)
    }
}

// MARK: - Pure helpers (unit-testable)

/// `TimeOfDay` ↔ `Date` for `DatePicker(.hourAndMinute)`.
///
/// Uses a fixed reference day (1 Jan 2001) rather than today, so a time inside today's DST gap (e.g. 02:30 on
/// spring-forward day) still round-trips exactly.
enum TaskTimeConversion {
    static func date(from time: TimeOfDay, calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: time.hour, minute: time.minute))
            ?? Date(timeIntervalSinceReferenceDate: 0)
    }

    static func time(from date: Date, calendar: Calendar = .current) -> TimeOfDay {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return TimeOfDay(hour: components.hour ?? 0, minute: components.minute ?? 0)
    }
}

/// Extra arguments ↔ editor text, split like a command line: `--model sonnet` (one line or several) becomes
/// `["--model", "sonnet"]`. Use "double" or 'single' quotes for an argument containing spaces. Nothing else is
/// interpreted (no variables, globbing or escapes): the result is passed to `Process` as an array, never
/// through a shell.
///
/// A leading em/en dash is turned back into `--`: macOS "smart dashes" can replace a typed `--` with `—`
/// (in text pasted from elsewhere, too), and no CLI flag ever starts with one.
enum TaskArgumentLines {
    static func parse(_ text: String) -> [String] {
        var arguments: [String] = []
        var current = ""
        var inToken = false
        var quote: Character?
        for ch in text {
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch
                inToken = true
            } else if ch.isWhitespace {
                if inToken { arguments.append(current); current = ""; inToken = false }
            } else {
                current.append(ch)
                inToken = true
            }
        }
        if inToken { arguments.append(current) }
        return arguments.map(fixSmartDash)
    }

    static func format(_ arguments: [String]) -> String {
        arguments.map { arg in
            if arg.isEmpty { return "\"\"" }
            guard arg.contains(where: { $0.isWhitespace || $0 == "\"" || $0 == "'" }) else { return arg }
            return arg.contains("\"") ? "'\(arg)'" : "\"\(arg)\""
        }
        .joined(separator: " ")
    }

    private static func fixSmartDash(_ arg: String) -> String {
        guard let first = arg.first, first == "\u{2014}" || first == "\u{2013}" else { return arg }
        return "--" + arg.dropFirst().drop(while: { $0 == "-" })
    }
}

/// Formats a next-fire date: "Today 05:30 · in 42m", "Tomorrow 05:30 · in 13h 58m", "Tue 05:30 · in 3d 2h".
enum TaskNextRunText {
    static func describe(next: Date, now: Date, calendar: Calendar) -> String {
        "\(dayLabel(for: next, now: now, calendar: calendar)) \(timeLabel(for: next, calendar: calendar)) · \(countdown(from: now, to: next))"
    }

    static func dayLabel(for date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        return Weekday(calendarWeekday: calendar.component(.weekday, from: date))?.shortName ?? ""
    }

    static func timeLabel(for date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return TimeOfDay(hour: components.hour ?? 0, minute: components.minute ?? 0).formatted
    }

    /// Whole minutes, rounded up (a run 30 s away is "in 1m", never "in 0m").
    static func countdown(from now: Date, to date: Date) -> String {
        let minutes = max(0, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
        let days = minutes / 1440
        let hours = (minutes % 1440) / 60
        let mins = minutes % 60
        if days > 0 { return hours > 0 ? "in \(days)d \(hours)h" : "in \(days)d" }
        if hours > 0 { return "in \(hours)h \(mins)m" }
        return "in \(mins)m"
    }
}

// MARK: - Open panels

/// File pickers. `NSOpenPanel` is AppKit's standard Open dialog; `runModal()` blocks until the user picks or
/// cancels, which is fine for a settings window (the app isn't sandboxed, so any chosen path is readable later).
@MainActor
enum TaskFilePanels {
    static func chooseFolder(startingAt path: String?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the working directory for this task."
        if let path, !path.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Only `.app` bundles are selectable (`UTType.application`); starts in /Applications.
    static func chooseApplication(current: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.prompt = "Choose"
        panel.message = "Choose the application to open."
        let start = current.isEmpty ? "/Applications" : (current as NSString).deletingLastPathComponent
        panel.directoryURL = URL(fileURLWithPath: start, isDirectory: true)
        return panel.runModal() == .OK ? panel.url : nil
    }
}
