import Foundation

/// UserDefaults-backed feature flags controlling which monitors are visible
/// and actively sampled. Disabled monitors are never polled by the engine.
final class MonitorSettings {

    /// UserInfo key holding the changed metric kind raw value.
    static let userInfoKindKey = "kind"

    /// UserDefaults suite used to persist the flags.
    private let defaults: UserDefaults

    /// Creates the settings store and registers first-launch defaults
    /// (all four monitors enabled).
    /// - Parameter defaults: UserDefaults instance, overridable for testing.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let registered = Dictionary(
            uniqueKeysWithValues: MetricKind.allCases.map { (Self.storageKey(for: $0), true) }
        )
        defaults.register(defaults: registered)
    }

    /// Returns the persisted storage key for a metric kind.
    /// - Parameter kind: Metric category.
    /// - Returns: UserDefaults key string.
    private static func storageKey(for kind: MetricKind) -> String {
        "com.ministats.enabled.\(kind.rawValue)"
    }

    /// Queries whether a monitor is enabled.
    /// - Parameter kind: Metric category.
    /// - Returns: true when the monitor should be visible and sampled.
    func isEnabled(_ kind: MetricKind) -> Bool {
        defaults.bool(forKey: Self.storageKey(for: kind))
    }

    /// Enables or disables a monitor, persisting the change and posting a
    /// `monitorSettingsChanged` notification.
    /// - Parameters:
    ///   - enabled: New enabled state.
    ///   - kind: Metric category.
    func setEnabled(_ enabled: Bool, for kind: MetricKind) {
        guard isEnabled(kind) != enabled else { return }
        defaults.set(enabled, forKey: Self.storageKey(for: kind))
        NotificationCenter.default.post(
            name: .monitorSettingsChanged,
            object: kind.rawValue,
            userInfo: [Self.userInfoKindKey: kind.rawValue]
        )
    }

    /// Flips the enabled state of a monitor.
    /// - Parameter kind: Metric category.
    func toggle(_ kind: MetricKind) {
        setEnabled(!isEnabled(kind), for: kind)
    }

    /// Returns the currently enabled metric kinds in canonical order.
    var enabledKinds: [MetricKind] {
        MetricKind.allCases.filter { isEnabled($0) }
    }
}
