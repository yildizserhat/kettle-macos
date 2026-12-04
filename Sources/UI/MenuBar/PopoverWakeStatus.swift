import SwiftUI

/// Popover chip for automatic wakes (shown only when some task has "Wake Mac" on):
/// "Mac wakes Tue 05:58", or a warning that the one-time setup is still needed.
struct PopoverWakeChip: View {
    let wake: WakeManager
    let openSetup: () -> Void

    var body: some View {
        switch wake.access {
        case .notSetUp:
            Button(action: openSetup) {
                StatusChip(text: "Waking not allowed yet", systemImage: "exclamationmark.triangle.fill", tint: Theme.Colors.warning)
            }
            .buttonStyle(.plain)
            .help("Open Tasks and turn “Wake Mac” on again to allow it")
        case .authorized:
            if let next = wake.nextWake {
                StatusChip(text: "Mac wakes \(Self.format(next))", systemImage: "alarm.fill", tint: Theme.Colors.highlight)
            } else {
                StatusChip(text: "No wake scheduled", systemImage: "alarm", tint: Theme.Colors.textSecondary)
            }
        case .unknown:
            EmptyView()
        }
    }

    /// "05:58" today, "Tue 05:58" otherwise (24h).
    static func format(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = TimeOfDay(hour: calendar.component(.hour, from: date), minute: calendar.component(.minute, from: date)).formatted
        if calendar.isDate(date, inSameDayAs: now) { return time }
        let weekday = Weekday(calendarWeekday: calendar.component(.weekday, from: date))?.shortName ?? ""
        return "\(weekday) \(time)"
    }
}
