import Foundation

/// Categories of monitorable metrics rendered as status bar segments.
enum MetricKind: String, CaseIterable, Sendable {
    case cpu
    case memory
    case network
    case disk

    /// User-facing name shown in the settings menu and popover headers.
    var displayName: String {
        switch self {
        case .cpu:
            return "CPU"
        case .memory:
            return "Memory"
        case .network:
            return "Network"
        case .disk:
            return "Disk"
        }
    }
}

/// One per-process row displayed inside a detail popover.
struct ProcessSample: Identifiable, Sendable {
    /// Process identifier.
    let pid: pid_t

    /// Human-readable process name.
    let name: String

    /// Primary value: usage percentage for CPU/memory, download or read
    /// bytes per second for network/disk respectively.
    let primaryValue: Double

    /// Secondary rate value (upload or write bytes per second);
    /// nil for CPU and memory rows.
    let secondaryValue: Double?

    /// Resident memory in bytes; only populated for memory rows.
    let byteCount: UInt64?

    /// Stable identity used by table views.
    var id: pid_t { pid }

    /// Creates a process measurement row.
    /// - Parameters:
    ///   - pid: Process identifier.
    ///   - name: Human-readable process name.
    ///   - primaryValue: Main metric value for the row.
    ///   - secondaryValue: Optional companion rate value.
    ///   - byteCount: Optional resident byte count.
    init(pid: pid_t,
         name: String,
         primaryValue: Double,
         secondaryValue: Double? = nil,
         byteCount: UInt64? = nil) {
        self.pid = pid
        self.name = name
        self.primaryValue = primaryValue
        self.secondaryValue = secondaryValue
        self.byteCount = byteCount
    }
}

/// System-level measurements of a single tick. Disabled metrics stay nil.
struct SystemSnapshot: Sendable {
    /// Aggregate CPU reading, when enabled.
    var cpu: CPUReading?

    /// Aggregate memory reading, when enabled.
    var memory: MemoryReading?

    /// System-wide network throughput, when enabled.
    var network: NetworkReading?

    /// System-wide disk throughput, when enabled.
    var disk: DiskReading?
}

/// Aggregate CPU usage across all cores.
struct CPUReading: Sendable {
    /// Busy time percentage in the range 0...100.
    let usagePercent: Double
}

/// Aggregate physical memory occupancy.
struct MemoryReading: Sendable {
    /// Used memory in bytes (active + wired + compressed pages).
    let usedBytes: UInt64

    /// Total physical memory in bytes.
    let totalBytes: UInt64

    /// Used memory percentage in the range 0...100.
    var usagePercent: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(usedBytes) / Double(totalBytes) * 100
    }
}

/// System-wide network throughput.
struct NetworkReading: Sendable {
    /// Upload throughput in bytes per second.
    let uploadBytesPerSecond: Double

    /// Download throughput in bytes per second.
    let downloadBytesPerSecond: Double
}

/// System-wide block storage throughput.
struct DiskReading: Sendable {
    /// Read throughput in bytes per second.
    let readBytesPerSecond: Double

    /// Write throughput in bytes per second.
    let writeBytesPerSecond: Double
}

/// Common interface implemented by every metric collector.
protocol MetricSampler: AnyObject {
    /// Reads one system-level sample and writes it into the snapshot.
    /// - Parameter snapshot: Snapshot to populate with the reading.
    func collect(into snapshot: inout SystemSnapshot)

    /// Reads per-process measurements for the detail popover.
    /// - Returns: Rows for every visible process with measurable activity.
    func collectProcesses() -> [ProcessSample]
}

/// Notification posted whenever a monitor enable flag changes.
extension Notification.Name {
    /// UserInfo carries the changed `MetricKind` raw value under
    /// `MonitorSettings.userInfoKindKey`.
    static let monitorSettingsChanged = Notification.Name("com.ministats.settings.changed")
}
