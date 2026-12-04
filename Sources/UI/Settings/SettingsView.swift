import SwiftUI

/// Settings window root: sidebar + detail page.
struct SettingsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var router = appState.router
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $router.selection) { section in
                Label(section.title, systemImage: section.symbolName)
                    .font(Theme.Fonts.body)
                    .tag(section)
            }
            .scrollContentBackground(.hidden)
            .background(NightBackground(stars: true))
            .navigationSplitViewColumnWidth(Theme.Metrics.sidebarWidth)
        } detail: {
            ZStack {
                NightBackground()
                page(for: router.selection ?? .tasks)
            }
        }
        .tint(Theme.Colors.accent)
        .frame(minWidth: Theme.Metrics.settingsMinWidth, minHeight: Theme.Metrics.settingsMinHeight)
    }

    @ViewBuilder
    private func page(for section: SettingsSection) -> some View {
        switch section {
        case .tasks: TasksSettingsView()
        case .general: GeneralSettingsView()
        case .about: AboutSettingsView()
        }
    }
}

/// Scrollable page scaffold with a header, used by every settings page.
struct SettingsPage<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                PageHeader(title: title, subtitle: subtitle)
                content
            }
            .padding(Theme.Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Theme.Colors.textPrimary)
    }
}

/// Placeholder card for pages that arrive in later milestones.
struct ComingSoonCard: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.Fonts.body)
            .foregroundStyle(Theme.Colors.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .themedCard()
    }
}
