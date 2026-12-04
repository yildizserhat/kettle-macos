import AppKit
import SwiftUI

/// Owns the single Settings window (one window, sidebar navigation, ~720×520, resizable).
///
/// Why AppKit: an agent app (`LSUIElement`) is never "active" on its own, so a window opened from the
/// menu bar would appear behind other apps. We create the window once, reuse it, and call
/// `NSApp.activate()` before ordering it front.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let appState: AppState
    private var window: NSWindow?

    init(appState: AppState) {
        self.appState = appState
    }

    func show(section: SettingsSection?) {
        if let section { appState.router.selection = section }
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        Log.ui.debug("Settings shown: \(section?.rawValue ?? "-", privacy: .public)")
    }

    private func makeWindow() -> NSWindow {
        let root = SettingsView()
            .environment(appState)
            .preferredColorScheme(.dark)
        let hosting = NSHostingController(rootView: root)
        // Only let SwiftUI dictate the minimum size; the user can resize freely above it.
        hosting.sizingOptions = [.minSize]

        let window = SettingsWindow(contentViewController: hosting)
        window.title = "\(AppInfo.name) Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: Theme.Metrics.settingsWidth, height: Theme.Metrics.settingsHeight))
        window.center()
        window.setFrameAutosaveName("SettingsWindow")
        window.delegate = self
        return window
    }
}

/// The Settings window handles the standard editing shortcuts itself.
///
/// Why: AppKit normally turns ⌘C/⌘V/… into actions through the app's main menu. In a menu-bar-only app
/// (`LSUIElement`) SwiftUI owns and rebuilds that (invisible) main menu without an Edit menu, so text fields
/// would get no copy/paste at all. Here the key equivalents are sent straight down the responder chain
/// (the focused text field/editor first), which works no matter what the main menu contains.
final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard event.type == .keyDown, flags.contains(.command),
              let key = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }
        let shift = flags.contains(.shift)
        let action: Selector? = switch (key, shift) {
        case ("x", false): #selector(NSText.cut(_:))
        case ("c", false): #selector(NSText.copy(_:))
        case ("v", false): #selector(NSText.paste(_:))
        case ("a", false): #selector(NSText.selectAll(_:))
        case ("z", false): Selector(("undo:"))
        case ("z", true): Selector(("redo:"))
        case ("w", false): #selector(NSWindow.performClose(_:))
        default: nil
        }
        // Let SwiftUI's own shortcuts (e.g. ⌘S = Save) run first; fall back to the editing actions.
        if super.performKeyEquivalent(with: event) { return true }
        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return false
    }
}
