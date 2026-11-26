import AppKit

/// Owns the single menu bar status item, renders one two-line segment per
/// enabled metric, performs click hit-testing, and manages detail popovers
/// plus the right-click settings menu.
final class StatusBarController: NSObject, NSMenuDelegate {

    /// Factory that creates the underlying menu bar status item. It is
    /// injected so unit tests can construct the controller without touching
    /// the Window Server: `NSStatusBar.system` aborts (CGSConnection not
    /// initialized) in headless CI sessions.
    private let statusItemFactory: () -> NSStatusItem

    /// Underlying menu bar item, created lazily on first GUI-only use so
    /// tests that only exercise menu/launch-at-login logic never initialize
    /// a Window Server connection.
    private lazy var statusItem: NSStatusItem = {
        let item = statusItemFactory()
        if let button = item.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseDown, .leftMouseUp, .rightMouseUp])
        }
        return item
    }()

    /// Persisted monitor configuration.
    private let settings: MonitorSettings

    /// Sampling engine used to build detail popovers.
    private let engine: MetricsEngine

    /// Controls whether the app launches automatically at login.
    private let loginItemManager: LoginItemControlling

    /// Latest aggregated readings received from the engine.
    private var snapshot = SystemSnapshot()

    /// Currently rendered clickable segment frames.
    private var frames: [SegmentFrame] = []

    /// Width of the currently assigned template image.
    private var imageWidth: CGFloat = 0

    /// Currently presented detail popover, if any.
    private var popover: NSPopover?

    /// Metric kind bound to the presented popover.
    private var popoverKind: MetricKind?

    /// Whether a popover was visible when the current mouse-down began.
    /// Transient popovers self-close on mouse-down outside their frame, so
    /// this flag restores deterministic toggle behavior on mouse-up.
    private var popoverVisibleAtMouseDown = false

    /// Presents launch-at-login failures. Lazily bound to a modal alert in
    /// production; tests replace it to avoid blocking on a window.
    lazy var loginItemErrorPresenter: (Error) -> Void = { [weak self] error in
        self?.presentLoginItemError(error)
    }

    /// Creates the controller without initializing the menu bar item.
    /// - Parameters:
    ///   - settings: Monitor configuration.
    ///   - engine: Sampling engine for detail popovers.
    ///   - loginItemManager: Launch-at-login controller, overridable in tests.
    ///   - statusItemFactory: Closure that vends the status item; defaults to
    ///     the system menu bar item and is only invoked lazily on first use.
    init(settings: MonitorSettings,
         engine: MetricsEngine,
         loginItemManager: LoginItemControlling = LoginItemManager(),
         statusItemFactory: @escaping () -> NSStatusItem = {
             NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
         }) {
        self.settings = settings
        self.engine = engine
        self.loginItemManager = loginItemManager
        self.statusItemFactory = statusItemFactory
        super.init()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsChanged(_:)),
            name: .monitorSettingsChanged,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationResignedActive),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(popoverDidClose(_:)),
            name: NSPopover.didCloseNotification,
            object: nil
        )
    }

    /// Activates the menu bar presence by forcing lazy status item creation
    /// and the first image render. Called once by the app delegate; unit
    /// tests omit it so they never open a Window Server connection.
    func start() {
        _ = statusItem
        rebuildImage()
    }

    // MARK: - Image rendering

    /// Applies a fresh system snapshot and re-renders the status item image.
    /// - Parameter snapshot: Latest aggregated readings.
    func update(_ snapshot: SystemSnapshot) {
        self.snapshot = snapshot
        rebuildImage()
    }

    /// Redraws the template image from the enabled metrics and resizes the
    /// status item to fit it exactly.
    private func rebuildImage() {
        guard let button = statusItem.button else { return }

        let rendered = StatusBarImageRenderer.render(
            kinds: settings.enabledKinds,
            snapshot: snapshot
        )
        button.title = ""
        button.image = rendered.image
        button.imagePosition = .imageOnly
        statusItem.length = rendered.image.size.width

        frames = rendered.frames
        imageWidth = rendered.image.size.width
    }

    // MARK: - Click handling

    /// Handles mouse events on the status bar button. Mouse-down only
    /// records popover visibility; mouse-up performs the actual action.
    /// - Parameter sender: Status bar button that sent the action.
    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }

        if event.type == .leftMouseDown {
            popoverVisibleAtMouseDown = popover?.isShown ?? false
            return
        }

        let isContextClick = event.type == .rightMouseUp
            || event.modifierFlags.contains(.control)
        if isContextClick || settings.enabledKinds.isEmpty {
            showSettingsMenu()
            return
        }

        let point = sender.convert(event.locationInWindow, from: nil)
        guard let kind = hitTest(x: point.x, buttonWidth: sender.bounds.width) else {
            return
        }

        // A transient popover already self-closed on mouse-down; clicking
        // the same segment again must therefore act as a toggle-to-close.
        if popoverVisibleAtMouseDown && popoverKind == kind {
            closePopover()
            return
        }

        let anchorRect = anchorRect(for: kind, button: sender) ?? sender.bounds
        showPopover(for: kind, anchorRect: anchorRect)
    }

    /// Resolves the metric segment under a click point.
    /// - Parameters:
    ///   - x: Click X coordinate in button bounds.
    ///   - buttonWidth: Current button width.
    /// - Returns: Matched metric kind, or the nearest segment as a fallback.
    private func hitTest(x: CGFloat, buttonWidth: CGFloat) -> MetricKind? {
        guard !frames.isEmpty else { return nil }
        let imageOriginX = (buttonWidth - imageWidth) / 2

        if let direct = frames.first(where: { frame in
            x >= imageOriginX + frame.x
                && x <= imageOriginX + frame.x + frame.width
        }) {
            return direct.kind
        }

        return frames.min {
            let leftMidX = imageOriginX + $0.x + $0.width / 2
            let rightMidX = imageOriginX + $1.x + $1.width / 2
            return abs(leftMidX - x) < abs(rightMidX - x)
        }?.kind
    }

    /// Converts an image-space segment frame into button-bounds
    /// coordinates so the popover arrow can anchor to the exact segment.
    /// - Parameters:
    ///   - kind: Metric category to locate.
    ///   - button: Status bar button hosting the image.
    /// - Returns: Segment rect in button bounds, or nil when unavailable.
    private func anchorRect(for kind: MetricKind,
                            button: NSStatusBarButton) -> NSRect? {
        guard let frame = frames.first(where: { $0.kind == kind }) else {
            return nil
        }
        let imageOriginX = (button.bounds.width - imageWidth) / 2
        return NSRect(
            x: imageOriginX + frame.x,
            y: 0,
            width: frame.width,
            height: button.bounds.height
        )
    }

    // MARK: - Settings menu

    /// Builds and presents the right-click settings menu.
    private func showSettingsMenu() {
        statusItem.menu = makeSettingsMenu()
        statusItem.button?.performClick(nil)
    }

    /// Builds the settings menu from the current monitor flags and the
    /// system launch-at-login state.
    /// - Returns: Populated menu ready to assign to the status item.
    func makeSettingsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self

        let versionItem = NSMenuItem(
            title: "MiniStats \(AppVersion.displayString)",
            action: nil,
            keyEquivalent: ""
        )
        versionItem.isEnabled = false
        menu.addItem(versionItem)
        menu.addItem(.separator())

        for kind in MetricKind.allCases {
            let item = NSMenuItem(
                title: "Show \(kind.displayName)",
                action: #selector(toggleMonitor(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.state = settings.isEnabled(kind) ? .on : .off
            item.representedObject = kind.rawValue
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let loginItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin(_:)),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.state = loginItemManager.isEnabled ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(
            title: "Quit MiniStats",
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    /// Resets the status item menu after the settings menu closes.
    /// - Parameter menu: Menu that closed.
    func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil
    }

    /// Toggles one monitor flag from the settings menu.
    /// - Parameter item: Menu item carrying the metric kind raw value.
    @objc private func toggleMonitor(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String,
              let kind = MetricKind(rawValue: raw) else {
            return
        }
        settings.toggle(kind)
    }

    /// Toggles launch-at-login registration from the settings menu.
    /// - Parameter item: Menu item whose checkmark reflects the new state.
    @objc private func toggleLaunchAtLogin(_ item: NSMenuItem) {
        let enabled = !loginItemManager.isEnabled
        do {
            try loginItemManager.setEnabled(enabled)
            item.state = enabled ? .on : .off
        } catch {
            loginItemErrorPresenter(error)
        }
    }

    /// Presents a modal alert explaining a launch-at-login registration
    /// failure; the menu checkmark is left unchanged.
    /// - Parameter error: Error thrown by the ServiceManager API.
    private func presentLoginItemError(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Unable to Update Launch at Login"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// Terminates the application.
    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Popover management

    /// Opens the detail popover for a kind, anchoring its arrow to the
    /// clicked segment rect.
    /// - Parameters:
    ///   - kind: Metric category to display.
    ///   - anchorRect: Segment rect in status button coordinates.
    private func showPopover(for kind: MetricKind, anchorRect: NSRect) {
        closePopover()

        let controller = ProcessListViewController(kind: kind, engine: engine)
        let popover = NSPopover()
        popover.contentViewController = controller
        // Transient: any click outside the popover dismisses it automatically.
        popover.behavior = .transient
        popover.animates = false
        popover.contentSize = NSSize(width: 380, height: 400)

        guard let button = statusItem.button else { return }
        popover.show(relativeTo: anchorRect, of: button, preferredEdge: .minY)

        self.popover = popover
        self.popoverKind = kind
    }

    /// Closes the current detail popover, if any.
    private func closePopover() {
        popover?.performClose(nil)
        popover = nil
        popoverKind = nil
    }

    /// Clears popover state after the system closes a transient popover.
    /// - Parameter notification: Popover close notification.
    @objc private func popoverDidClose(_ notification: Notification) {
        guard let closing = notification.object as? NSPopover,
              closing === popover else {
            return
        }
        popover = nil
        popoverKind = nil
    }

    /// Closes the popover whenever the application loses focus.
    @objc private func applicationResignedActive() {
        closePopover()
    }

    /// Reacts to a monitor flag change: closes a popover whose metric was
    /// disabled and rebuilds the title.
    /// - Parameter notification: Settings change notification.
    @objc private func settingsChanged(_ notification: Notification) {
        guard let raw = notification.userInfo?[MonitorSettings.userInfoKindKey] as? String,
              let kind = MetricKind(rawValue: raw) else {
            return
        }
        if popoverKind == kind && !settings.isEnabled(kind) {
            closePopover()
        }
        rebuildImage()
    }
}
