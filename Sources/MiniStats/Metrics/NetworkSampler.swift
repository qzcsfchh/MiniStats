import Foundation
import Darwin

/// Collects system-wide network throughput from `getifaddrs` and per-process
/// throughput by parsing the CSV output of the built-in `nettop` utility.
final class NetworkSampler: MetricSampler {

    /// One per-interface pair of cumulative byte counters.
    private typealias InterfaceCounters = (rx: UInt64, tx: UInt64)

    /// One per-process entry parsed from a nettop CSV row.
    private typealias NettopEntry = (name: String, rx: UInt64, tx: UInt64)

    /// Wrapping boundary of the 32-bit if_data byte counters.
    private static let wrap32 = UInt64(1) << 32

    /// Cached Mach timebase factors for timestamp conversion.
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    /// Previous per-interface cumulative counters.
    private var previousInterfaces: [String: InterfaceCounters] = [:]

    /// Mach timestamp of the previous system-level sample.
    private var previousSystemTime: UInt64

    /// Previous per-process cumulative counters keyed by PID.
    private var previousProcesses: [pid_t: (rx: UInt64, tx: UInt64)] = [:]

    /// Wall-clock time of the previous nettop sample.
    private var previousProcessTime: Date

    /// Creates the sampler and primes baseline counters.
    init() {
        previousInterfaces = NetworkSampler.readInterfaceCounters()
        previousSystemTime = mach_absolute_time()
        let primed = NetworkSampler.runNettop()
        previousProcesses = primed.mapValues { ($0.rx, $0.tx) }
        previousProcessTime = Date()
    }

    /// Reads one aggregate network sample and stores it in the snapshot.
    /// - Parameter snapshot: Snapshot to populate.
    func collect(into snapshot: inout SystemSnapshot) {
        let current = NetworkSampler.readInterfaceCounters()
        let now = mach_absolute_time()
        let elapsed = NetworkSampler.seconds(fromMachDelta: now &- previousSystemTime)
        previousSystemTime = now

        guard elapsed > 0 else { return }

        var rxDelta: UInt64 = 0
        var txDelta: UInt64 = 0
        for (name, counters) in current {
            guard let previous = previousInterfaces[name] else { continue }
            rxDelta &+= NetworkSampler.wrappedDelta(counters.rx, previous.rx)
            txDelta &+= NetworkSampler.wrappedDelta(counters.tx, previous.tx)
        }
        previousInterfaces = current

        snapshot.network = NetworkReading(
            uploadBytesPerSecond: Double(txDelta) / elapsed,
            downloadBytesPerSecond: Double(rxDelta) / elapsed
        )
    }

    /// Reads per-process network throughput since the previous call.
    /// - Returns: Process rows with download rate as the primary value and
    ///   upload rate as the secondary value, sorted by total throughput.
    func collectProcesses() -> [ProcessSample] {
        let current = NetworkSampler.runNettop()
        let now = Date()
        let interval = now.timeIntervalSince(previousProcessTime)
        previousProcessTime = now
        guard interval > 0 else { return [] }

        var rows: [ProcessSample] = []
        for (pid, entry) in current {
            let previous = previousProcesses[pid]
            let rxDelta = previous.map { NetworkSampler.wrappedDelta(entry.rx, $0.rx) } ?? 0
            let txDelta = previous.map { NetworkSampler.wrappedDelta(entry.tx, $0.tx) } ?? 0
            guard rxDelta > 0 || txDelta > 0 else { continue }

            rows.append(
                ProcessSample(
                    pid: pid,
                    name: entry.name,
                    primaryValue: Double(rxDelta) / interval,
                    secondaryValue: Double(txDelta) / interval
                )
            )
        }

        previousProcesses = current.mapValues { ($0.rx, $0.tx) }
        return rows.sorted {
            ($0.primaryValue + ($0.secondaryValue ?? 0))
                > ($1.primaryValue + ($1.secondaryValue ?? 0))
        }
    }

    /// Computes a counter delta that tolerates 32-bit unsigned wraps.
    /// - Parameters:
    ///   - current: Latest counter value.
    ///   - previous: Previous counter value.
    /// - Returns: Unsigned delta across at most one wrap boundary.
    private static func wrappedDelta(_ current: UInt64, _ previous: UInt64) -> UInt64 {
        if current >= previous {
            return current - previous
        }
        return current &+ wrap32 &- previous
    }

    /// Converts a Mach absolute-time delta into seconds.
    /// - Parameter delta: Raw Mach time delta.
    /// - Returns: Equivalent elapsed seconds.
    private static func seconds(fromMachDelta delta: UInt64) -> Double {
        Double(delta)
            * Double(timebase.numer)
            / Double(timebase.denom)
            / 1_000_000_000
    }

    /// Reads cumulative byte counters of every non-loopback network interface.
    /// - Returns: Dictionary keyed by interface name.
    private static func readInterfaceCounters() -> [String: InterfaceCounters] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [:] }
        defer { freeifaddrs(head) }

        var result: [String: InterfaceCounters] = [:]
        var cursor = head
        while let current = cursor {
            let interface = current.pointee
            if let address = interface.ifa_addr,
               address.pointee.sa_family == UInt8(AF_LINK),
               let rawName = interface.ifa_name {
                let name = String(cString: rawName)
                if name != "lo0",
                   let data = interface.ifa_data?.assumingMemoryBound(to: if_data.self) {
                    let counters = data.pointee
                    result[name] = (
                        rx: UInt64(counters.ifi_ibytes),
                        tx: UInt64(counters.ifi_obytes)
                    )
                }
            }
            cursor = interface.ifa_next
        }
        return result
    }

    /// Runs `nettop` for one logging sample and parses its CSV output.
    /// - Returns: Dictionary keyed by PID; empty on spawn or parse failure.
    private static func runNettop() -> [pid_t: NettopEntry] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        process.arguments = ["-P", "-x", "-L", "1", "-n", "-J", "bytes_in,bytes_out"]

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = Pipe()

        do {
            try process.run()
        } catch {
            return [:]
        }

        let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let text = String(data: output, encoding: .utf8) else { return [:] }

        var result: [pid_t: NettopEntry] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
                .map(String.init)
            guard fields.count >= 3 else { continue }

            let identity = fields[0]
            guard let dotRange = identity.range(of: ".", options: .backwards),
                  let pid = pid_t(identity[dotRange.upperBound...]),
                  let rx = UInt64(fields[1]),
                  let tx = UInt64(fields[2]) else {
                continue
            }

            let name = String(identity[identity.startIndex..<dotRange.lowerBound])
            let resolvedName = name.isEmpty ? ProcessStore.processName(pid: pid) : name
            result[pid] = (resolvedName, rx, tx)
        }
        return result
    }
}
