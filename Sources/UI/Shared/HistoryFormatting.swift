import SwiftUI

/// Formatting shared by the History page and the menu bar popover.
///
/// Times are always 24h and zero-padded ("05:30", "05:30:12"), built from calendar components rather than a
/// locale `DateFormatter`, so they match `TimeOfDay.formatted` regardless of the user's 12/24h preference.
enum HistoryFormat {
    /// "05:30".
    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return TimeOfDay(hour: c.hour ?? 0, minute: c.minute ?? 0).formatted
    }

    /// "05:30:12".
    static func clockWithSeconds(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    /// "4 Dec 05:30" (day/month order follows the locale), used in list rows.
    static func shortDateTime(_ date: Date, calendar: Calendar = .current) -> String {
        "\(date.formatted(.dateTime.day().month(.abbreviated))) \(clock(date, calendar: calendar))"
    }

    /// "Thu, 4 Dec 2026 05:30:12", used in the detail pane.
    static func longDateTime(_ date: Date, calendar: Calendar = .current) -> String {
        let day = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
        return "\(day) \(clockWithSeconds(date, calendar: calendar))"
    }

    /// "0.4s", "12s", "2m 05s", "1h 02m".
    static func duration(_ interval: TimeInterval) -> String {
        let seconds = max(0, interval)
        if seconds < 10 { return String(format: "%.1fs", seconds) }
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total)s" }
        if total < 3600 { return String(format: "%dm %02ds", total / 60, total % 60) }
        return String(format: "%dh %02dm", total / 3600, (total % 3600) / 60)
    }

    static func trigger(_ trigger: RunTrigger) -> String {
        switch trigger {
        case .scheduled: "Scheduled"
        case .manual: "Manual"
        }
    }

    /// Plain-text dump of a run for the clipboard: a short header, then error, stdout and stderr, each labelled.
    static func copyText(for record: RunRecord, calendar: Calendar = .current) -> String {
        var parts = ["\(record.taskName): \(record.status.displayName) (\(trigger(record.trigger).lowercased()), "
            + "started \(longDateTime(record.startedAt, calendar: calendar)), \(duration(record.duration)))"]
        if let code = record.exitCode { parts[0] += ", exit code \(code)" }
        func section(_ title: String, _ text: String?) {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            parts.append("--- \(title) ---\n\(text.trimmingCharacters(in: .newlines))")
        }
        section("error", record.errorMessage)
        section("stdout", record.stdout)
        section("stderr", record.stderr)
        if parts.count == 1 { parts.append("(no output)") }
        return parts.joined(separator: "\n\n") + "\n"
    }
}

extension RunStatus {
    /// Status color: mint for success, coral for failures (incl. "no network"), muted for other skips.
    var historyTint: Color {
        if self == .success { return Theme.Colors.success }
        if isFailure { return Theme.Colors.failure }
        return Theme.Colors.textSecondary
    }
}
