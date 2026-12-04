import Foundation

extension AppState {
    /// Creates `ScheduledTask.newDefault()`, saves it, and opens Settings → Tasks with it selected.
    ///
    /// Used by the popover's empty state ("Add your first task"). The task is saved immediately (enabled, so it
    /// is scheduled right away) and the editor shows it, exactly like the Tasks page's "+" button.
    /// If tasks.json is read-only nothing is added; Settings still opens and shows the read-only banner.
    /// - Returns: the new task, or nil when nothing could be added.
    @discardableResult
    func addTaskAndShowEditor() -> ScheduledTask? {
        let task = addNewDefaultTask()
        if let task { router.focusedTaskID = task.id }
        showSettings(.tasks)
        return task
    }

    /// Adds a fresh default task to the store. Returns nil when the store is read-only (`add` would be a no-op).
    func addNewDefaultTask(now: Date = Date()) -> ScheduledTask? {
        guard !taskStore.isReadOnly else { return nil }
        let task = ScheduledTask.newDefault(now: now)
        taskStore.add(task)
        return taskStore.task(id: task.id)
    }
}
