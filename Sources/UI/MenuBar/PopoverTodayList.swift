import SwiftUI

/// "Today" section of the popover: one row per task scheduled today, in time order.
struct PopoverTodayList: View {
    let items: [TodayItem]
    let runNow: (ScheduledTask) -> Void
    let openRun: (RunRecord) -> Void

    /// Above this many rows the list scrolls instead of growing the popover.
    static let maxVisibleRows = 6
    static let rowHeight: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            SectionLabel(text: "Today")
                .padding(.horizontal, Theme.Spacing.xs)
            Group {
                if items.count > Self.maxVisibleRows {
                    // A fixed height (not maxHeight): a ScrollView always takes all the height it's offered,
                    // and the MenuBarExtra window sizes itself to the content.
                    ScrollView { rows }
                        .frame(height: Self.rowHeight * (CGFloat(Self.maxVisibleRows) + 0.5))
                } else {
                    rows
                }
            }
            .themedCard(padding: Theme.Spacing.xs)
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                PopoverTodayRow(item: item, runNow: { runNow(item.task) }, openRun: openRun)
                    .frame(height: Self.rowHeight)
            }
        }
    }
}

/// One task in the "Today" list. Finished rows open History on that run; "Run now" appears on hover
/// (and is always available to VoiceOver as a named action).
struct PopoverTodayRow: View {
    let item: TodayItem
    let runNow: () -> Void
    let openRun: (RunRecord) -> Void

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var record: RunRecord? {
        if case .finished(let record) = item.state { return record }
        return nil
    }

    private var isRunning: Bool { item.state == .running }
    private static let statusWidth: CGFloat = 18

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Text(HistoryFormat.clock(item.time))
                .font(Theme.Fonts.time)
                .foregroundStyle(Theme.Colors.textSecondary)
            Image(systemName: item.task.action.kind.symbolName)
                .font(Theme.Fonts.callout)
                .foregroundStyle(Theme.Colors.accent)
                .frame(width: 16)
            Text(item.task.name)
                .font(Theme.Fonts.body)
                .foregroundStyle(Theme.Colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: Theme.Spacing.xs)
            statusIcon
                .frame(width: Self.statusWidth)
        }
        .padding(.horizontal, Theme.Spacing.s)
        // Overlaid (not in the HStack) so the name keeps its full width until the pointer is over the row.
        .overlay(alignment: .trailing) {
            if isHovering && !isRunning {
                Button("Run now", action: runNow)
                    .buttonStyle(.subtle)
                    .padding(.trailing, Theme.Spacing.s * 2 + Self.statusWidth)
            }
        }
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius, style: .continuous)
                .fill(Theme.Colors.hover.opacity(isHovering ? 1 : 0))
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : Theme.Motion.hover) { isHovering = hovering }
        }
        .onTapGesture {
            if let record { openRun(record) }
        }
        .help(record.map { "\($0.status.displayName) — click to see the run in History" } ?? "")
        // One VoiceOver element per row, with the hover-only button exposed as a named action.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(HistoryFormat.clock(item.time)), \(item.task.name), \(item.task.action.kind.displayName), \(statusText)")
        .accessibilityAddTraits(record != nil ? .isButton : [])
        .accessibilityAction {
            if let record { openRun(record) }
        }
        .accessibilityAction(named: "Run now") {
            if !isRunning { runNow() }
        }
    }

    private var statusText: String {
        switch item.state {
        case .pending: "pending"
        case .notRun: "didn't run"
        case .running: "running"
        case .finished(let record): record.status.displayName
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch item.state {
        case .pending:
            Image(systemName: "circle.dotted")
                .foregroundStyle(Theme.Colors.textSecondary)
                .help("Pending")
        case .notRun:
            Image(systemName: "minus.circle")
                .foregroundStyle(Theme.Colors.textSecondary)
                .help("Didn't run at this time today")
        case .running:
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundStyle(Theme.Colors.accent)
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                .help("Running")
        case .finished(let record):
            Image(systemName: record.status.symbolName)
                .foregroundStyle(record.status.historyTint)
                .help(record.status.displayName)
        }
    }
}
