import AppKit
import XCTest
@testable import MiniStats

/// Tests for compact byte and percentage formatters.
final class FormatTests: XCTestCase {

    /// Verifies adaptive unit scaling and fixed one-decimal output.
    func testRateFormatting() {
        XCTAssertEqual(Format.rate(0), "0.0 K/s")
        XCTAssertEqual(Format.rate(1024), "1.0 K/s")
        XCTAssertEqual(Format.rate(1024 * 1024), "1.0 M/s")
    }

    /// Verifies byte count formatting with binary suffixes.
    func testByteFormatting() {
        XCTAssertEqual(Format.bytes(0), "0.0 B")
        XCTAssertEqual(Format.bytes(2048), "2.0 KB")
    }

    /// Verifies aggregate clamping and raw per-process percentages.
    func testPercentFormatting() {
        XCTAssertEqual(Format.percentClamped(123.4), "100%")
        XCTAssertEqual(Format.percentClamped(-5), "0%")
        XCTAssertEqual(Format.percentRaw(123.4), "123.4%")
    }
}

/// Tests for bundle-backed version metadata and its fallback behavior.
final class AppVersionTests: XCTestCase {

    /// Verifies every version field is populated, using the fallback values
    /// when the test runner has no assembled Info.plist.
    func testVersionFieldsArePopulated() {
        XCTAssertFalse(AppVersion.marketing.isEmpty)
        XCTAssertFalse(AppVersion.build.isEmpty)
    }

    /// Verifies the menu label follows the "vX.Y.Z (build N)" pattern.
    func testDisplayStringPattern() {
        let display = AppVersion.displayString
        XCTAssertTrue(display.hasPrefix("v"))
        XCTAssertTrue(display.contains("(build "))
        XCTAssertTrue(display.hasSuffix(")"))
    }
}

/// Tests for UserDefaults-backed monitor configuration.
final class MonitorSettingsTests: XCTestCase {

    /// Temporary UserDefaults suite used per test run.
    private var defaults: UserDefaults!

    /// Creates a fresh suite and clears any previous state.
    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "com.ministats.tests")
        defaults.removePersistentDomain(forName: "com.ministats.tests")
    }

    /// Cleans up the temporary suite after each test.
    override func tearDown() {
        defaults.removePersistentDomain(forName: "com.ministats.tests")
        defaults = nil
        super.tearDown()
    }

    /// Verifies first-launch defaults, toggling and notification delivery.
    func testToggleAndPersistence() {
        let settings = MonitorSettings(defaults: defaults)
        MetricKind.allCases.forEach { XCTAssertTrue(settings.isEnabled($0)) }

        var postedKinds: [MetricKind] = []
        let observer = NotificationCenter.default.addObserver(
            forName: .monitorSettingsChanged,
            object: nil,
            queue: .main
        ) { note in
            if let raw = note.userInfo?[MonitorSettings.userInfoKindKey] as? String,
               let kind = MetricKind(rawValue: raw) {
                postedKinds.append(kind)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        settings.toggle(.network)
        XCTAssertFalse(settings.isEnabled(.network))
        XCTAssertEqual(postedKinds, [.network])

        let reloaded = MonitorSettings(defaults: defaults)
        XCTAssertFalse(reloaded.isEnabled(.network))
        XCTAssertTrue(reloaded.isEnabled(.cpu))
    }
}

/// Tests for the four metric samplers against live kernel interfaces.
final class SamplerTests: XCTestCase {

    /// Collects two system ticks with a wall-clock gap so deltas exist.
    /// - Parameter sampler: Sampler under test.
    private func collectTwoTicks(_ sampler: MetricSampler) -> SystemSnapshot {
        var first = SystemSnapshot()
        sampler.collect(into: &first)
        Thread.sleep(forTimeInterval: 1.2)
        var second = SystemSnapshot()
        sampler.collect(into: &second)
        return second
    }

    /// Verifies CPU readings stay within range and process rows are sorted.
    func testCPUSampler() {
        let sampler = CPUSampler()
        let snapshot = collectTwoTicks(sampler)
        let usage = try! XCTUnwrap(snapshot.cpu?.usagePercent)
        XCTAssertTrue((0...100).contains(usage))

        let rows = sampler.collectProcesses()
        XCTAssertFalse(rows.isEmpty)
        let percentages = rows.map(\.primaryValue)
        XCTAssertEqual(percentages, percentages.sorted(by: >))
    }

    /// Verifies memory totals and per-process resident sizes.
    func testMemorySampler() {
        let sampler = MemorySampler()
        let snapshot = collectTwoTicks(sampler)
        let memory = try! XCTUnwrap(snapshot.memory)
        XCTAssertGreaterThan(memory.totalBytes, 0)
        XCTAssertGreaterThanOrEqual(memory.usedBytes, 0)
        XCTAssertTrue((0...100).contains(memory.usagePercent))

        let rows = sampler.collectProcesses()
        XCTAssertFalse(rows.isEmpty)
        XCTAssertTrue(rows.allSatisfy { ($0.byteCount ?? 0) > 0 })
    }

    /// Verifies non-negative network counters and nettop parsing while
    /// background traffic is generated.
    func testNetworkSampler() throws {
        let sampler = NetworkSampler()
        let traffic = Process()
        traffic.executableURL = URL(fileURLWithPath: "/sbin/ping")
        traffic.arguments = ["-c", "3", "127.0.0.1"]
        try? traffic.run()

        let snapshot = collectTwoTicks(sampler)
        let network = try! XCTUnwrap(snapshot.network)
        XCTAssertGreaterThanOrEqual(network.uploadBytesPerSecond, 0)
        XCTAssertGreaterThanOrEqual(network.downloadBytesPerSecond, 0)

        let rows = sampler.collectProcesses()
        XCTAssertTrue(rows.allSatisfy { $0.primaryValue >= 0 && ($0.secondaryValue ?? 0) >= 0 })
        traffic.waitUntilExit()
    }

    /// Verifies IOKit disk counters and per-process rusage access.
    func testDiskSampler() {
        let sampler = DiskSampler()
        let snapshot = collectTwoTicks(sampler)
        let disk = try! XCTUnwrap(snapshot.disk)
        XCTAssertGreaterThanOrEqual(disk.readBytesPerSecond, 0)
        XCTAssertGreaterThanOrEqual(disk.writeBytesPerSecond, 0)
        let rows = sampler.collectProcesses()
        XCTAssertTrue(rows.allSatisfy { $0.primaryValue >= 0 && ($0.secondaryValue ?? 0) >= 0 })
    }

    /// Verifies the engine skips disabled monitors entirely.
    func testEngineRespectsDisabledMonitors() {
        let defaults = UserDefaults(suiteName: "com.ministats.tests.engine")!
        defaults.removePersistentDomain(forName: "com.ministats.tests.engine")
        defer { defaults.removePersistentDomain(forName: "com.ministats.tests.engine") }

        let settings = MonitorSettings(defaults: defaults)
        settings.setEnabled(false, for: .disk)
        let engine = MetricsEngine(settings: settings) { _ in }

        XCTAssertNil(engine.processSamples(for: .disk))
        XCTAssertNotNil(engine.processSamples(for: .cpu))
    }
}

/// Tests for libproc-backed process ownership helpers.
final class ProcessStoreTests: XCTestCase {

    /// Verifies the current process is classified as user-terminable while
    /// the kernel task (pid 0) is classified as a system process.
    func testUserTerminableClassification() {
        XCTAssertTrue(ProcessStore.isUserTerminable(pid: getpid()))
        XCTAssertFalse(ProcessStore.isUserTerminable(pid: 0))
    }
}

/// Tests for the custom menu bar image renderer.
final class StatusBarImageRendererTests: XCTestCase {

    /// Builds a populated snapshot exercising every metric line.
    /// - Returns: Snapshot with non-zero representative values.
    private func makeSnapshot() -> SystemSnapshot {
        var snapshot = SystemSnapshot()
        snapshot.cpu = CPUReading(usagePercent: 7)
        snapshot.memory = MemoryReading(
            usedBytes: 9_663_676_416,
            totalBytes: 17_179_869_184
        )
        snapshot.network = NetworkReading(
            uploadBytesPerSecond: 2_048,
            downloadBytesPerSecond: 0
        )
        snapshot.disk = DiskReading(
            readBytesPerSecond: 1_572_864,
            writeBytesPerSecond: 524_288
        )
        return snapshot
    }

    /// Verifies one frame per enabled kind, ordered and non-overlapping.
    func testFrameGeometry() {
        let rendered = StatusBarImageRenderer.render(
            kinds: MetricKind.allCases,
            snapshot: makeSnapshot()
        )
        XCTAssertEqual(rendered.frames.map(\.kind), MetricKind.allCases)
        for index in 1..<rendered.frames.count {
            let previous = rendered.frames[index - 1]
            let current = rendered.frames[index]
            XCTAssertGreaterThan(current.x, previous.x + previous.width)
        }
        XCTAssertTrue(rendered.image.isTemplate)
    }

    /// Verifies the all-disabled placeholder renders without frames.
    func testPlaceholder() {
        let rendered = StatusBarImageRenderer.render(kinds: [], snapshot: SystemSnapshot())
        XCTAssertTrue(rendered.frames.isEmpty)
        XCTAssertGreaterThan(rendered.image.size.width, 0)
    }

    /// Verifies the template image keeps only a minimal edge inset so the
    /// status bar button does not show oversized horizontal padding.
    func testCompactSidePadding() throws {
        let rendered = StatusBarImageRenderer.render(
            kinds: MetricKind.allCases,
            snapshot: makeSnapshot()
        )
        XCTAssertEqual(rendered.frames.first?.x, 2)
        let last = try XCTUnwrap(rendered.frames.last)
        let rightInset = rendered.image.size.width - last.x - last.width
        XCTAssertEqual(rightInset, 2, accuracy: 1)
    }

    /// Verifies bar width and segment frames stay identical regardless of
    /// the live reading values, preventing menu bar reflow jitter.
    func testWidthIsStableAcrossReadings() {
        var idle = SystemSnapshot()
        idle.cpu = CPUReading(usagePercent: 0)
        idle.memory = MemoryReading(usedBytes: 0, totalBytes: 17_179_869_184)
        idle.network = NetworkReading(uploadBytesPerSecond: 0, downloadBytesPerSecond: 0)
        idle.disk = DiskReading(readBytesPerSecond: 0, writeBytesPerSecond: 0)

        var busy = SystemSnapshot()
        busy.cpu = CPUReading(usagePercent: 100)
        busy.memory = MemoryReading(
            usedBytes: 17_179_869_184,
            totalBytes: 17_179_869_184
        )
        busy.network = NetworkReading(
            uploadBytesPerSecond: 900 * 1024 * 1024,
            downloadBytesPerSecond: 50 * 1024 * 1024
        )
        busy.disk = DiskReading(
            readBytesPerSecond: 750 * 1024 * 1024,
            writeBytesPerSecond: 25 * 1024 * 1024
        )

        let idleRender = StatusBarImageRenderer.render(
            kinds: MetricKind.allCases, snapshot: idle
        )
        let busyRender = StatusBarImageRenderer.render(
            kinds: MetricKind.allCases, snapshot: busy
        )

        XCTAssertEqual(idleRender.image.size, busyRender.image.size)
        XCTAssertEqual(idleRender.frames.map(\.width), busyRender.frames.map(\.width))
        XCTAssertEqual(idleRender.frames.map(\.x), busyRender.frames.map(\.x))
    }

    /// Renders a dark-background preview PNG to /tmp for manual visual
    /// inspection against the reference design.
    func testWritePreviewImage() throws {
        let rendered = StatusBarImageRenderer.render(
            kinds: MetricKind.allCases,
            snapshot: makeSnapshot(),
            textColor: .white
        )
        rendered.image.isTemplate = false

        let scale: CGFloat = 3
        let pixelWidth = Int(rendered.image.size.width * scale)
        let pixelHeight = Int(rendered.image.size.height * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return XCTFail("Unable to create bitmap representation")
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(calibratedRed: 0.16, green: 0.16, blue: 0.28, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight).fill()
        rendered.image.draw(
            in: NSRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
        )
        NSGraphicsContext.restoreGraphicsState()

        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let outputURL = URL(fileURLWithPath: "/tmp/ministats_preview.png")
        try png.write(to: outputURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path))
    }
}

/// Smoke tests for the popover content controller and its refresh pipeline.
final class ProcessListViewControllerTests: XCTestCase {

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

    /// Verifies every metric kind builds its popover UI and drives the
    /// engine refresh path without crashing.
    func testPopoverLoadsForEveryKind() {
        let defaults = UserDefaults(suiteName: "com.ministats.tests.popover")!
        defaults.removePersistentDomain(forName: "com.ministats.tests.popover")
        defer { defaults.removePersistentDomain(forName: "com.ministats.tests.popover") }

        let settings = MonitorSettings(defaults: defaults)
        let engine = MetricsEngine(settings: settings) { _ in }

        for kind in MetricKind.allCases {
            let controller = ProcessListViewController(kind: kind, engine: engine)
            controller.loadView()
            controller.viewWillAppear()

            let refreshed = expectation(description: "refresh-\(kind.rawValue)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                refreshed.fulfill()
            }
            wait(for: [refreshed], timeout: 15)

            let table = findTableView(in: controller.view)
            XCTAssertNotNil(table, "Popover for \(kind.rawValue) must contain a table")

            // Horizontal scrolling must be fully disabled: no scroller and
            // no elastic rubber-band movement.
            let scrollView = table?.enclosingScrollView
            XCTAssertFalse(scrollView?.hasHorizontalScroller ?? true)
            XCTAssertEqual(
                scrollView?.horizontalScrollElasticity,
                NSScrollView.Elasticity.none
            )

            // Columns must fit inside the popover content width (380 minus
            // the 8-point scroll view insets on each side).
            if let table {
                let spacing = table.intercellSpacing.width
                    * CGFloat(max(table.tableColumns.count - 1, 0))
                let columnsWidth = table.tableColumns.reduce(0) { $0 + $1.width }
                XCTAssertLessThanOrEqual(
                    columnsWidth + spacing,
                    controller.view.bounds.width - 16 + 0.5,
                    "Columns for \(kind.rawValue) must not exceed the content width"
                )

                // Every table ends with a kill action column.
                let expectedColumns = (kind == .network || kind == .disk) ? 5 : 4
                XCTAssertEqual(table.tableColumns.count, expectedColumns)
                XCTAssertTrue(
                    table.tableColumns.contains { $0.identifier.rawValue == "kill" },
                    "Popover for \(kind.rawValue) must include a kill column"
                )

                if table.numberOfRows > 0,
                   let processColumn = table.tableColumns
                       .first(where: { $0.identifier.rawValue == "process" }),
                   let killColumn = table.tableColumns
                       .first(where: { $0.identifier.rawValue == "kill" }) {
                    let labelCell = table.delegate?.tableView?(
                        table, viewFor: processColumn, row: 0
                    ) as? CenteredLabelCellView
                    XCTAssertEqual(labelCell?.label.font?.pointSize, 10)
                    let hasCenterY = labelCell?.constraints.contains {
                        $0.firstAttribute == .centerY || $0.secondAttribute == .centerY
                    } ?? false
                    XCTAssertTrue(hasCenterY, "Process label must be vertically centered")

                    let killCell = table.delegate?.tableView?(
                        table, viewFor: killColumn, row: 0
                    ) as? KillButtonCellView
                    if let killCell {
                        let pid = pid_t(killCell.button.tag)
                        let expectedHidden = pid == ProcessInfo.processInfo.processIdentifier
                            || !ProcessStore.isUserTerminable(pid: pid)
                        XCTAssertEqual(killCell.button.isHidden, expectedHidden)
                    }
                }
            }

            let rowCount = table?.numberOfRows ?? 0
            if kind == .cpu || kind == .memory {
                XCTAssertGreaterThan(rowCount, 0, "Popover for \(kind.rawValue) should list processes")
            } else {
                XCTAssertGreaterThanOrEqual(rowCount, 0)
            }
            controller.viewWillDisappear()
        }
    }

    /// Renders the CPU popover content to a PNG in /tmp for manual visual
    /// inspection of table typography and alignment.
    func testWritePopoverPreviewImage() throws {
        let defaults = UserDefaults(suiteName: "com.ministats.tests.popoverpreview")!
        defaults.removePersistentDomain(forName: "com.ministats.tests.popoverpreview")
        defer { defaults.removePersistentDomain(forName: "com.ministats.tests.popoverpreview") }

        let settings = MonitorSettings(defaults: defaults)
        let engine = MetricsEngine(settings: settings) { _ in }
        let controller = ProcessListViewController(kind: .cpu, engine: engine)
        controller.loadView()
        controller.viewWillAppear()

        let refreshed = expectation(description: "popover-refresh")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            refreshed.fulfill()
        }
        wait(for: [refreshed], timeout: 15)
        controller.view.layoutSubtreeIfNeeded()

        // Headless runs skip clip-view tiling, so capture the table alone
        // at its exact production content width (364 points) instead of
        // relying on scroll view clipping during a root-view capture.
        guard let table = findTableView(in: controller.view) else {
            return XCTFail("Table view missing from popover hierarchy")
        }
        let contentWidth = controller.view.bounds.width - 16
        let tableBounds = NSRect(
            x: 0,
            y: 0,
            width: contentWidth,
            height: min(table.frame.height, 320)
        )
        table.frame = tableBounds
        guard let rep = table.bitmapImageRepForCachingDisplay(in: tableBounds) else {
            return XCTFail("Unable to create bitmap representation")
        }
        table.cacheDisplay(in: tableBounds, to: rep)

        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let outputURL = URL(fileURLWithPath: "/tmp/ministats_popover_preview.png")
        try png.write(to: outputURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path))
        controller.viewWillDisappear()
    }
}

/// In-memory launch-at-login controller that never touches the system
/// ServiceManagement database.
private final class MockLoginItemController: LoginItemControlling {

    /// Current in-memory registration state.
    var isEnabled = false

    /// Optional error injected to exercise the failure path.
    var errorToThrow: Error?

    /// Stores the requested state unless an error is injected.
    /// - Parameter enabled: Desired registration state.
    /// - Throws: The injected error, when present.
    func setEnabled(_ enabled: Bool) throws {
        if let errorToThrow {
            throw errorToThrow
        }
        isEnabled = enabled
    }
}

/// Tests for the Launch at Login menu item and its toggle behavior.
final class LoginItemSettingsTests: XCTestCase {

    /// Isolated defaults suite used per test run.
    private var defaults: UserDefaults!

    /// Creates a fresh suite and clears any previous state.
    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "com.ministats.tests.loginitem")
        defaults.removePersistentDomain(forName: "com.ministats.tests.loginitem")
    }

    /// Cleans up the temporary suite after each test.
    override func tearDown() {
        defaults.removePersistentDomain(forName: "com.ministats.tests.loginitem")
        defaults = nil
        super.tearDown()
    }

    /// Builds a controller wired to an isolated settings store and the
    /// supplied login-item mock.
    /// - Parameter login: Mock login-item controller.
    /// - Returns: Configured status bar controller.
    private func makeController(login: LoginItemControlling) -> StatusBarController {
        let settings = MonitorSettings(defaults: defaults)
        let engine = MetricsEngine(settings: settings) { _ in }
        return StatusBarController(
            settings: settings,
            engine: engine,
            loginItemManager: login
        )
    }

    /// Verifies the menu reflects login-item state and toggles through the
    /// item action without touching system registration.
    func testMenuReflectsStateAndToggles() {
        let login = MockLoginItemController()
        let controller = makeController(login: login)

        let menu = controller.makeSettingsMenu()
        let item = menu.items.first { $0.title == "Launch at Login" }
        XCTAssertNotNil(item)
        XCTAssertEqual(item?.state, .off)
        XCTAssertTrue(menu.items.contains { $0.title == "Quit MiniStats" })

        _ = item?.target?.perform(item?.action, with: item)
        XCTAssertTrue(login.isEnabled)
        XCTAssertEqual(item?.state, .on)

        let rebuilt = controller.makeSettingsMenu()
        let rebuiltItem = rebuilt.items.first { $0.title == "Launch at Login" }
        XCTAssertEqual(rebuiltItem?.state, .on)
    }

    /// Verifies a registration failure leaves both the mock and the menu
    /// checkmark unchanged, and routes the error through the presenter hook.
    func testFailedRegistrationLeavesStateUnchanged() {
        let login = MockLoginItemController()
        login.errorToThrow = NSError(domain: "com.ministats.tests", code: 1)
        let controller = makeController(login: login)

        var capturedError: Error?
        controller.loginItemErrorPresenter = { capturedError = $0 }

        let menu = controller.makeSettingsMenu()
        let item = menu.items.first { $0.title == "Launch at Login" }
        _ = item?.target?.perform(item?.action, with: item)

        XCTAssertFalse(login.isEnabled)
        XCTAssertEqual(item?.state, .off)
        XCTAssertNotNil(capturedError)
    }

    /// Verifies that simply constructing the controller and exercising its
    /// menu never creates an `NSStatusItem`. Creating one requires a Window
    /// Server connection, which is unavailable in headless CI and aborts with
    /// `CGSConnectionByID` (signal 6); the status item must stay lazy.
    func testStatusItemIsNotCreatedWithoutStart() {
        let settings = MonitorSettings(defaults: defaults)
        let engine = MetricsEngine(settings: settings) { _ in }
        var factoryCalls = 0

        let controller = StatusBarController(
            settings: settings,
            engine: engine,
            loginItemManager: MockLoginItemController(),
            statusItemFactory: {
                factoryCalls += 1
                fatalError("Status item factory must not run in headless tests")
            }
        )

        let menu = controller.makeSettingsMenu()
        XCTAssertNotNil(menu.items.first { $0.title == "Launch at Login" })
        XCTAssertEqual(factoryCalls, 0)
    }
}

/// Tests for the SMAppService-backed production login-item manager.
final class LoginItemManagerTests: XCTestCase {

    /// Verifies status querying is side-effect free and reports the test
    /// host as disabled because it is never registered as a login item.
    func testTestHostIsNotRegistered() {
        XCTAssertFalse(LoginItemManager().isEnabled)
    }
}
