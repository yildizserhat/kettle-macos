import SwiftUI

/// Entry point. A menu-bar-only app: `LSUIElement = YES` in Info.plist hides the Dock icon, and the only
/// SwiftUI scene is the `MenuBarExtra`. The Settings window is an AppKit-managed `NSWindow`
/// (see `SettingsWindowController`) because SwiftUI's `Window`/`Settings` scenes are awkward in agent apps
/// on macOS 14 (they may open at launch and don't come to the front without an explicit activation).
@main
struct MainApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            PopoverView()
                .environment(appDelegate.appState)
                .environment(\.showSettings, ShowSettingsAction { [appDelegate] section in
                    appDelegate.showSettings(section)
                })
                .preferredColorScheme(.dark)
        } label: {
            MenuBarLabel(appState: appDelegate.appState)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Opens the Settings window, optionally on a given section. Injected through the environment.
struct ShowSettingsAction: Sendable {
    let handler: @MainActor @Sendable (SettingsSection?) -> Void

    @MainActor
    func callAsFunction(_ section: SettingsSection? = nil) { handler(section) }
}

extension EnvironmentValues {
    @Entry var showSettings = ShowSettingsAction { _ in }
}
