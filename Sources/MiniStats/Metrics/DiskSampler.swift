import Foundation
import IOKit

/// Collects system-wide block storage throughput from IOKit
/// `IOBlockStorageDriver` statistics and per-process throughput from
/// `proc_pid_rusage` disk I/O counters.
final class DiskSampler: MetricSampler {

    /// Previous aggregate block-storage counters and sampling time.
    private var previousSystem: (read: UInt64, written: UInt64, time: Date)?

    /// Previous per-process cumulative disk counters keyed by PID.
    private var previousProcesses: [pid_t: (read: UInt64, written: UInt64)] = [:]

    /// Wall-clock time of the previous per-process sample.
    private var previousProcessTime: Date

    /// Creates the sampler and primes baseline counters.
    init() {
        let system = DiskSampler.readSystemCounters()
        previousSystem = (system.read, system.written, Date())

        var primed: [pid_t: (read: UInt64, written: UInt64)] = [:]
        for pid in ProcessStore.allPIDs() {
            if let counters = ProcessStore.diskIO(pid: pid) {
                primed[pid] = counters
            }
        }
        previousProcesses = primed
        previousProcessTime = Date()
    }

    /// Reads one aggregate disk sample and stores it in the snapshot.
    /// - Parameter snapshot: Snapshot to populate.
    func collect(into snapshot: inout SystemSnapshot) {
        let current = DiskSampler.readSystemCounters()
        let now = Date()
        defer { previousSystem = (current.read, current.written, now) }

        guard let previous = previousSystem else {
            snapshot.disk = DiskReading(readBytesPerSecond: 0, writeBytesPerSecond: 0)
            return
        }

        let interval = now.timeIntervalSince(previous.time)
        guard interval > 0 else { return }

        snapshot.disk = DiskReading(
            readBytesPerSecond: Double(current.read &- previous.read) / interval,
            writeBytesPerSecond: Double(current.written &- previous.written) / interval
        )
    }

    /// Reads per-process disk throughput since the previous call.
    /// - Returns: Process rows with read rate as the primary value and
    ///   write rate as the secondary value, sorted by total throughput.
    func collectProcesses() -> [ProcessSample] {
        let now = Date()
        let interval = now.timeIntervalSince(previousProcessTime)
        previousProcessTime = now
        guard interval > 0 else { return [] }

        var current: [pid_t: (read: UInt64, written: UInt64)] = [:]
        var rows: [ProcessSample] = []

        for pid in ProcessStore.allPIDs() {
            guard let counters = ProcessStore.diskIO(pid: pid) else { continue }
            current[pid] = counters

            guard let previous = previousProcesses[pid] else { continue }
            let readDelta = counters.read &- previous.read
            let writtenDelta = counters.written &- previous.written
            guard readDelta > 0 || writtenDelta > 0 else { continue }

            rows.append(
                ProcessSample(
                    pid: pid,
                    name: ProcessStore.processName(pid: pid),
                    primaryValue: Double(readDelta) / interval,
                    secondaryValue: Double(writtenDelta) / interval
                )
            )
        }

        previousProcesses = current
        return rows.sorted {
            ($0.primaryValue + ($0.secondaryValue ?? 0))
                > ($1.primaryValue + ($1.secondaryValue ?? 0))
        }
    }

    /// Sums cumulative read/written byte counters of every block storage
    /// driver exposed in the I/O registry.
    /// - Returns: Tuple of aggregate byte counters.
    private static func readSystemCounters() -> (read: UInt64, written: UInt64) {
        var iterator: io_iterator_t = 0
        let status = IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOBlockStorageDriver"),
            &iterator
        )
        guard status == KERN_SUCCESS else { return (0, 0) }
        defer { IOObjectRelease(iterator) }

        var read: UInt64 = 0
        var written: UInt64 = 0

        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != 0 else { break }
            defer { IOObjectRelease(entry) }

            guard let properties = IORegistryEntryCreateCFProperty(
                entry,
                "Statistics" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? [String: Any] else {
                continue
            }

            if let value = properties["Bytes (Read)"] as? NSNumber {
                read += value.uint64Value
            }
            if let value = properties["Bytes (Written)"] as? NSNumber {
                written += value.uint64Value
            }
        }

        return (read, written)
    }
}
