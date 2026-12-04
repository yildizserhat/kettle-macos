import Foundation

enum RunTrigger: String, Codable, Sendable {
    case scheduled, manual
}

enum RunStatus: String, Codable, CaseIterable, Sendable {
    case success, failed, timedOut, skippedMissed, skippedPaused, skippedNoNetwork

    var isFailure: Bool {
        switch self {
        case .failed, .timedOut, .skippedNoNetwork: true
        case .success, .skippedMissed, .skippedPaused: false
        }
    }

    var isSkipped: Bool {
        switch self {
        case .skippedMissed, .skippedPaused, .skippedNoNetwork: true
        default: false
        }
    }

    var displayName: String {
        switch self {
        case .success: "Success"
        case .failed: "Failed"
        case .timedOut: "Timed out"
        case .skippedMissed: "Skipped (missed)"
        case .skippedPaused: "Skipped (paused)"
        case .skippedNoNetwork: "Skipped (no network)"
        }
    }

    var symbolName: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        case .timedOut: "clock.badge.xmark"
        case .skippedMissed: "forward.end.circle"
        case .skippedPaused: "pause.circle"
        case .skippedNoNetwork: "wifi.slash"
        }
    }
}

/// One entry in history.jsonl. One record per run; retries are folded into `attempts`.
struct RunRecord: Codable, Hashable, Identifiable, Sendable {
    /// Max bytes of stdout/stderr kept per record.
    static let maxOutputBytes = 16 * 1024

    var id: UUID = UUID()
    var taskId: UUID
    var taskName: String
    var trigger: RunTrigger
    /// The schedule slot this run belongs to (nil for manual runs).
    var scheduledFor: Date?
    var startedAt: Date
    var finishedAt: Date
    var status: RunStatus
    var attempts: Int
    var exitCode: Int32?
    var stdout: String?
    var stderr: String?
    var errorMessage: String?

    var duration: TimeInterval { finishedAt.timeIntervalSince(startedAt) }

    /// First non-empty line of the error/output, for notifications and list rows.
    var summaryLine: String? {
        for text in [errorMessage, stderr, stdout] {
            if let line = text?.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) {
                return line
            }
        }
        return nil
    }
}

extension String {
    /// Truncates to at most `maxBytes` UTF-8 bytes (on a character boundary), appending a marker if cut.
    func truncatedUTF8(maxBytes: Int = RunRecord.maxOutputBytes) -> String {
        guard utf8.count > maxBytes else { return self }
        let marker = "\n…[truncated]"
        let budget = max(0, maxBytes - marker.utf8.count)
        var result = ""
        var used = 0
        for ch in self {
            let n = String(ch).utf8.count
            if used + n > budget { break }
            result.append(ch)
            used += n
        }
        return result + marker
    }
}
