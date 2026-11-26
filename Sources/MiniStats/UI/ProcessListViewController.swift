import AppKit
import Darwin

/// Table column identifiers reused by the data source and cell views.
private enum ColumnIdentifier {
    static let process = NSUserInterfaceItemIdentifier("process")
    static let pid = NSUserInterfaceItemIdentifier("pid")
    static let primary = NSUserInterfaceItemIdentifier("primary")
    static let secondary = NSUserInterfaceItemIdentifier("secondary")
    static let kill = NSUserInterfaceItemIdentifier("kill")
}

/// Popover content controller showing live per-process measurements for one
/// metric kind. Data refreshes every two seconds while the popover is visible
/// and stops automatically once dismissed.
final class ProcessListViewController: NSViewController {

    /// Maximum number of rows displayed in the popover.
    private let rowLimit = 20

    /// Metric category presented by this popover.
    private let kind: MetricKind

    /// Data source vending per-process samples.
    private let engine: ProcessSampleProviding

    /// Currently displayed process rows.
    private var rows: [ProcessSample] = []

    /// Two-second refresh timer, alive only while the view is visible.
    private var refreshTimer: Timer?

    /// Bold metric name header.
    private let headerLabel = NSTextField(labelWithString: "")

    /// Aggregate system total shown under the header.
    private let totalLabel = NSTextField(labelWithString: "")

    /// Scroll container for the process table.
    private let scrollView = NSScrollView()

    /// Process table view.
    private let tableView = NSTableView()

    /// Footer quit button.
    private let quitButton = NSButton()

    /// Creates the popover content controller.
    /// - Parameters:
    ///   - kind: Metric category to display.
    ///   - engine: Data source providing process rows.
    init(kind: MetricKind, engine: ProcessSampleProviding) {
        self.kind = kind
        self.engine = engine
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 380, height: 400)
    }

    /// Interface builder construction is unsupported.
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Builds the view hierarchy programmatically.
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 400))
        buildLayout()
    }

    /// Starts the refresh timer when the popover appears.
    override func viewWillAppear() {
        super.viewWillAppear()
        refresh()
        refreshTimer = Timer.scheduledTimer(
            withTimeInterval: 2,
            repeats: true
        ) { [weak self] _ in
            self?.refresh()
        }
    }

    /// Stops the refresh timer when the popover disappears.
    override func viewWillDisappear() {
        super.viewWillDisappear()
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    /// Builds labels, table and footer constraints.
    private func buildLayout() {
        headerLabel.stringValue = kind.displayName
        headerLabel.font = .systemFont(ofSize: 13, weight: .bold)

        totalLabel.font = .systemFont(ofSize: 11)
        totalLabel.textColor = .secondaryLabelColor

        configureTableColumns()
        // The plain style has no built-in card padding, so the static column
        // widths map one-to-one onto the drawn rows inside the fixed-width
        // popover.
        tableView.style = .plain
        tableView.usesAlternatingRowBackgroundColors = true
        // Fixed row height lets the cell views center their content on the
        // exact vertical midpoint of every row.
        tableView.rowHeight = 22
        // Pin spacing explicitly to keep the column geometry deterministic.
        tableView.intercellSpacing = NSSize(width: 6, height: 0)
        // The popover has a fixed width, so static column widths (summing to
        // the exact content width) keep layout deterministic everywhere.
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.dataSource = self
        tableView.delegate = self

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        // Column widths already sum to the exact content width, so disable
        // horizontal rubber-band scrolling and any hidden horizontal bounce.
        scrollView.horizontalScrollElasticity = .none
        scrollView.drawsBackground = false

        quitButton.title = "Quit MiniStats"
        quitButton.bezelStyle = .rounded
        quitButton.target = self
        quitButton.action = #selector(quitClicked)

        for subview in [headerLabel, totalLabel, scrollView, quitButton] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }

        NSLayoutConstraint.activate([
            headerLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            headerLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            headerLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),

            totalLabel.leadingAnchor.constraint(equalTo: headerLabel.leadingAnchor),
            totalLabel.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 2),
            totalLabel.trailingAnchor.constraint(equalTo: headerLabel.trailingAnchor),

            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            scrollView.topAnchor.constraint(equalTo: totalLabel.bottomAnchor, constant: 8),

            quitButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            quitButton.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 8),
            quitButton.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
            quitButton.widthAnchor.constraint(equalToConstant: 150)
        ])
    }

    /// Adds table columns appropriate for the presented metric. Every table
    /// ends with a kill action column. Widths are static and, together with
    /// the 6-point intercell spacing, sum to the 364-point popover content
    /// width: four columns use 346 + 3*6, five columns use 340 + 4*6.
    private func configureTableColumns() {
        let processColumn = NSTableColumn(identifier: ColumnIdentifier.process)
        processColumn.title = "Process"
        processColumn.width = showsSecondaryColumn ? 116 : 142

        let pidColumn = NSTableColumn(identifier: ColumnIdentifier.pid)
        pidColumn.title = "PID"
        pidColumn.width = showsSecondaryColumn ? 42 : 46
        pidColumn.headerCell.alignment = .right

        let primaryColumn = NSTableColumn(identifier: ColumnIdentifier.primary)
        primaryColumn.title = primaryColumnTitle
        primaryColumn.width = showsSecondaryColumn ? 70 : 116
        primaryColumn.headerCell.alignment = .right

        tableView.addTableColumn(processColumn)
        tableView.addTableColumn(pidColumn)
        tableView.addTableColumn(primaryColumn)

        if showsSecondaryColumn {
            let secondaryColumn = NSTableColumn(identifier: ColumnIdentifier.secondary)
            secondaryColumn.title = secondaryColumnTitle
            secondaryColumn.width = 70
            secondaryColumn.headerCell.alignment = .right
            tableView.addTableColumn(secondaryColumn)
        }

        let killColumn = NSTableColumn(identifier: ColumnIdentifier.kill)
        killColumn.title = ""
        killColumn.width = 42
        tableView.addTableColumn(killColumn)
    }

    /// Whether the metric needs a second value column.
    private var showsSecondaryColumn: Bool {
        kind == .network || kind == .disk
    }

    /// Title of the primary value column.
    private var primaryColumnTitle: String {
        switch kind {
        case .cpu:
            return "CPU"
        case .memory:
            return "Memory"
        case .network:
            return "Down"
        case .disk:
            return "Read"
        }
    }

    /// Title of the secondary value column.
    private var secondaryColumnTitle: String {
        kind == .network ? "Up" : "Write"
    }

    /// Fetches a fresh batch of process rows off the main thread.
    private func refresh() {
        let kind = self.kind
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let samples = self.engine.processSamples(for: kind)
            DispatchQueue.main.async {
                guard let samples else {
                    self.view.window?.close()
                    return
                }
                self.rows = Array(samples.prefix(self.rowLimit))
                self.updateTotalLabel()
                self.tableView.reloadData()
            }
        }
    }

    /// Updates the aggregate system total label from the latest snapshot.
    private func updateTotalLabel() {
        let snapshot = engine.latestSnapshot()
        switch kind {
        case .cpu:
            totalLabel.stringValue = "Total: \(Format.percentClamped(snapshot.cpu?.usagePercent ?? 0))"
        case .memory:
            let memory = snapshot.memory
            totalLabel.stringValue = "Used: \(Format.bytes(memory?.usedBytes ?? 0)) / "
                + Format.bytes(memory?.totalBytes ?? 0)
                + " (\(Format.percentClamped(memory?.usagePercent ?? 0)))"
        case .network:
            let network = snapshot.network
            totalLabel.stringValue = "↓ \(Format.rate(network?.downloadBytesPerSecond ?? 0))   "
                + "↑ \(Format.rate(network?.uploadBytesPerSecond ?? 0))"
        case .disk:
            let disk = snapshot.disk
            totalLabel.stringValue = "R \(Format.rate(disk?.readBytesPerSecond ?? 0))   "
                + "W \(Format.rate(disk?.writeBytesPerSecond ?? 0))"
        }
    }

    /// Formats the cell text for a row and column identifier.
    /// - Parameters:
    ///   - row: Row index.
    ///   - identifier: Column identifier.
    /// - Returns: Formatted cell string.
    private func cellText(for row: Int, identifier: NSUserInterfaceItemIdentifier) -> String {
        let sample = rows[row]
        switch identifier {
        case ColumnIdentifier.process:
            return sample.name
        case ColumnIdentifier.pid:
            return "\(sample.pid)"
        case ColumnIdentifier.primary:
            switch kind {
            case .cpu:
                return Format.percentRaw(sample.primaryValue)
            case .memory:
                return "\(Format.bytes(sample.byteCount ?? 0))  \(Format.percentRaw(sample.primaryValue))"
            case .network, .disk:
                return Format.rate(sample.primaryValue)
            }
        case ColumnIdentifier.secondary:
            return Format.rate(sample.secondaryValue ?? 0)
        default:
            return ""
        }
    }

    /// Terminates the application from the popover footer.
    @objc private func quitClicked() {
        NSApp.terminate(nil)
    }

    /// Sends SIGTERM to the process identified by the clicked kill button.
    /// The button is only exposed for processes owned by the current user,
    /// so the signal needs no privilege escalation.
    /// - Parameter sender: Kill button whose tag carries the target pid.
    @objc fileprivate func killClicked(_ sender: NSButton) {
        let pid = pid_t(sender.tag)
        guard pid > 0 else { return }
        kill(pid, SIGTERM)
    }
}

// MARK: - NSTableViewDataSource, NSTableViewDelegate

extension ProcessListViewController: NSTableViewDataSource, NSTableViewDelegate {

    /// Returns the number of process rows.
    /// - Parameter tableView: Table view requesting the count.
    /// - Returns: Row count.
    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    /// Creates or reuses a cell view for the requested row and column.
    /// Text columns use a vertically centered label cell while the final
    /// action column hosts a kill button that is hidden for system processes.
    /// - Parameters:
    ///   - tableView: Table view requesting the cell.
    ///   - tableColumn: Column the cell belongs to.
    ///   - row: Row index.
    /// - Returns: Configured cell view.
    func tableView(_ tableView: NSTableView,
                   viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        guard let identifier = tableColumn?.identifier else { return nil }
        let sample = rows[row]

        if identifier == ColumnIdentifier.kill {
            let cell: KillButtonCellView
            if let reused = tableView.makeView(withIdentifier: identifier, owner: self)
                as? KillButtonCellView {
                cell = reused
            } else {
                cell = KillButtonCellView(
                    target: self,
                    action: #selector(killClicked(_:))
                )
            }
            cell.configure(pid: sample.pid, enabled: isKillVisible(for: sample))
            return cell
        }

        let cell: CenteredLabelCellView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self)
            as? CenteredLabelCellView {
            cell = reused
        } else {
            cell = CenteredLabelCellView(
                identifier: identifier,
                font: cellFont(for: identifier),
                alignment: cellAlignment(for: identifier)
            )
        }
        cell.label.stringValue = cellText(for: row, identifier: identifier)
        return cell
    }

    /// Returns whether the kill button should be shown for a row. The
    /// button is reserved for user-owned processes and hidden for the
    /// running MiniStats instance itself.
    /// - Parameter sample: Row data to evaluate.
    /// - Returns: true when terminating the process is appropriate.
    private func isKillVisible(for sample: ProcessSample) -> Bool {
        guard sample.pid != ProcessInfo.processInfo.processIdentifier else {
            return false
        }
        return ProcessStore.isUserTerminable(pid: sample.pid)
    }

    /// Returns the cell font for a column. Process names use the standard
    /// proportional font while numeric columns use tabular digits so values
    /// stay aligned without jitter during refreshes.
    /// - Parameter identifier: Column identifier.
    /// - Returns: Font appropriate for the column content.
    private func cellFont(for identifier: NSUserInterfaceItemIdentifier) -> NSFont {
        identifier == ColumnIdentifier.process
            ? .systemFont(ofSize: 10, weight: .regular)
            : .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
    }

    /// Returns the cell alignment for a column: left for process names,
    /// right for numeric values.
    /// - Parameter identifier: Column identifier.
    /// - Returns: Text alignment for the column.
    private func cellAlignment(for identifier: NSUserInterfaceItemIdentifier) -> NSTextAlignment {
        identifier == ColumnIdentifier.process ? .left : .right
    }

    /// Supplies a hover tooltip with the full process name, but only when
    /// the rendered name is wider than the column and therefore truncated.
    /// - Parameters:
    ///   - tableView: Table view requesting the tooltip.
    ///   - cell: Cell under the mouse cursor.
    ///   - rect: In-out tooltip anchor rectangle.
    ///   - tableColumn: Column under the mouse cursor.
    ///   - row: Row index under the mouse cursor.
    ///   - mouseLocation: Mouse location in table coordinates.
    /// - Returns: Full process name when truncated, otherwise an empty string.
    func tableView(_ tableView: NSTableView,
                   toolTipFor cell: NSCell,
                   rect: NSRectPointer,
                   tableColumn: NSTableColumn?,
                   row: Int,
                   mouseLocation: NSPoint) -> String {
        guard tableColumn?.identifier == ColumnIdentifier.process,
              row >= 0, row < rows.count,
              let column = tableColumn else {
            return ""
        }
        let name = rows[row].name
        let requiredWidth = (name as NSString).size(
            withAttributes: [.font: cellFont(for: ColumnIdentifier.process)]
        ).width
        return requiredWidth > column.width ? name : ""
    }
}

/// Table cell view that keeps a single label strictly centered on the
/// vertical midpoint of the row via Auto Layout, regardless of row height.
final class CenteredLabelCellView: NSTableCellView {

    /// Text label rendered inside the cell.
    let label: NSTextField

    /// Creates a reusable label cell with fixed vertical centering.
    /// - Parameters:
    ///   - identifier: Reuse identifier of the owning table column.
    ///   - font: Font applied to the label.
    ///   - alignment: Text alignment applied to the label.
    init(identifier: NSUserInterfaceItemIdentifier,
         font: NSFont,
         alignment: NSTextAlignment) {
        label = NSTextField(labelWithString: "")
        super.init(frame: .zero)
        self.identifier = identifier
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = font
        label.alignment = alignment
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    /// Interface builder construction is unsupported.
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Table cell view hosting a compact process termination button that is
/// vertically centered inside the row.
final class KillButtonCellView: NSTableCellView {

    /// Button that sends SIGTERM to the row's process.
    let button: NSButton

    /// Creates a reusable action cell wired to the popover controller.
    /// - Parameters:
    ///   - target: Object receiving the action message.
    ///   - action: Selector invoked on click.
    init(target: AnyObject, action: Selector) {
        button = NSButton(title: "Kill", target: target, action: action)
        super.init(frame: .zero)
        identifier = ColumnIdentifier.kill
        button.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .rounded
        button.font = .systemFont(ofSize: 10, weight: .regular)
        addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: centerXAnchor),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.widthAnchor.constraint(equalToConstant: 38)
        ])
    }

    /// Interface builder construction is unsupported.
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Applies the row's pid and visibility state to the button.
    /// - Parameters:
    ///   - pid: Process identifier signaled when the button is clicked.
    ///   - enabled: true for user-owned processes, false for system ones.
    func configure(pid: pid_t, enabled: Bool) {
        button.tag = Int(pid)
        button.isHidden = !enabled
    }
}
