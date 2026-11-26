import AppKit

/// Application delegate that wires together settings, the sampling engine
/// and the menu bar status item controller.
final class AppDelegate: NSObject, NSApplicationDelegate {

    /// Persisted monitor enable/disable configuration.
    private var settings: MonitorSettings?

    /// Timer-driven metric sampling engine.
    private var engine: MetricsEngine?

    /// Owner of the single menu bar status item.
    private var statusBarController: StatusBarController?

    /// Called once the application has finished launching.
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let settings = MonitorSettings()
        let engine = MetricsEngine(settings: settings) { [weak self] snapshot in
            self?.statusBarController?.update(snapshot)
        }
        statusBarController = StatusBarController(settings: settings, engine: engine)

        self.settings = settings
        self.engine = engine

        statusBarController?.start()
        engine.start()
    }
}
