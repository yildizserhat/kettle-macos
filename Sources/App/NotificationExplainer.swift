import AppKit

/// Shown once on first launch, right before macOS's notification permission prompt, because the system prompt
/// itself can't say *why* the app wants to notify.
enum NotificationExplainer {
    @MainActor
    static func confirm() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Allow \(AppInfo.name) to notify you?"
        alert.informativeText = "\(AppInfo.name) runs your tasks while you're away. It posts a notification when a run fails (and on success, if you turn that on for a task), so you know your morning warm-up actually happened. macOS will ask you to confirm next."
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Not now")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}
