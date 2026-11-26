import AppKit
import XCTest
@testable import MiniStats

/// Deterministic data source serving anonymized rows for documentation
/// screenshots. Process names are masked placeholders, never real ones.
private final class MockSampleProvider: ProcessSampleProviding {

    /// Masked, clearly synthetic process names reused for every metric.
    private let maskedNames = [
        "browser_••••••",
        "compiler_•••••",
        "background-sync-worker-••••-••••-••••",
        "renderer_••••",
        "indexer_•••••",
        "helper_••••",
        "daemon_••••",
        "worker_•••••",
        "service_••••••",
        "launcher_••••",
        "updater_•••••",
        "monitor_••••"
    ]

    /// Real user-owned pids give authentic Kill-button visibility while
    /// the displayed names stay fully synthetic.
    private lazy var pids: [pid_t] = {
        let real = ProcessStore.allPIDs()
            .filter { $0 != getpid() && ProcessStore.isUserTerminable(pid: $0) }
        var pool = Array(real.prefix(12))
        while pool.count < 12 {
            pool.append(pid_t(20_000 + pool.count))
        }
        return pool
    }()

    /// Returns anonymized process rows appropriate for the metric kind.
    /// - Parameter kind: Metric category.
    /// - Returns: Synthetic process rows.
    func processSamples(for kind: MetricKind) -> [ProcessSample]? {
        switch kind {
        case .cpu:
            let percents = [42.1, 18.7, 12.3, 8.9, 6.4, 4.2, 3.1, 2.4, 1.8, 1.2, 0.9, 0.5]
            return zip(pids, percents).enumerated().map {
                ProcessSample(pid: $0.element.0, name: maskedNames[$0.offset],
                              primaryValue: $0.element.1)
            }
        case .memory:
            let bytes: [UInt64] = [1_932_735_283, 1_319_413_760, 966_367_232, 754_974_720,
                                   541_065_216, 388_702_208, 268_435_456, 198_180_736,
                                   146_800_640, 104_857_600, 73_400_320, 41_943_040]
            let percents = [18.2, 12.4, 9.1, 7.1, 5.1, 3.7, 2.5, 1.9, 1.4, 1.0, 0.7, 0.4]
            return pids.enumerated().map {
                ProcessSample(pid: $0.element, name: maskedNames[$0.offset],
                              primaryValue: percents[$0.offset],
                              byteCount: bytes[$0.offset])
            }
        case .network:
            let down: [Double] = [4_404_019, 1_887_437, 942_080, 612_352, 388_413, 214_528,
                                  146_217, 98_304, 61_440, 38_912, 21_504, 9_728]
            let up: [Double] = [286_720, 142_336, 88_421, 44_180, 31_207, 18_432,
                                11_264, 7_168, 4_096, 2_560, 1_536, 512]
            return pids.enumerated().map {
                ProcessSample(pid: $0.element, name: maskedNames[$0.offset],
                              primaryValue: down[$0.offset],
                              secondaryValue: up[$0.offset])
            }
        case .disk:
            let read: [Double] = [90_177_536, 25_165_824, 12_582_912, 8_388_608, 4_194_304,
                                  2_097_152, 1_048_576, 524_288, 262_144, 131_072, 65_536, 32_768]
            let written: [Double] = [18_874_368, 8_388_608, 4_194_304, 2_097_152, 1_048_576,
                                     524_288, 262_144, 131_072, 65_536, 32_768, 16_384, 8_192]
            return pids.enumerated().map {
                ProcessSample(pid: $0.element, name: maskedNames[$0.offset],
                              primaryValue: read[$0.offset],
                              secondaryValue: written[$0.offset])
            }
        }
    }

    /// Returns a synthetic aggregate snapshot so popover total labels render.
    /// - Returns: Fully populated fake snapshot.
    func latestSnapshot() -> SystemSnapshot {
        var snapshot = SystemSnapshot()
        snapshot.cpu = CPUReading(usagePercent: 27.5)
        snapshot.memory = MemoryReading(
            usedBytes: 13_314_375_680,
            totalBytes: 34_359_738_368
        )
        snapshot.network = NetworkReading(
            uploadBytesPerSecond: 184_320,
            downloadBytesPerSecond: 1_258_291
        )
        snapshot.disk = DiskReading(
            readBytesPerSecond: 47_185_920,
            writeBytesPerSecond: 8_388_608
        )
        return snapshot
    }
}

/// Tests for popover hover tooltips using anonymized mock rows.
final class ProcessListTooltipTests: XCTestCase {

    /// Drives one popover refresh and waits for the async data round trip.
    /// - Parameter kind: Metric kind to load.
    /// - Returns: Loaded controller and its table view.
    private func loadController(kind: MetricKind) throws
        -> (ProcessListViewController, NSTableView) {
        let provider = MockSampleProvider()
        let controller = ProcessListViewController(kind: kind, engine: provider)
        controller.loadView()
        controller.viewWillAppear()

        let refreshed = expectation(description: "mock-refresh-\(kind.rawValue)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            refreshed.fulfill()
        }
        wait(for: [refreshed], timeout: 10)
        controller.view.layoutSubtreeIfNeeded()

        let table = try XCTUnwrap(findTableView(in: controller.view))
        XCTAssertGreaterThan(table.numberOfRows, 0)
        return (controller, table)
    }

    /// Recursively locates the table view inside the popover hierarchy.
    /// - Parameter view: Root view to search from.
    /// - Returns: First table view found, or nil.
    private func findTableView(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView {
            return table
        }
        for subview in view.subviews {
            if let found = findTableView(in: subview) {
                return found
            }
        }
        return nil
    }

    /// Verifies truncated long names expose a tooltip while short names do not.
    func testTooltipOnlyForTruncatedNames() throws {
        let (controller, table) = try loadController(kind: .cpu)
        let processColumn = try XCTUnwrap(
            table.tableColumns.first { $0.identifier.rawValue == "process" }
        )
        var rect = NSRect()
        let longNameTooltip = controller.tableView(
            table,
            toolTipFor: NSCell(),
            rect: &rect,
            tableColumn: processColumn,
            row: 2,
            mouseLocation: .zero
        )
        XCTAssertEqual(longNameTooltip, "background-sync-worker-••••-••••-••••")

        let shortNameTooltip = controller.tableView(
            table,
            toolTipFor: NSCell(),
            rect: &rect,
            tableColumn: processColumn,
            row: 0,
            mouseLocation: .zero
        )
        XCTAssertEqual(shortNameTooltip, "")
        controller.viewWillDisappear()
    }
}

/// Generates the anonymized documentation screenshots under docs/screenshots.
/// Skipped during ordinary test runs; enable with:
/// MINISTATS_GENERATE_SCREENSHOTS=1 swift test
final class ScreenshotGeneratorTests: XCTestCase {

    /// Render scale applied to every generated bitmap.
    private let scale: CGFloat = 2

    /// Repository root derived from this file's location.
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// Output directory for README screenshots.
    private var outputDirectory: URL {
        repoRoot.appendingPathComponent("docs/screenshots", isDirectory: true)
    }

    /// Skips the whole generator unless explicitly requested.
    override func setUp() {
        super.setUp()
        try? XCTSkipUnless(
            ProcessInfo.processInfo.environment["MINISTATS_GENERATE_SCREENSHOTS"] == "1",
            "Screenshot generation is opt-in"
        )
        NSApp.appearance = NSAppearance(named: .aqua)
        try? FileManager.default.createDirectory(at: outputDirectory,
                                                  withIntermediateDirectories: true)
    }

    /// Generates every README screenshot in one run.
    func testGenerateAllScreenshots() throws {
        try generateIcon()
        try generateStatusBar()
        try generateSettingsMenu()
        for kind in MetricKind.allCases {
            try generatePopover(kind: kind)
        }
    }

    /// Resolves the table view embedded in a popover controller.
    /// - Parameter controller: Popover controller to inspect.
    /// - Returns: Embedded table view.
    private func findTableView(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView {
            return table
        }
        return view.subviews.compactMap { findTableView(in: $0) }.first
    }

    /// Writes a bitmap representation to a PNG file.
    /// - Parameters:
    ///   - rep: Bitmap to encode.
    ///   - fileName: Target file name inside the screenshots directory.
    private func write(_ rep: NSBitmapImageRep, as fileName: String) throws {
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: outputDirectory.appendingPathComponent(fileName),
                      options: .atomic)
    }

    /// Creates a bitmap context using the native bottom-left coordinate
    /// system, matching how the app's own renderers draw.
    /// - Parameters:
    ///   - width: Canvas width in points.
    ///   - height: Canvas height in points.
    ///   - draw: Drawing closure receiving the point-sized canvas rect.
    /// - Returns: Filled bitmap representation.
    private func bitmap(width: CGFloat, height: CGFloat,
                        draw: (NSRect) -> Void) -> NSBitmapImageRep? {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(width * scale),
            pixelsHigh: Int(height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        guard let rep else { return nil }
        // The point size must be assigned before the graphics context wraps
        // the rep, otherwise the context assumes a 1x scale and drawing only
        // fills the bottom-left fraction of the canvas.
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// Reads the repository's default marketing version for screenshot
    /// labels, avoiding the test host's own bundle metadata.
    /// - Returns: Label in the form "vX.Y.Z (build N)".
    private func repositoryVersionLabel() -> String {
        let plistURL = repoRoot.appendingPathComponent("Resources/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil
              ) as? [String: Any] else {
            return AppVersion.displayString
        }
        let marketing = plist["CFBundleShortVersionString"] as? String ?? "0.0.0"
        let build = plist["CFBundleVersion"] as? String ?? "0"
        return "v\(marketing) (build \(build))"
    }

    /// Copies the rendered app icon into the screenshots folder at 256 points.
    private func generateIcon() throws {
        let masterURL = repoRoot.appendingPathComponent("build/icon_1024.png")
        guard FileManager.default.fileExists(atPath: masterURL.path),
              let image = NSImage(contentsOf: masterURL) else {
            throw XCTSkip("Run scripts/make_icon.sh before generating screenshots")
        }
        let rep = try XCTUnwrap(bitmap(width: 256, height: 256) { rect in
            image.draw(in: rect)
        })
        try write(rep, as: "app-icon.png")
    }

    /// Renders the four status bar segments on a dark menu-bar strip.
    private func generateStatusBar() throws {
        let rendered = StatusBarImageRenderer.render(
            kinds: MetricKind.allCases,
            snapshot: MockSampleProvider().latestSnapshot(),
            textColor: .white
        )
        rendered.image.isTemplate = false
        let stripHeight: CGFloat = 44
        let stripMargin: CGFloat = 8
        let stripWidth = rendered.image.size.width + stripMargin * 2
        let rep = try XCTUnwrap(bitmap(width: stripWidth, height: stripHeight) { rect in
            NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.19, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
            rendered.image.draw(
                at: NSPoint(x: stripMargin,
                            y: (stripHeight - rendered.image.size.height) / 2),
                from: .zero,
                operation: .sourceOver,
                fraction: 1
            )
        })
        try write(rep, as: "status-bar.png")
    }

    /// Draws a mock of the right-click settings menu with the version item,
    /// monitor rows, the launch-at-login row and the quit item.
    private func generateSettingsMenu() throws {
        /// Layout entry used to size and draw the mock menu in one pass.
        enum MenuEntry {
            case title(String)
            case row(String)
            case separator
        }

        let width: CGFloat = 240
        let rowHeight: CGFloat = 26
        let titleHeight: CGFloat = 18
        let separatorBlock: CGFloat = 15
        let topMargin: CGFloat = 10
        let bottomMargin: CGFloat = 10

        let entries: [MenuEntry] = [
            .title("MiniStats " + repositoryVersionLabel()),
            .separator,
            .row("✓ Show CPU"),
            .row("✓ Show Memory"),
            .row("✓ Show Network"),
            .row("✓ Show Disk"),
            .separator,
            .row("Launch at Login"),
            .separator,
            .row("Quit MiniStats")
        ]

        let bodyHeight = entries.dropFirst().reduce(CGFloat(0)) { total, entry in
            if case .separator = entry {
                return total + separatorBlock
            }
            return total + rowHeight
        }
        let height = topMargin + titleHeight + 8 + bodyHeight + bottomMargin

        let rep = try XCTUnwrap(bitmap(width: width, height: height) { rect in
            NSColor(calibratedWhite: 0.17, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let titleAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor(white: 1, alpha: 0.45),
                .paragraphStyle: paragraph
            ]
            let rowAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.white,
                .paragraphStyle: paragraph
            ]
            let separatorColor = NSColor(white: 1, alpha: 0.12)

            // Native bottom-left coordinates: walk the entries from top down.
            var top = height - topMargin
            for entry in entries {
                switch entry {
                case .title(let text):
                    text.draw(
                        in: NSRect(x: 14, y: top - titleHeight,
                                   width: width - 28, height: titleHeight),
                        withAttributes: titleAttributes
                    )
                    top -= titleHeight + 8
                case .row(let text):
                    text.draw(
                        in: NSRect(x: 14, y: top - 18,
                                   width: width - 28, height: 18),
                        withAttributes: rowAttributes
                    )
                    top -= rowHeight
                case .separator:
                    top -= 6
                    separatorColor.setFill()
                    NSRect(x: 0, y: top, width: width, height: 1).fill()
                    top -= 8
                }
            }
        })
        try write(rep, as: "settings-menu.png")
    }

    /// Renders one metric popover screenshot with anonymized process rows.
    /// - Parameter kind: Metric category to render.
    private func generatePopover(kind: MetricKind) throws {
        let provider = MockSampleProvider()
        let controller = ProcessListViewController(kind: kind, engine: provider)
        controller.loadView()
        controller.viewWillAppear()

        let refreshed = expectation(description: "screenshot-\(kind.rawValue)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            refreshed.fulfill()
        }
        wait(for: [refreshed], timeout: 10)
        controller.view.layoutSubtreeIfNeeded()

        let table = try XCTUnwrap(findTableView(in: controller.view))
        let contentWidth: CGFloat = 364
        // Headless layout reports an unreliable frame; pin the cached band
        // so the screenshot always shows the same number of process rows.
        let tableHeight: CGFloat = 300
        let tableBounds = NSRect(x: 0, y: 0, width: contentWidth, height: tableHeight)
        table.frame = tableBounds
        let tableRep = try XCTUnwrap(
            table.bitmapImageRepForCachingDisplay(in: tableBounds)
        )
        table.cacheDisplay(in: tableBounds, to: tableRep)
        let tableImage = NSImage(size: tableBounds.size)
        tableImage.addRepresentation(tableRep)

        let canvasWidth: CGFloat = 380
        let canvasHeight: CGFloat = 400
        let rep = try XCTUnwrap(bitmap(width: canvasWidth, height: canvasHeight) { _ in
            NSColor.windowBackgroundColor.setFill()
            NSBezierPath(
                roundedRect: NSRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight),
                xRadius: 12,
                yRadius: 12
            ).fill()

            let headerAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .bold),
                .foregroundColor: NSColor.labelColor
            ]
            let totalAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
            // Native bottom-left coordinates: header pinned to the top,
            // button pinned to the bottom, table fills the middle band.
            let headerY = canvasHeight - 12 - 18
            let totalY = headerY - 20
            let tableTop = totalY - 8

            kind.displayName.draw(
                in: NSRect(x: 12, y: headerY, width: 200, height: 18),
                withAttributes: headerAttributes
            )
            self.totalLabelText(for: kind, snapshot: provider.latestSnapshot())
                .draw(in: NSRect(x: 12, y: totalY, width: canvasWidth - 24, height: 16),
                      withAttributes: totalAttributes)

            tableImage.draw(
                in: NSRect(x: 8, y: tableTop - tableHeight,
                           width: contentWidth, height: tableHeight)
            )

            let button = NSButton(title: "Quit MiniStats", target: nil, action: nil)
            button.bezelStyle = .rounded
            button.sizeToFit()
            if let buttonRep = button.bitmapImageRepForCachingDisplay(in: button.bounds) {
                button.cacheDisplay(in: button.bounds, to: buttonRep)
                let buttonImage = NSImage(size: button.bounds.size)
                buttonImage.addRepresentation(buttonRep)
                buttonImage.draw(
                    at: NSPoint(x: (canvasWidth - button.bounds.width) / 2, y: 14),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1
                )
            }
        })
        controller.viewWillDisappear()
        try write(rep, as: "detail-\(kind.rawValue).png")
    }

    /// Replicates the popover aggregate label text for a metric kind.
    /// - Parameters:
    ///   - kind: Metric category.
    ///   - snapshot: Synthetic aggregate snapshot.
    /// - Returns: Formatted total label.
    private func totalLabelText(for kind: MetricKind,
                                snapshot: SystemSnapshot) -> String {
        switch kind {
        case .cpu:
            return "Total: \(Format.percentClamped(snapshot.cpu?.usagePercent ?? 0))"
        case .memory:
            let memory = snapshot.memory
            return "Used: \(Format.bytes(memory?.usedBytes ?? 0)) / "
                + Format.bytes(memory?.totalBytes ?? 0)
                + " (\(Format.percentClamped(memory?.usagePercent ?? 0)))"
        case .network:
            let network = snapshot.network
            return "↓ \(Format.rate(network?.downloadBytesPerSecond ?? 0))   "
                + "↑ \(Format.rate(network?.uploadBytesPerSecond ?? 0))"
        case .disk:
            let disk = snapshot.disk
            return "R \(Format.rate(disk?.readBytesPerSecond ?? 0))   "
                + "W \(Format.rate(disk?.writeBytesPerSecond ?? 0))"
        }
    }
}
