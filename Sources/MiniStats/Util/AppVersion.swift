import Foundation

/// Marketing and build version metadata displayed in the settings menu.
/// Values are read from the assembled bundle's Info.plist, which build.sh
/// populates from the MARKETING_VERSION and BUILD_NUMBER environment variables.
enum AppVersion {

    /// Fallback marketing version used when no Info.plist is available,
    /// for example in plain `swift run` or unit-test invocations.
    private static let fallbackMarketing = "0.0.0"

    /// Fallback build number used outside an assembled app bundle.
    private static let fallbackBuild = "0"

    /// Short marketing version, e.g. "1.2.3".
    static var marketing: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            ?? fallbackMarketing
    }

    /// Incremental build number, e.g. "42".
    static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String
            ?? fallbackBuild
    }

    /// User-facing version label such as "v1.2.3 (build 42)".
    static var displayString: String {
        "v\(marketing) (build \(build))"
    }
}
