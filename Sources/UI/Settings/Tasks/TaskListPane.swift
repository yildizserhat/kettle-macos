import SwiftUI

/// Left pane of the Tasks page: the stored tasks (sorted by time) and an "Add" button.
struct TaskListPane: View {
    let tasks: [ScheduledTask]
    let selectedID: UUID?
    /// The selected task's id while its draft has unsaved changes (shows a dot on that row).
    let unsavedID: UUID?
    let runningIDs: Set<UUID>
    let canAdd: Bool
    let onSelect: (UUID) -> Void
    let onAdd: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: Theme.Spacing.xxs) {
                    ForEach(tasks) { task in
                        TaskListRow(
                            task: task,
                            isSelected: task.id == selectedID,
                            isRunning: runningIDs.contains(task.id),
                            hasUnsavedChanges: task.id == unsavedID
                        ) {
                            onSelect(task.id)
                        }
                    }
                }
                .padding(Theme.Spacing.xs)
            }

            Divider().overlay(Theme.Colors.border)

            HStack(spacing: Theme.Spacing.s) {
                Button(action: onAdd) {
                    Label("Add", systemImage: "plus")
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(.subtle)
                .disabled(!canAdd)
                .help("Add a task")
                .accessibilityLabel("Add task")
                Spacer(minLength: 0)
                Text(tasks.count == 1 ? "1 task" : "\(tasks.count) tasks")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .lineLimit(1)
            }
            .padding(Theme.Spacing.s)
        }
        .background(
            RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius, style: .continuous)
                .fill(Theme.Colors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius, style: .continuous)
                .strokeBorder(Theme.Colors.border, lineWidth: Theme.Metrics.borderWidth)
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius, style: .continuous))
    }
}

/// One task: time, action icon, name, days. Disabled tasks are dimmed; a running task shows a play badge.
struct TaskListRow: View {
    let task: ScheduledTask
    let isSelected: Bool
    let isRunning: Bool
    let hasUnsavedChanges: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Theme.Spacing.s) {
                Image(systemName: task.action.kind.symbolName)
                    .font(Theme.Fonts.callout)
                    .foregroundStyle(Theme.Colors.accent)
                    .frame(width: 18)
                    .padding(.top, Theme.Spacing.xxs)
                    .accessibilityLabel(task.action.kind.displayName)

                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    HStack(spacing: Theme.Spacing.xs) {
                        Text(task.schedule.time.formatted)
                            .font(Theme.Fonts.time)
                            .foregroundStyle(Theme.Colors.textPrimary)
                        if task.wakesMac && task.isEnabled {
                            Image(systemName: "alarm.fill")
                                .font(Theme.Fonts.caption)
                                .foregroundStyle(Theme.Colors.highlight)
                                .accessibilityLabel("Wakes the Mac")
                                .help("Wakes the Mac")
                        }
                        if isRunning {
                            Image(systemName: "play.circle.fill")
                                .font(Theme.Fonts.caption)
                                .foregroundStyle(Theme.Colors.highlight)
                                .accessibilityLabel("Running")
                                .help("Running now")
                        }
                        Spacer(minLength: 0)
                        if hasUnsavedChanges {
                            Circle()
                                .fill(Theme.Colors.warning)
                                .frame(width: 6, height: 6)
                                .accessibilityLabel("Unsaved changes")
                                .help("Unsaved changes")
                        }
                    }
                    Text(task.name.isEmpty ? "Untitled" : task.name)
                        .font(Theme.Fonts.body)
                        .foregroundStyle(Theme.Colors.textPrimary)
                        .lineLimit(1)
                    Text(task.isEnabled ? task.schedule.weekdays.summary : "\(task.schedule.weekdays.summary) · Off")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, Theme.Spacing.xs + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(task.isEnabled ? 1 : 0.55)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius, style: .continuous)
                        .fill(Theme.Colors.surfaceRaised)
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius, style: .continuous)
                                .strokeBorder(Theme.Colors.accent.opacity(0.45), lineWidth: Theme.Metrics.borderWidth)
                        )
                } else if isHovered {
                    RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius, style: .continuous)
                        .fill(Theme.Colors.hover)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(task.isEnabled ? "" : "Disabled")
    }
}
