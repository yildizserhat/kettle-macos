import Foundation
import UserNotifications

/// Posts a local notification (used by `NotifyAction`; tests use a fake).
protocol NotificationPosting: Sendable {
    /// `userInfo` is `[String: String]` so it stays `Sendable`.
    func post(title: String, body: String, userInfo: [String: String]) async throws
}

enum NotificationError: LocalizedError, Equatable {
    case notAuthorized

    var errorDescription: String? {
        switch self {
        case .notAuthorized: "Notifications are turned off for \(AppInfo.name) in System Settings → Notifications."
        }
    }
}

/// What to show for a finished run (pure, so the rules are unit-tested).
struct RunNotificationContent: Equatable, Sendable {
    static let runIdKey = "runId"
    static let taskIdKey = "taskId"

    var title: String
    var body: String
    var userInfo: [String: String]

    /// failures (incl. "skipped: no network") notify if `notifyOnFailure`; successes if `notifyOnSuccess`;
    /// other skips (missed / paused) never notify.
    static func shouldNotify(status: RunStatus, task: ScheduledTask) -> Bool {
        if status.isFailure { return task.notifyOnFailure }
        if status == .success { return task.notifyOnSuccess }
        return false
    }

    /// Title = "<task name> — <status>", body = first line of the error/output (or the status if there's none).
    init(record: RunRecord) {
        title = "\(record.taskName) — \(record.status.displayName)"
        body = record.summaryLine ?? record.status.displayName
        userInfo = [Self.runIdKey: record.id.uuidString, Self.taskIdKey: record.taskId.uuidString]
    }
}

/// Local notifications via `UNUserNotificationCenter`.
///
/// The app must call `install()` once at launch (sets the delegate: needed both to show banners while the app is
/// active, which macOS otherwise suppresses, and to receive clicks) and `requestAuthorizationIfNeeded()` on first
/// launch. Clicking a run notification calls `onOpenRun(runId)`.
///
/// In unit tests every call is a no-op: `UNUserNotificationCenter.current()` needs a real app bundle and could
/// show a permission prompt.
@MainActor
final class NotificationService: NSObject, NotificationPosting, RunNotifying {
    /// Called on the main actor when the user clicks a run notification.
    var onOpenRun: (@MainActor (UUID) -> Void)?

    private let isEnabled: Bool

    init(onOpenRun: (@MainActor (UUID) -> Void)? = nil, isEnabled: Bool = !AppInfo.isRunningTests) {
        self.onOpenRun = onOpenRun
        self.isEnabled = isEnabled
        super.init()
    }

    /// Fetched lazily: never touched in tests.
    private var center: UNUserNotificationCenter? { isEnabled ? UNUserNotificationCenter.current() : nil }

    /// Becomes the notification center's delegate. Call once at launch, before any notification can be clicked.
    func install() {
        center?.delegate = self
    }

    /// Shows the system permission prompt if the user hasn't decided yet. Returns whether alerts are allowed.
    @discardableResult
    func requestAuthorizationIfNeeded() async -> Bool {
        guard let center else { return false }
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        case .notDetermined:
            do {
                return try await center.requestAuthorization(options: [.alert, .sound])
            } catch {
                Log.app.error("Notification authorization request failed: \(error.localizedDescription, privacy: .public)")
                return false
            }
        @unknown default:
            return false
        }
    }

    func post(title: String, body: String, userInfo: [String: String]) async throws {
        guard let center else { return }
        if await center.notificationSettings().authorizationStatus == .denied {
            throw NotificationError.notAuthorized
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = userInfo
        // nil trigger = deliver immediately.
        try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func notifyRunFinished(_ record: RunRecord, task: ScheduledTask) async {
        guard RunNotificationContent.shouldNotify(status: record.status, task: task) else { return }
        let content = RunNotificationContent(record: record)
        do {
            try await post(title: content.title, body: content.body, userInfo: content.userInfo)
        } catch {
            Log.app.error("Couldn't post run notification: \(error.localizedDescription, privacy: .public)")
        }
    }

    fileprivate func handleClick(runId: UUID) {
        onOpenRun?(runId)
    }
}

// The delegate callbacks arrive on an arbitrary queue, so they're `nonisolated`; they extract plain values and
// hop to the main actor. (The completion-handler variants are used: the async ones have had executor-isolation
// crashes under Swift 6.)
extension NotificationService: UNUserNotificationCenterDelegate {
    /// Without this, macOS doesn't show banners for an app that is currently active.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let runId = (response.notification.request.content.userInfo[RunNotificationContent.runIdKey] as? String)
            .flatMap(UUID.init(uuidString:))
        completionHandler()
        guard let runId, response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        Task { @MainActor in self.handleClick(runId: runId) }
    }
}
