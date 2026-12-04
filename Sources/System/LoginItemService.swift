import Foundation
import Observation
import ServiceManagement

/// Our view of `SMAppService.Status`, so the UI doesn't depend on ServiceManagement directly.
enum LoginItemStatus: Equatable, Sendable {
    /// Registered and allowed: the app opens at login.
    case enabled
    /// Not registered (the default).
    case notRegistered
    /// Registered, but the user has to allow it in System Settings → General → Login Items.
    case requiresApproval
    /// macOS can't find the app bundle to register (e.g. running from a temporary or translocated location).
    case notFound

    init(_ status: SMAppService.Status) {
        switch status {
        case .enabled: self = .enabled
        case .notRegistered: self = .notRegistered
        case .requiresApproval: self = .requiresApproval
        case .notFound: self = .notFound
        @unknown default: self = .notFound
        }
    }

    /// Whether the toggle in General should show as on. `requiresApproval` counts as on: the user asked for it,
    /// macOS is just waiting for confirmation.
    var isOn: Bool { self == .enabled || self == .requiresApproval }

    var displayText: String {
        switch self {
        case .enabled: "Opens at login"
        case .notRegistered: "Off"
        case .requiresApproval: "Needs approval in System Settings → Login Items"
        case .notFound: "macOS can't find the app. Move it to /Applications and try again."
        }
    }
}

/// "Launch at login" (Settings → General).
///
/// `SMAppService.mainApp` (macOS 13+) registers the app bundle itself as a login item. It replaces the old
/// LaunchAgent-plist / helper-app approaches and needs no entitlement or helper. macOS records the
/// registration against the app's path and code signature, so a build launched from `build/` and the copy in
/// /Applications are different login items: register from the copy you actually use.
@MainActor
@Observable
final class LoginItemService {
    private(set) var status: LoginItemStatus

    init() {
        status = LoginItemStatus(SMAppService.mainApp.status)
    }

    /// Re-reads the status (call when General appears and when the app becomes active, since the user can change
    /// it in System Settings at any time).
    func refresh() {
        status = LoginItemStatus(SMAppService.mainApp.status)
    }

    /// Registers/unregisters the app as a login item. Throws the ServiceManagement error unchanged (for example
    /// when the user has switched the item off in System Settings, `register()` can fail and leave the status at
    /// `requiresApproval`; show the "Open Login Items" button then). The status is refreshed either way.
    func setEnabled(_ enabled: Bool) throws {
        defer { refresh() }
        if enabled {
            guard SMAppService.mainApp.status != .enabled else { return }
            try SMAppService.mainApp.register()
        } else {
            guard SMAppService.mainApp.status != .notRegistered else { return }
            try SMAppService.mainApp.unregister()
        }
    }

    /// Opens System Settings → General → Login Items, where `requiresApproval` is resolved.
    func openSystemSettingsLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
