import ServiceManagement

/// Abstracts launch-at-login state so menu logic can be unit tested with a
/// mock instead of mutating the system login item database.
protocol LoginItemControlling: AnyObject {

    /// Whether the app is currently registered to launch at login.
    var isEnabled: Bool { get }

    /// Enables or disables launch-at-login registration.
    /// - Parameter enabled: Desired registration state.
    /// - Throws: When the underlying ServiceManagement call fails.
    func setEnabled(_ enabled: Bool) throws
}

/// SMAppService-backed launch-at-login controller for macOS 13 and later.
final class LoginItemManager: LoginItemControlling {

    /// System service representing the main application bundle.
    private let service: SMAppService

    /// Creates the controller, optionally with an injected service.
    /// - Parameter service: SMAppService instance; defaults to `.mainApp`.
    init(service: SMAppService = .mainApp) {
        self.service = service
    }

    /// Reports enabled state from the service status; every other status
    /// (not registered, not found, approval pending, ...) maps to false.
    var isEnabled: Bool {
        service.status == .enabled
    }

    /// Registers or unregisters the app as a login item.
    /// - Parameter enabled: true registers the app, false unregisters it.
    /// - Throws: Rethrows the ServiceManagement registration error.
    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try service.register()
        } else {
            try service.unregister()
        }
    }
}
