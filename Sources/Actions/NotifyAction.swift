import Foundation

/// Posts a local notification with a custom title/body.
struct NotifyAction: TaskActionRunner {
    var notifier: any NotificationPosting

    func run(_ task: ScheduledTask, timeout: TimeInterval) async -> ActionOutcome {
        guard case .notify(let config) = task.action else { return .failure("Not a notification task") }
        do {
            try await notifier.post(title: config.title, body: config.body, userInfo: ["taskId": task.id.uuidString])
            return .success()
        } catch {
            return .failure("Couldn't post notification: \(error.localizedDescription)")
        }
    }
}
