import SwiftUI

/// Settings → Tasks: task list on the left, editor for the selected task on the right.
///
/// ## Editing model
/// The editor works on a local **draft** copy of the selected task; nothing is written until "Save" (⌘S).
/// "Revert" restores the stored version. `baseline` is the stored version the draft started from, so
/// "unsaved changes" is simply `draft != baseline`.
///
/// ## Leaving a task with unsaved changes
/// Every selection change (row click, "+", duplicate, delete, deep link via `router.focusedTaskID`) goes through
/// `proceed(_:)`:
/// - a **valid** draft is saved automatically, then the switch happens (no prompt; editing then clicking
///   another task is the common case and the change was valid);
/// - an **invalid** draft can't be saved, so a confirmation asks whether to discard it or keep editing.
/// Leaving the page (another sidebar section) follows the same rule, except an invalid draft is dropped, because
/// a disappearing view can't keep the user on the page.
struct TasksSettingsView: View {
    @Environment(AppState.self) private var appState

    @State private var selectedID: UUID?
    @State private var draft: ScheduledTask?
    @State private var baseline: ScheduledTask?
    /// Waiting for "Discard / Keep editing" because the draft is invalid.
    @State private var pendingAction: PageAction?
    @State private var isConfirmingDelete = false

    private enum PageAction: Equatable {
        case select(UUID?)
        case add
    }

    private var store: TaskStore { appState.taskStore }

    private var hasUnsavedChanges: Bool {
        guard let draft, let baseline else { return false }
        return draft != baseline
    }

    private var canSave: Bool {
        guard let draft else { return false }
        return hasUnsavedChanges && draft.isValid && !store.isReadOnly
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            PageHeader(title: "Tasks", subtitle: "What runs, and when. Tasks only run while \(AppInfo.name) is running.")

            if let message = store.lastError {
                TaskStoreBanner(message: message, isReadOnly: store.isReadOnly)
            }

            if store.tasks.isEmpty {
                emptyState
            } else {
                GeometryReader { proxy in
                    HStack(alignment: .top, spacing: Theme.Spacing.m) {
                        TaskListPane(
                            tasks: store.sortedTasks,
                            selectedID: selectedID,
                            unsavedID: hasUnsavedChanges ? selectedID : nil,
                            runningIDs: appState.scheduler.runningTaskIDs,
                            canAdd: !store.isReadOnly,
                            onSelect: { proceed(.select($0)) },
                            onAdd: { proceed(.add) }
                        )
                        .frame(width: Self.listWidth(available: proxy.size.width))

                        editorPane
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                }
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Theme.Colors.textPrimary)
        .onAppear {
            if let focus = appState.router.focusedTaskID { consumeFocus(focus) }
            if selectedID == nil { load(store.sortedTasks.first?.id) }
        }
        .onChange(of: appState.router.focusedTaskID) { _, focus in
            if let focus { consumeFocus(focus) }
        }
        .onChange(of: store.tasks) { reconcileWithStore() }
        .onDisappear {
            if canSave { save() }
        }
        .confirmationDialog(
            "Discard unsaved changes?",
            isPresented: Binding(get: { pendingAction != nil }, set: { if !$0 { pendingAction = nil } }),
            titleVisibility: .visible,
            presenting: pendingAction
        ) { action in
            // `presenting:` hands the action to the button, so it survives the dialog clearing `pendingAction`.
            Button("Discard Changes", role: .destructive) { discardAndContinue(with: action) }
            Button("Keep Editing", role: .cancel) { pendingAction = nil }
        } message: { _ in
            Text("“\(baseline?.name ?? "This task")” has changes that can't be saved yet: "
                + (draft?.validationErrors.first ?? ""))
        }
    }

    /// ~210pt for the list, but it gives way (down to 150pt) so the editor keeps the ~250pt its weekday
    /// toggles and presets need when the window is at its minimum width.
    private static func listWidth(available: CGFloat) -> CGFloat {
        min(210, max(150, available - Theme.Spacing.m - 250))
    }

    // MARK: Editor pane

    @ViewBuilder
    private var editorPane: some View {
        if let current = draft {
            VStack(spacing: Theme.Spacing.s) {
                commandBar(for: current)
                ScrollView {
                    TaskRunsSection(taskID: current.id)
                        .id(current.id)
                        .padding(.bottom, Theme.Spacing.s)
                    TaskEditorForm(
                        draft: Binding(get: { draft ?? current }, set: { draft = $0 }),
                        isPaused: appState.isPaused
                    )
                    .disabled(store.isReadOnly)
                    .padding(.bottom, Theme.Spacing.s)
                }
                .scrollIndicators(.automatic)
                saveBar(for: current)
            }
            // A fresh editor per task, so per-task UI state (Advanced expanded, argument text) doesn't leak.
            .id(current.id)
        } else {
            Text("Select a task to edit it.")
                .font(Theme.Fonts.body)
                .foregroundStyle(Theme.Colors.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Run now · Duplicate · Delete. Run now and Duplicate act on the **saved** task, so they wait for a save.
    private func commandBar(for task: ScheduledTask) -> some View {
        let stored = store.task(id: task.id)
        let isRunning = appState.scheduler.isRunning(task.id)
        return HStack(spacing: Theme.Spacing.xs) {
            Button {
                if let stored { appState.runNow(stored) }
            } label: {
                Label(isRunning ? "Running…" : "Run now", systemImage: isRunning ? "hourglass" : "play.fill")
            }
            .buttonStyle(.subtle)
            .disabled(stored == nil || isRunning || hasUnsavedChanges)
            .help(hasUnsavedChanges ? "Save first: Run now runs the saved version." : "Run this task now, ignoring its schedule.")

            Spacer(minLength: 0)

            Button {
                if let copy = store.duplicate(id: task.id) { load(copy.id) }
            } label: {
                Image(systemName: "plus.square.on.square")
            }
            .buttonStyle(.subtle)
            .disabled(stored == nil || hasUnsavedChanges || store.isReadOnly)
            .help(hasUnsavedChanges ? "Save first: Duplicate copies the saved version." : "Duplicate")
            .accessibilityLabel("Duplicate task")

            Button {
                isConfirmingDelete = true
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.subtle)
            .disabled(store.isReadOnly)
            .help("Delete…")
            .accessibilityLabel("Delete task")
            .confirmationDialog(
                "Delete “\(baseline?.name ?? task.name)”?",
                isPresented: $isConfirmingDelete,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) { delete(task.id) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The task stops running. This can't be undone.")
            }
        }
    }

    private func saveBar(for task: ScheduledTask) -> some View {
        let errors = task.validationErrors
        return VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            if !errors.isEmpty {
                TaskValidationList(errors: errors)
            }
            HStack(spacing: Theme.Spacing.s) {
                if hasUnsavedChanges {
                    Text("Unsaved changes")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button("Revert") { draft = baseline }
                    .buttonStyle(.subtle)
                    .disabled(!hasUnsavedChanges)
                    .help("Discard changes and restore the saved task")
                Button("Save") { save() }
                    .buttonStyle(.accent)
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!canSave)
                    .help(errors.isEmpty ? "Save (⌘S)" : "Fix the problems above to save")
            }
        }
        .padding(.top, Theme.Spacing.xs)
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.m) {
            Image(systemName: "moon.stars")
                .font(Theme.Fonts.largeTitle)
                .foregroundStyle(Theme.Colors.highlight)
                .accessibilityHidden(true)
            Text("No tasks yet")
                .font(Theme.Fonts.title)
                .foregroundStyle(Theme.Colors.textPrimary)
            Text("Add a task to warm up your AI tool (or run anything else) at a set time, even before you're awake.")
                .font(Theme.Fonts.callout)
                .foregroundStyle(Theme.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                proceed(.add)
            } label: {
                Label("Add your first task", systemImage: "plus")
            }
            .buttonStyle(.accent)
            .disabled(store.isReadOnly)
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: 360)
        .themedCard()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Selection & persistence

    private func consumeFocus(_ id: UUID) {
        appState.router.focusedTaskID = nil
        guard store.task(id: id) != nil else { return }   // stale id (task deleted meanwhile): keep the selection
        proceed(.select(id))
    }

    /// Applies the unsaved-changes policy (see the type's doc comment), then performs `action`.
    private func proceed(_ action: PageAction) {
        if case .select(let id) = action, id == selectedID { return }
        if hasUnsavedChanges {
            if canSave {
                save()
            } else {
                pendingAction = action
                return
            }
        }
        perform(action)
    }

    private func perform(_ action: PageAction) {
        pendingAction = nil
        switch action {
        case .select(let id):
            load(id)
        case .add:
            if let task = appState.addNewDefaultTask() { load(task.id) }
        }
    }

    private func discardAndContinue(with action: PageAction) {
        draft = baseline
        perform(action)
    }

    /// Shows `id` (nil = nothing) with a clean draft; ignores ids that aren't in the store.
    private func load(_ id: UUID?) {
        let task = id.flatMap { store.task(id: $0) }
        selectedID = task?.id
        baseline = task
        draft = task
    }

    private func save() {
        guard var task = draft, task.isValid, !store.isReadOnly else { return }
        task.normalizeForSaving()
        if store.task(id: task.id) != nil {
            store.update(task)
        } else {
            store.add(task)
        }
        // `update` stamps `updatedAt`, so re-read: the draft must equal what's stored to count as clean.
        load(task.id)
    }

    private func delete(_ id: UUID) {
        let sorted = store.sortedTasks
        var neighbor: UUID?
        if let index = sorted.firstIndex(where: { $0.id == id }) {
            neighbor = sorted.indices.contains(index + 1) ? sorted[index + 1].id
                : sorted.indices.contains(index - 1) ? sorted[index - 1].id : nil
        }
        store.delete(id: id)
        load(neighbor)
    }

    /// Keeps the selection and draft consistent when tasks change underneath (saves, deletes, reloads).
    private func reconcileWithStore() {
        guard let id = selectedID, let stored = store.task(id: id) else {
            // Nothing selected yet, or the selected task vanished (deleted elsewhere / file reloaded).
            load(store.sortedTasks.first?.id)
            return
        }
        guard stored != baseline else { return }
        if !hasUnsavedChanges { draft = stored }
        baseline = stored
    }
}

private extension ScheduledTask {
    /// Trims what's never meant to have surrounding whitespace before it's stored.
    mutating func normalizeForSaving() {
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .openURL(var config) = action {
            config.url = config.url.trimmingCharacters(in: .whitespacesAndNewlines)
            action = .openURL(config)
        }
    }
}
