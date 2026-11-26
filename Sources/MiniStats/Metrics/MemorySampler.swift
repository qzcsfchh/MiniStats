import Foundation
import Darwin

/// Collects system-wide and per-process physical memory occupancy from the
/// Mach VM statistics and proc_taskinfo interfaces.
final class MemorySampler: MetricSampler {

    /// Total physical memory, constant for the lifetime of the process.
    private let totalBytes = ProcessInfo.processInfo.physicalMemory

    /// Reads one aggregate memory sample and stores it in the snapshot.
    /// - Parameter snapshot: Snapshot to populate.
    func collect(into snapshot: inout SystemSnapshot) {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )

        let status = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard status == KERN_SUCCESS else { return }

        let pageSize = UInt64(vm_kernel_page_size)
        let occupiedPages = UInt64(stats.active_count)
            + UInt64(stats.wire_count)
            + UInt64(stats.compressor_page_count)
        let used = min(occupiedPages * pageSize, totalBytes)

        snapshot.memory = MemoryReading(usedBytes: used, totalBytes: totalBytes)
    }

    /// Reads resident memory of every accessible process.
    /// - Returns: Process rows sorted by descending resident size.
    func collectProcesses() -> [ProcessSample] {
        let rows = ProcessStore.allPIDs().compactMap { pid -> ProcessSample? in
            guard let info = ProcessStore.taskInfo(pid: pid), info.pti_resident_size > 0 else {
                return nil
            }
            let resident = UInt64(info.pti_resident_size)
            let percent = Double(resident) / Double(totalBytes) * 100
            return ProcessSample(
                pid: pid,
                name: ProcessStore.processName(pid: pid),
                primaryValue: percent,
                byteCount: resident
            )
        }
        return rows.sorted { ($0.byteCount ?? 0) > ($1.byteCount ?? 0) }
    }
}
