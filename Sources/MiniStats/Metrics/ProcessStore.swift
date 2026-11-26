import Foundation
import Darwin

/// Thin wrappers around libproc for enumerating processes and reading
/// kernel-maintained per-process counters.
enum ProcessStore {

    /// Process name cache shared across samplers; NSCache is thread-safe
    /// and trims itself under memory pressure.
    private static let nameCache = NSCache<NSNumber, NSString>()

    /// Returns all currently visible process identifiers.
    /// - Returns: Array of PIDs; empty when enumeration fails.
    static func allPIDs() -> [pid_t] {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return [] }
        var buffer = [pid_t](repeating: 0, count: Int(capacity))
        let returned = proc_listallpids(
            &buffer,
            Int32(capacity) * Int32(MemoryLayout<pid_t>.stride)
        )
        guard returned > 0 else { return [] }
        return Array(buffer.prefix(Int(returned)))
    }

    /// Returns the best-effort human-readable name of a process.
    /// - Parameter pid: Process identifier.
    /// - Returns: Process name, or a "pid<N>" fallback when unavailable.
    static func processName(pid: pid_t) -> String {
        let key = NSNumber(value: pid)
        if let cached = nameCache.object(forKey: key) {
            return cached as String
        }

        var nameBuffer = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
        let name: String
        if length > 0 {
            name = String(cString: nameBuffer)
        } else if let path = executablePath(pid: pid) {
            name = (path as NSString).lastPathComponent
        } else {
            name = "pid\(pid)"
        }

        nameCache.setObject(name as NSString, forKey: key)
        return name
    }

    /// Resolves the executable path of a process.
    /// - Parameter pid: Process identifier.
    /// - Returns: Absolute executable path, or nil when unavailable.
    private static func executablePath(pid: pid_t) -> String? {
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        guard length > 0 else { return nil }
        return String(cString: pathBuffer)
    }

    /// Reads the proc_taskinfo block of a process.
    /// - Parameter pid: Process identifier.
    /// - Returns: Task info, or nil for inaccessible processes.
    static func taskInfo(pid: pid_t) -> proc_taskinfo? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.stride)
        let result = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size)
        guard result == size else { return nil }
        return info
    }

    /// Reads the BSD info block of a process.
    /// - Parameter pid: Process identifier.
    /// - Returns: BSD info including the owner uid, or nil when inaccessible.
    static func bsdInfo(pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let result = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        guard result == size else { return nil }
        return info
    }

    /// Returns whether the process is owned by the current user and can
    /// therefore be signaled without privilege escalation. Kernel and
    /// system-daemon processes run under other accounts and report false.
    /// - Parameter pid: Process identifier.
    /// - Returns: true when the owner uid matches the current user's uid.
    static func isUserTerminable(pid: pid_t) -> Bool {
        guard let info = bsdInfo(pid: pid) else { return false }
        return info.pbi_uid == getuid()
    }

    /// Reads cumulative disk I/O counters of a process.
    /// - Parameter pid: Process identifier.
    /// - Returns: Read/written byte tuple, or nil for inaccessible processes.
    static func diskIO(pid: pid_t) -> (read: UInt64, written: UInt64)? {
        var usage = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &usage) { pointer -> Int32 in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V2, rebound)
            }
        }
        guard result == 0 else { return nil }
        return (usage.ri_diskio_bytesread, usage.ri_diskio_byteswritten)
    }
}
