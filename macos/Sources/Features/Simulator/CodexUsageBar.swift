import AppKit

/// Attached below the entire terminal window. The workspace socket alone isn't evidence
/// that a particular terminal is running a Herdr client.
final class CodexUsageBar: NSView {
    var foregroundPIDs: (() -> [Int])?
    let totals = NSTextField(labelWithString: "")
    let targets = RunTargetControl()
    private let details = NSButton()
    var detailsChanged: ((Bool) -> Void)?
    private var hasResources = false
    private var stacked = false
    private var glassHeight: NSLayoutConstraint?
    private var centerOffsets: [NSLayoutConstraint] = []
    private var totalCenter: NSLayoutConstraint?
    private var totalLimit: NSLayoutConstraint?
    private let notes = NSButton()
    private let todos = NSButton()
    private lazy var todoInset = todos.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12)
    var toggleTodos: (() -> Void)?

    @objc private func showTodos() { toggleTodos?() }

    func setTodoProgress(_ text: String) {
        todos.title = text
        todos.isHidden = false
        todoInset.isActive = true
        todos.toolTip = "Daily tasks (⌘⌥T)"
    }

    var toggleNotes: (() -> Void)?
    var herdrChanged: ((Bool) -> Void)?

    @objc private func showNotes() { toggleNotes?() }
    private let label = NSTextField(labelWithString: "")
    private let refresh = NSButton()
    private let progress = NSProgressIndicator()
    private lazy var progressWidth = progress.widthAnchor.constraint(equalToConstant: 0)
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)
    private var monitor: Task<Void, Never>?
    private var request: Task<Void, Never>?
    private var nextRead = Date.distantPast
    private var active = false

    func install(in container: NSView, terminal: NSView, panel: NSView, notesPanel: NSView? = nil,
                 header: NSView? = nil, todoPanel: NSView? = nil, resources: NSView? = nil) {
        container.addSubview(self)
        if let resources {
            hasResources = true
            details.isHidden = false
            totals.leadingAnchor.constraint(equalTo: details.trailingAnchor, constant: 14).isActive = true
            totalLimit?.isActive = true
            container.addSubview(resources)
            resources.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                resources.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                resources.topAnchor.constraint(equalTo: container.topAnchor),
                resources.bottomAnchor.constraint(equalTo: topAnchor),
            ])
        }
        panel.translatesAutoresizingMaskIntoConstraints = false
        terminal.translatesAutoresizingMaskIntoConstraints = false
        let first = notesPanel ?? panel
        if let notesPanel, let header {
            container.addSubview(notesPanel)
            container.addSubview(header)
            if let todoPanel {
                container.addSubview(todoPanel)
                todoPanel.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    todoPanel.trailingAnchor.constraint(equalTo: panel.leadingAnchor),
                    todoPanel.topAnchor.constraint(equalTo: header.bottomAnchor),
                    todoPanel.bottomAnchor.constraint(equalTo: topAnchor),
                ])
            }
            notesPanel.translatesAutoresizingMaskIntoConstraints = false
            header.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                header.topAnchor.constraint(equalTo: container.topAnchor),
                header.leadingAnchor.constraint(equalTo: notesPanel.leadingAnchor),
                header.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                notesPanel.trailingAnchor.constraint(equalTo: todoPanel?.leadingAnchor ?? panel.leadingAnchor),
                notesPanel.topAnchor.constraint(equalTo: header.bottomAnchor),
                notesPanel.bottomAnchor.constraint(equalTo: topAnchor),
                terminal.widthAnchor.constraint(greaterThanOrEqualToConstant: 0),
            ])
        }
        NSLayoutConstraint.activate([
            terminal.topAnchor.constraint(equalTo: container.topAnchor),
            terminal.leadingAnchor.constraint(equalTo: resources?.trailingAnchor ?? container.leadingAnchor),
            terminal.bottomAnchor.constraint(equalTo: topAnchor),
            terminal.trailingAnchor.constraint(equalTo: first.leadingAnchor),
            panel.topAnchor.constraint(equalTo: header?.bottomAnchor ?? container.topAnchor),
            panel.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: topAnchor),
            leadingAnchor.constraint(equalTo: container.leadingAnchor),
            trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.075, alpha: 1).cgColor
        isHidden = true
        height.isActive = true

        // Match the side and bottom gaps so both corner arcs share a center.
        let margin: CGFloat = 6
        let radius: CGFloat = 16 - margin
        let content: NSView
        let material: NSView
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = radius
            content = NSView()
            glass.contentView = content
            material = glass
        } else {
            let effect = NSVisualEffectView()
            effect.material = .hudWindow
            effect.blendingMode = .withinWindow
            effect.wantsLayer = true
            effect.layer?.cornerRadius = radius
            effect.layer?.masksToBounds = true
            content = effect
            material = effect
        }
        material.translatesAutoresizingMaskIntoConstraints = false
        addSubview(material)
        let inset = material.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margin)
        inset.priority = .defaultHigh
        NSLayoutConstraint.activate([
            material.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margin),
            inset,
            material.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        glassHeight = material.heightAnchor.constraint(equalToConstant: 36 - 2 * margin)
        glassHeight?.isActive = true
        totals.translatesAutoresizingMaskIntoConstraints = false
        totals.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        totals.lineBreakMode = .byTruncatingTail
        totals.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        content.addSubview(totals)
        details.title = "Detailed stats"
        details.setButtonType(.toggle)
        details.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        details.imagePosition = .imageLeading
        details.imageScaling = .scaleProportionallyDown
        details.isBordered = false
        details.isHidden = true
        details.target = self
        details.action = #selector(toggleDetails)
        details.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(details)
        details.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10).isActive = true
        details.centerYAnchor.constraint(equalTo: totals.centerYAnchor).isActive = true
        details.heightAnchor.constraint(equalToConstant: 20).isActive = true
        notes.title = "Notes"
        notes.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        notes.isBordered = false
        notes.target = self
        notes.action = #selector(showNotes)
        notes.toolTip = "Toggle workspace notes (⌘⇧N)"
        notes.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(notes)
        todos.isHidden = true
        todos.font = notes.font
        todos.isBordered = false
        todos.target = self
        todos.action = #selector(showTodos)
        todos.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(todos)
        todos.centerYAnchor.constraint(equalTo: notes.centerYAnchor).isActive = true
        todos.trailingAnchor.constraint(equalTo: notes.leadingAnchor, constant: -12).isActive = true
        progress.style = .bar
        progress.controlSize = .small
        progress.isIndeterminate = false
        progress.isHidden = true
        progress.maxValue = 100
        progress.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(progress)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(label)
        refresh.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh Codex usage")
        refresh.isBordered = false
        refresh.controlSize = .small
        refresh.toolTip = "Refresh Codex usage"
        refresh.target = self
        refresh.action = #selector(reload)
        refresh.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(refresh)
        centerOffsets = [notes, progress, label, refresh].map { $0.centerYAnchor.constraint(equalTo: content.centerYAnchor) }
        NSLayoutConstraint.activate(centerOffsets)
        totalCenter = totals.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        totalCenter?.isActive = true
        content.addSubview(targets)
        targets.trailingAnchor.constraint(equalTo: todos.leadingAnchor, constant: -12).isActive = true
        targets.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 8).isActive = true
        targets.centerYAnchor.constraint(equalTo: todos.centerYAnchor).isActive = true
        totalLimit = totals.trailingAnchor.constraint(lessThanOrEqualTo: targets.leadingAnchor, constant: -12)
        NSLayoutConstraint.activate([
            totals.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 10),
            totals.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -10),
            notes.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 8),
            progress.leadingAnchor.constraint(equalTo: notes.trailingAnchor, constant: 8),
            progressWidth,
            label.leadingAnchor.constraint(equalTo: progress.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: refresh.leadingAnchor, constant: -4),
            refresh.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -5),
            refresh.widthAnchor.constraint(equalToConstant: 24),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    nonisolated static func isHerdr(_ pid: Int?) -> Bool {
        guard let pid, let id = Int32(exactly: pid), id > 0 else { return false }
        var name = [CChar](repeating: 0, count: 256)
        let count = proc_name(id, &name, UInt32(name.count))
        guard count > 0 else { return false }
        return String(bytes: name.prefix(Int(count)).map { UInt8(bitPattern: $0) }, encoding: .utf8) == "herdr"
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        monitor?.cancel()
        setActive(false)
        guard window != nil else { return }
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                guard self != nil else { return }
                self?.updateVisibility()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func updateVisibility() {
        // Do not resize the phone or restart the CLI whenever a window
        // briefly covers this terminal.
        guard window?.occlusionState.contains(.visible) == true else { return }
        setActive(foregroundPIDs?().contains(where: { Self.isHerdr($0) }) == true)
        if active { targets.refresh() }
        if active && nextRead <= Date() { reload() }
    }

    override func layout() {
        super.layout()
        let narrow = hasResources && bounds.width < 1070
        guard narrow != stacked else { return }
        stacked = narrow
        totalLimit?.isActive = hasResources && !narrow
        height.constant = active ? (narrow ? 56 : 36) : 0
        glassHeight?.constant = narrow ? 44 : 24
        totalCenter?.constant = narrow ? 10 : 0
        for offset in centerOffsets { offset.constant = narrow ? -10 : 0 }
    }

    @objc private func toggleDetails() {
        let open = details.state == .on
        updateDetails(open)
        detailsChanged?(open)
    }

    private func updateDetails(_ open: Bool) {
        details.state = open ? .on : .off
        details.image = NSImage(systemSymbolName: open ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
        details.toolTip = open ? "Hide workspace CPU and RAM" : "Show workspace CPU and RAM"
    }

    private func setActive(_ enabled: Bool) {
        guard enabled != active else { return }
        active = enabled
        updateDetails(false)
        herdrChanged?(enabled)
        isHidden = !enabled
        height.constant = enabled ? (stacked ? 56 : 36) : 0
        if !enabled {
            request?.cancel()
            request = nil
            label.stringValue = ""
            label.toolTip = nil
            nextRead = .distantPast
        }
    }

    @objc private func reload() {
        guard active, request == nil else { return }
        nextRead = Date().addingTimeInterval(30)
        refresh.isEnabled = false
        if label.stringValue.isEmpty { display([], message: "Checking…") }
        request = Task { [weak self] in
            do {
                let readings = try await CodexUsageReader.read()
                guard !Task.isCancelled else { return }
                self?.display(readings)
            } catch {
                guard !Task.isCancelled else { return }
                let missing = error as? CodexUsageReader.Failure == .missingClient
                self?.display([], message: missing ? "Client unavailable" : "Usage unavailable")
            }
            self?.refresh.isEnabled = true
            self?.request = nil
        }
    }

    func display(_ readings: [CodexUsage.Reading], message: String = "") {
        let budget = readings.first(where: { $0.showsProgress })
        progress.isHidden = budget == nil
        progressWidth.constant = budget == nil ? 0 : 56
        progress.doubleValue = Double(budget?.percent ?? 0)
        progress.setAccessibilityLabel(budget?.detail)
        progress.toolTip = budget?.detail
        let line = NSMutableAttributedString()
        func append(_ text: String, _ color: NSColor, bold: Bool = false) {
            line.append(NSAttributedString(string: text, attributes: [
                .foregroundColor: color,
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: bold ? .semibold : .regular),
            ]))
        }
        append("Codex", .labelColor, bold: true)
        if readings.isEmpty {
            append("  " + message, .secondaryLabelColor)
        } else {
            let compact = readings.map { $0.title.count + $0.value.count + 3 }.reduce(0, +) > 36
            let shortTitles = ["Monthly": "Mo", "Weekly": "Wk"]
            for reading in readings {
                if reading.showsProgress {
                    let color: NSColor = (reading.percent ?? 100) <= 10 ? .systemOrange : .labelColor
                    append("  " + reading.value, color, bold: true)
                    continue
                }
                let title = compact ? shortTitles[reading.title] ?? reading.title : reading.title
                append("  " + title + " ", .secondaryLabelColor)
                let low = reading.percent.map { $0 <= 10 } ?? false
                var value = reading.value
                if compact, value.contains("%"), let percent = reading.percent {
                    value = "\(percent)%"
                }
                append(value, low ? .systemOrange : .labelColor, bold: true)
            }
            if readings.contains(where: { $0.value.contains("%") }) {
                append(" left", .secondaryLabelColor)
            }
        }
        label.attributedStringValue = line
        let detail = readings.map(\.detail).joined(separator: "\n")
        label.toolTip = readings.isEmpty ? "Check your Codex installation and ChatGPT sign-in." : "Codex remaining\n" + detail
        label.setAccessibilityLabel(line.string)
    }
}
