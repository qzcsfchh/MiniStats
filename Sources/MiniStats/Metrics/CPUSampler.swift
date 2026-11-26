import Foundation
import Darwin

/// Collects system-wide and per-process CPU utilization from Mach scheduler
/// tick counters. All values are derived as deltas against the previous tick.
final class CPUSampler: MetricSampler {

    /// Previous aggregate scheduler ticks summed across all cores.
    private var previousSystem: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?

    /// Previous per-process CPU time expressed in Mach absolute units.
    private var previousProcess: [pid_t: UInt64] = [:]

    /// Mach timestamp of the previous per-process baseline.
    private var previousProcessTime: UInt64

    /// Creates the sampler and primes baseline counters so the first reading
    /// does not contain a stale delta spike.
    init() {
        previousSystem = Self.readSystemTicks()
        previousProcessTime = mach_absolute_time()
        for pid in ProcessStore.allPIDs() {
            if let info = ProcessStore.taskInfo(pid: pid) {
                previousProcess[pid] = UInt64(info.pti_total_user) &+ UInt64(info.pti_total_system)
            }
        }
    }

    /// Reads one aggregate CPU sample and stores it in the snapshot.
    /// - Parameter snapshot: Snapshot to populate.
    func collect(into snapshot: inout SystemSnapshot) {
        guard let current = Self.readSystemTicks() else { return }
        defer { previousSystem = current }

        guard let previous = previousSystem else {
            snapshot.cpu = CPUReading(usagePercent: 0)
            return
        }

        let userDelta = current.user &- previous.user
        let systemDelta = current.system &- previous.system
        let idleDelta = current.idle &- previous.idle
        let niceDelta = current.nice &- previous.nice
        let totalDelta = userDelta &+ systemDelta &+ idleDelta &+ niceDelta
        let busyDelta = totalDelta &- idleDelta

        let percent = totalDelta > 0
            ? Double(busyDelta) / Double(totalDelta) * 100
            : 0
        snapshot.cpu = CPUReading(usagePercent: percent)
    }

    /// Reads per-process CPU usage since the previous call.
    /// - Returns: Process rows sorted by descending CPU percentage.
    func collectProcesses() -> [ProcessSample] {
        let now = mach_absolute_time()
        let wallDelta = now &- previousProcessTime
        previousProcessTime = now
        guard wallDelta > 0 else { return [] }

        var nextBaseline: [pid_t: UInt64] = [:]
        var rows: [ProcessSample] = []

        for pid in ProcessStore.allPIDs() {
            guard let info = ProcessStore.taskInfo(pid: pid) else { continue }
            let total = UInt64(info.pti_total_user) &+ UInt64(info.pti_total_system)
            nextBaseline[pid] = total

            guard let previous = previousProcess[pid] else { continue }
            let taskDelta = total &- previous
            guard taskDelta > 0 else { continue }

            let percent = Double(taskDelta) / Double(wallDelta) * 100
            rows.append(
                ProcessSample(
                    pid: pid,
                    name: ProcessStore.processName(pid: pid),
                    primaryValue: percent
                )
            )
        }

        previousProcess = nextBaseline
        return rows.sorted { $0.primaryValue > $1.primaryValue }
    }

    /// Reads and sums scheduler ticks across every logical core.
    /// - Returns: Tuple of tick counters, or nil on failure.
    private static func readSystemTicks() -> (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)? {
        var coreCount: natural_t = 0
        var infoCount: natural_t = 0
        var infoPointer: processor_info_array_t?

        let status = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &coreCount,
            &infoPointer,
            &infoCount
        )
        guard status == KERN_SUCCESS, let info = infoPointer else { return nil }
        defer {
            vm_deallocate(
                mach_task_self_,
                vm_address_t(UInt(bitPattern: info)),
                vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)
            )
        }

        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0
        let perCoreStride = Int(CPU_STATE_MAX)

        for core in 0..<Int(coreCount) {
            let base = core * perCoreStride
            user += UInt64(info[base + Int(CPU_STATE_USER)])
            system += UInt64(info[base + Int(CPU_STATE_SYSTEM)])
            idle += UInt64(info[base + Int(CPU_STATE_IDLE)])
            nice += UInt64(info[base + Int(CPU_STATE_NICE)])
        }
        return (user, system, idle, nice)
    }
}
