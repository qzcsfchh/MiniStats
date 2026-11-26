import Foundation

/// Compact, unit-adaptive formatters shared by the status bar and popovers.
enum Format {

    /// Binary unit divisor used for byte scaling.
    private static let unitStep: Double = 1024

    /// Binary unit suffixes in ascending magnitude.
    private static let suffixes = ["B", "K", "M", "G", "T"]

    /// Scales a byte count to a value and unit suffix pair.
    /// - Parameter bytes: Raw byte count.
    /// - Returns: Tuple of the scaled value and its unit suffix.
    private static func scaled(_ bytes: Double) -> (value: Double, suffix: String) {
        var value = bytes
        var index = 0
        while value >= unitStep && index < suffixes.count - 1 {
            value /= unitStep
            index += 1
        }
        return (value, suffixes[index])
    }

    /// Formats a byte rate with a space, e.g. "2.0 K/s" or "1.5 M/s".
    /// The smallest unit is K/s so idle and low-traffic states keep a
    /// stable width instead of flickering between B/s and K/s.
    /// - Parameter bytesPerSecond: Rate in bytes per second.
    /// - Returns: Human-readable rate string.
    static func rate(_ bytesPerSecond: Double) -> String {
        let result = scaledRate(max(bytesPerSecond, 0))
        return String(format: "%.1f %@/s", result.value, result.suffix)
    }

    /// Scales a byte rate starting from the kilo unit.
    /// - Parameter bytes: Raw byte rate.
    /// - Returns: Tuple of the scaled value and its unit suffix.
    private static func scaledRate(_ bytes: Double) -> (value: Double, suffix: String) {
        var value = bytes / unitStep
        var index = 1
        while value >= unitStep && index < suffixes.count - 1 {
            value /= unitStep
            index += 1
        }
        return (value, suffixes[index])
    }

    /// Formats a byte count with an adaptive unit, e.g. "12.3 MB".
    /// - Parameter value: Raw byte count.
    /// - Returns: Human-readable size string.
    static func bytes(_ value: UInt64) -> String {
        let result = scaled(Double(value))
        if result.suffix == "B" {
            return String(format: "%.1f B", result.value)
        }
        return String(format: "%.1f %@B", result.value, result.suffix)
    }

    /// Formats a percentage clamped to 0...100 for aggregate readings.
    /// - Parameter value: Raw percentage.
    /// - Returns: Rounded percentage string such as "7%".
    static func percentClamped(_ value: Double) -> String {
        let clamped = min(max(value, 0), 100)
        return String(format: "%.0f%%", clamped)
    }

    /// Formats a raw percentage that may exceed 100 on multi-core systems,
    /// used for per-process CPU rows.
    /// - Parameter value: Raw percentage.
    /// - Returns: One-decimal percentage string such as "123.4%".
    static func percentRaw(_ value: Double) -> String {
        String(format: "%.1f%%", max(value, 0))
    }
}
