import Foundation

/// Drives enabled samplers on a fixed one-second cadence. Samplers are
/// created lazily when their monitor is enabled and released immediately
/// when disabled, so inactive metrics perform no system calls at all.
final class MetricsEngine {

    /// Persisted monitor configuration.
    private let settings: MonitorSettings

    /// Serial queue isolating sampler state from the UI thread.
    private let queue = DispatchQueue(label: "com.ministats.engine")

    /// Lazily created samplers keyed by metric kind.
    private var samplers: [MetricKind: MetricSampler] = [:]

    /// Repeating one-second tick timer.
    private var timer: DispatchSourceTimer?

    /// Latest system snapshot delivered to the status bar.
    private var latest = SystemSnapshot()

    /// Main-thread callback invoked after every system-level tick.
    private let snapshotHandler: (SystemSnapshot) -> Void

    /// Creates the engine.
    /// - Parameters:
    ///   - settings: Monitor configuration to observe.
    ///   - snapshotHandler: Main-thread callback receiving each snapshot.
    init(settings: MonitorSettings,
         snapshotHandler: @escaping (SystemSnapshot) -> Void) {
        self.settings = settings
        self.snapshotHandler = snapshotHandler
    }

    /// Starts the tick timer and begins observing settings changes.
    func start() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsChanged(_:)),
            name: .monitorSettingsChanged,
            object: nil
        )

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            self?.tick()
        }
        timer.resume()
        self.timer = timer
    }

    /// Handles a monitor enable/disable change on the engine queue.
    /// - Parameter notification: Settings change notification.
    @objc private func settingsChanged(_ notification: Notification) {
        guard let raw = notification.userInfo?[MonitorSettings.userInfoKindKey] as? String,
              let kind = MetricKind(rawValue: raw) else {
            return
        }
        queue.async { [weak self] in
            guard let self else { return }
            if self.settings.isEnabled(kind) {
                _ = self.makeSampler(kind)
            } else {
                self.samplers.removeValue(forKey: kind)
                self.clearReading(for: kind)
            }
        }
    }

    /// Collects one system-level sample from every enabled monitor.
    private func tick() {
        var snapshot = SystemSnapshot()
        for kind in settings.enabledKinds {
            makeSampler(kind).collect(into: &snapshot)
        }
        latest = snapshot
        DispatchQueue.main.async { [snapshotHandler] in
            snapshotHandler(snapshot)
        }
    }

    /// Returns per-process rows for the requested metric's detail popover.
    /// - Parameter kind: Metric category.
    /// - Returns: Process rows, or nil when the monitor is currently disabled.
    func processSamples(for kind: MetricKind) -> [ProcessSample]? {
        queue.sync {
            guard settings.isEnabled(kind) else { return nil }
            return makeSampler(kind).collectProcesses()
        }
    }

    /// Returns the most recent system-level snapshot.
    func latestSnapshot() -> SystemSnapshot {
        queue.sync { latest }
    }

    /// Lazily creates and caches the sampler for a metric kind.
    /// - Parameter kind: Metric category.
    /// - Returns: Sampler instance.
    private func makeSampler(_ kind: MetricKind) -> MetricSampler {
        if let existing = samplers[kind] {
            return existing
        }
        let sampler: MetricSampler
        switch kind {
        case .cpu:
            sampler = CPUSampler()
        case .memory:
            sampler = MemorySampler()
        case .network:
            sampler = NetworkSampler()
        case .disk:
            sampler = DiskSampler()
        }
        samplers[kind] = sampler
        return sampler
    }

    /// Removes a disabled metric's reading from the cached snapshot.
    /// - Parameter kind: Metric category whose reading should be cleared.
    private func clearReading(for kind: MetricKind) {
        switch kind {
        case .cpu:
            latest.cpu = nil
        case .memory:
            latest.memory = nil
        case .network:
            latest.network = nil
        case .disk:
            latest.disk = nil
        }
    }
}
