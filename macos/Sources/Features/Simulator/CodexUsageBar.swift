import AppKit

/// Attached below the entire terminal window. The workspace socket alone isn't evidence
/// that a particular terminal is running a Herdr client.
final class CodexUsageBar: NSView {
    var foregroundPIDs: (() -> [Int])?
    private let notes = NSButton()
    private let popover = NSPopover()
    private let label = NSTextField(labelWithString: "")
    private let refresh = NSButton()
    private let progress = NSProgressIndicator()
    private lazy var progressWidth = progress.widthAnchor.constraint(equalToConstant: 0)
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)
    private var monitor: Task<Void, Never>?
    private var request: Task<Void, Never>?
    private var nextRead = Date.distantPast
    private var active = false

    func install(in container: NSView, terminal: NSView, panel: NSView) {
        container.addSubview(self)
        panel.translatesAutoresizingMaskIntoConstraints = false
        terminal.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            terminal.topAnchor.constraint(equalTo: container.topAnchor),
            terminal.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            terminal.bottomAnchor.constraint(equalTo: topAnchor),
            terminal.trailingAnchor.constraint(equalTo: panel.leadingAnchor),
            panel.topAnchor.constraint(equalTo: container.topAnchor),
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
            material.heightAnchor.constraint(equalToConstant: 36 - 2 * margin),
        ])
        notes.title = "Notes"
        notes.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        notes.isBordered = false
        notes.target = self
        notes.action = #selector(showNotes)
        notes.toolTip = "Local GhosttySim notes"
        notes.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(notes)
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
        NSLayoutConstraint.activate([
            notes.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 8),
            notes.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            progress.leadingAnchor.constraint(equalTo: notes.trailingAnchor, constant: 8),
            progress.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            progressWidth,
            label.leadingAnchor.constraint(equalTo: progress.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            label.trailingAnchor.constraint(equalTo: refresh.leadingAnchor, constant: -4),
            refresh.centerYAnchor.constraint(equalTo: content.centerYAnchor),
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
        if active && nextRead <= Date() { reload() }
    }

    private func setActive(_ enabled: Bool) {
        guard enabled != active else { return }
        active = enabled
        isHidden = !enabled
        height.constant = enabled ? 36 : 0
        if !enabled {
            popover.close()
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

extension CodexUsageBar: NSTextViewDelegate {
    private static let notesKey = "GhosttySim.localNotes"

    @objc private func showNotes() {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame.size = NSSize(width: 320, height: 190)
        guard let editor = scroll.documentView as? NSTextView else { return }
        editor.isRichText = false
        editor.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        editor.textContainerInset = NSSize(width: 8, height: 10)
        editor.string = UserDefaults.standard.string(forKey: Self.notesKey) ?? ""
        editor.delegate = self
        let controller = NSViewController()
        controller.view = scroll
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.show(relativeTo: notes.bounds, of: notes, preferredEdge: .maxY)
        editor.window?.makeFirstResponder(editor)
    }

    func textDidChange(_ notification: Notification) {
        guard let editor = notification.object as? NSTextView else { return }
        UserDefaults.standard.set(editor.string, forKey: Self.notesKey)
    }
}
