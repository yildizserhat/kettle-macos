import SwiftUI

/// Menu bar popover, 340pt wide, height fits the content.
///
/// The subviews take plain values (`UpcomingRun?`, `WakeStatus?`, `[TodayItem]`) rather than `AppState`, so
/// each state can be rendered on its own; this view only reads `AppState` and wires the actions.
struct PopoverView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.showSettings) private var showSettings

    var body: some View {
        let hasTasks = !appState.taskStore.tasks.isEmpty
        let today = appState.todayItems()
        VStack(spacing: 0) {
            PopoverHeader(nextRun: appState.scheduler.nextRun, isPaused: appState.isPaused)
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                PopoverKeepAwake()
                if appState.wake.isWanted {
                    PopoverWakeChip(wake: appState.wake) { showSettings(.tasks) }
                }
                if !hasTasks {
                    PopoverEmptyState { appState.addTaskAndShowEditor() }
                } else if today.isEmpty {
                    PopoverNothingToday()
                } else {
                    PopoverTodayList(
                        items: today,
                        runNow: { appState.runNow($0) },
                        openRun: { appState.openHistory(focusing: $0.id) }
                    )
                }
            }
            .padding(Theme.Spacing.l)
            Rectangle()
                .fill(Theme.Colors.border)
                .frame(height: Theme.Metrics.borderWidth)
            PopoverFooter()
        }
        .frame(width: Theme.Metrics.popoverWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.backgroundGradient)
        .foregroundStyle(Theme.Colors.textPrimary)
        .tint(Theme.Colors.accent)
        // Opening the popover clears the menu bar's "last run failed" icon.
        .onAppear { appState.acknowledgeFailure() }
    }
}

/// App name + the big "Next: Morning · 05:30 · in 13h 58m" line over the starfield.
struct PopoverHeader: View {
    let nextRun: Scheduler.UpcomingRun?
    let isPaused: Bool

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Starfield()
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                HStack(spacing: Theme.Spacing.s) {
                    Image(systemName: "moon.stars.fill")
                        .foregroundStyle(Theme.Colors.highlight)
                        .accessibilityHidden(true)
                    Text(AppInfo.name)
                        .font(Theme.Fonts.title)
                }
                nextLine
            }
            .padding(Theme.Spacing.l)
        }
        .frame(maxWidth: .infinity, minHeight: Theme.Metrics.popoverHeaderHeight, alignment: .bottomLeading)
        .background(Theme.Colors.midnight)
    }

    @ViewBuilder
    private var nextLine: some View {
        if isPaused {
            HStack(spacing: Theme.Spacing.xs + 2) {
                Image(systemName: "pause.circle.fill")
                    .foregroundStyle(Theme.Colors.warning)
                    .accessibilityHidden(true)
                Text("Paused")
                    .font(Theme.Fonts.nextRun)
                    .foregroundStyle(Theme.Colors.textPrimary)
                Text("· scheduled runs are skipped")
                    .font(Theme.Fonts.callout)
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        } else if let nextRun {
            // Only this line re-renders on the countdown's schedule, not the whole popover.
            TimelineView(PopoverCountdown.Schedule(target: nextRun.date)) { context in
                PopoverNextRunLine(run: nextRun, now: context.date)
            }
            // A new target needs a new schedule; the identity change makes SwiftUI restart the timeline.
            .id(nextRun.date)
        } else {
            Text("No upcoming runs")
                .font(Theme.Fonts.nextRun)
                .foregroundStyle(Theme.Colors.textSecondary)
        }
    }
}

/// "Next: Morning · Tue 05:30 · in 13h 58m". The task name truncates first; time and countdown never do.
struct PopoverNextRunLine: View {
    let run: Scheduler.UpcomingRun
    let now: Date

    var body: some View {
        let when = PopoverCountdown.whenText(run.date, now: now)
        let remaining = PopoverCountdown.remainingText(until: run.date, now: now)
        HStack(spacing: 0) {
            Text("Next: \(run.taskName)")
                .lineLimit(1)
                .truncationMode(.tail)
            Text(" · \(when) · \(remaining)")
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(1)
        }
        .font(Theme.Fonts.nextRun)
        .foregroundStyle(Theme.Colors.highlight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Next run: \(run.taskName) at \(when), \(remaining)")
    }
}

/// No tasks at all.
struct PopoverEmptyState: View {
    let addTask: () -> Void

    var body: some View {
        VStack(spacing: Theme.Spacing.s) {
            Image(systemName: "sparkles")
                .font(Theme.Fonts.largeTitle)
                .foregroundStyle(Theme.Colors.highlight)
                .accessibilityHidden(true)
            Text("Nothing scheduled yet")
                .font(Theme.Fonts.headline)
            Text("Add a task and \(AppInfo.name) will run it quietly while you sleep.")
                .font(Theme.Fonts.callout)
                .foregroundStyle(Theme.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Add your first task", action: addTask)
                .buttonStyle(.accent)
                .padding(.top, Theme.Spacing.xs)
        }
        .frame(maxWidth: .infinity)
        .themedCard(padding: Theme.Spacing.l)
    }
}

/// Tasks exist, but none runs today (the header still shows the next one).
struct PopoverNothingToday: View {
    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "moon.zzz")
                .foregroundStyle(Theme.Colors.accent)
                .accessibilityHidden(true)
            Text("Nothing scheduled today")
                .font(Theme.Fonts.body)
                .foregroundStyle(Theme.Colors.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedCard()
    }
}

struct PopoverFooter: View {
    @Environment(AppState.self) private var appState
    @Environment(\.showSettings) private var showSettings

    var body: some View {
        @Bindable var appState = appState
        HStack(spacing: Theme.Spacing.m) {
            Toggle("Pause all", isOn: $appState.isPaused)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(Theme.Fonts.callout)
                .tint(Theme.Colors.highlight)
                .help("Skip all scheduled runs until resumed. Automatic wakes are cancelled while paused.")
            Spacer()
            Button("Settings…") { showSettings() }
                .keyboardShortcut(",", modifiers: .command)
            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
        }
        .buttonStyle(.subtle)
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.s + 2)
    }
}
