import Foundation

/// Abstraction over the per-process data source consumed by detail popovers.
/// The production engine samples live system state while test doubles can
/// serve deterministic, anonymized rows for screenshot generation.
protocol ProcessSampleProviding: AnyObject {

    /// Returns per-process rows for the requested metric's detail popover.
    /// - Parameter kind: Metric category.
    /// - Returns: Process rows, or nil when the monitor is currently disabled.
    func processSamples(for kind: MetricKind) -> [ProcessSample]?

    /// Returns the most recent system-level snapshot.
    /// - Returns: Latest aggregate snapshot.
    func latestSnapshot() -> SystemSnapshot
}

/// The production engine satisfies the popover data-source contract directly.
extension MetricsEngine: ProcessSampleProviding {}
