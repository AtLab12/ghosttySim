import AppKit

private final class ResourceRows: NSView {
    override var isFlipped: Bool { true }
}

private final class ResourceRow: NSView {
    let name = NSTextField(labelWithString: "")
    let cpu = NSTextField(labelWithString: "")
    let memory = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        for field in [name, cpu, memory] {
            field.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            field.lineBreakMode = .byTruncatingTail
            field.alignment = field === name ? .left : .right
            addSubview(field)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if bounds.width < 160 {
            let right = bounds.width - 2
            let shared = name.stringValue == "Shared"
            let left: CGFloat = shared ? 39 : 24
            name.frame = NSRect(x: 2, y: 7, width: shared ? 41 : left - 2, height: 15)
            cpu.frame = NSRect(x: left, y: 7, width: max(0, right - 38 - left), height: 15)
            memory.frame = NSRect(x: right - 38, y: 7, width: 38, height: 15)
            return
        }
        let right = bounds.width - 6
        name.frame = NSRect(x: 6, y: 7, width: max(0, right - 116), height: 15)
        cpu.frame = NSRect(x: right - 110, y: 7, width: 54, height: 15)
        memory.frame = NSRect(x: right - 55, y: 7, width: 55, height: 15)
    }

    func display(_ row: ResourceReport.Row, expanded: Bool, warmingUp: Bool) {
        let shared = row.id == ResourceSampler.common
        let title = shared ? "Shared" : "\(row.number)  \(row.title)"
        name.stringValue = expanded || shared ? title : String(row.number)
        name.textColor = row.focused ? .labelColor : .secondaryLabelColor
        name.font = .monospacedSystemFont(ofSize: 11, weight: row.focused ? .semibold : .regular)
        cpu.stringValue = warmingUp ? "—" : row.usage.cpu
        memory.stringValue = row.usage.gigabytes
        if shared && !expanded { name.font = .systemFont(ofSize: 9) }
        let cpuSize: CGFloat = !expanded && shared ? (cpu.stringValue.count > 5 ? 8 : 10) : 11
        cpu.font = .monospacedDigitSystemFont(ofSize: cpuSize, weight: .regular)
        let memorySize: CGFloat = !expanded && memory.stringValue.count > 5 ? 9 : 11
        memory.font = .monospacedDigitSystemFont(ofSize: memorySize, weight: .regular)
        needsLayout = true
        let background = row.focused ? NSColor.controlAccentColor.withAlphaComponent(0.20) : .clear
        layer?.backgroundColor = background.cgColor
        let detail = shared ? "GhosttySim, Herdr and unassigned helpers" : title
        toolTip = "\(detail) · \(row.usage.count) processes · \(memory.stringValue) GB"
        setAccessibilityLabel("\(detail), CPU \(cpu.stringValue), RAM \(memory.stringValue) GB")
    }
}

final class ResourceSidebar: NSView {
    private let totals: NSTextField
    private let glass: NSView
    private let content: NSView
    private let header = ResourceRow(frame: .zero)
    private let toggle = NSButton()
    private let scroll = NSScrollView()
    private let list = ResourceRows()
    private var rows: [ResourceRow] = []
    private var last: ResourceReport?
    private var monitor: Task<Void, Never>?
    private lazy var sidebarWidth = widthAnchor.constraint(equalToConstant: 0)
    private let preference = "GhosttySim.resourceTitles"
    private var expanded = false
    var widthChanged: ((CGFloat) -> Void)?

    init(totals: NSTextField) {
        self.totals = totals
        if #available(macOS 26, *) {
            let effect = NSGlassEffectView()
            effect.cornerRadius = 10
            content = NSView()
            effect.contentView = content
            glass = effect
        } else {
            let effect = NSVisualEffectView()
            effect.material = .hudWindow
            effect.blendingMode = .withinWindow
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 10
            effect.layer?.masksToBounds = true
            content = effect
            glass = effect
        }
        super.init(frame: .zero)
        isHidden = true
        expanded = UserDefaults.standard.bool(forKey: preference)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.075, alpha: 1).cgColor
        sidebarWidth.priority = .init(970)
        sidebarWidth.isActive = true
        widthAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
        addSubview(glass)
        header.cpu.stringValue = "CPU"
        header.memory.stringValue = "RAM"
        header.cpu.textColor = .secondaryLabelColor
        header.memory.textColor = .secondaryLabelColor
        header.name.textColor = .secondaryLabelColor
        content.addSubview(header)
        toggle.isBordered = false
        toggle.target = self
        toggle.action = #selector(toggleTitles)
        content.addSubview(toggle)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentView = list
        content.addSubview(scroll)
        updateWidth()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { setActive(false) }
    }

    func setActive(_ enabled: Bool) {
        monitor?.cancel()
        monitor = nil
        isHidden = true
        updateWidth()
        display(nil)
        if !enabled {
            totals.stringValue = ""
            return
        }
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                guard self != nil else { return }
                if self?.window?.occlusionState.contains(.visible) == true,
                   let path = GSWorkspace.shared.socketPath {
                    let report = await ResourceSampler.shared.read(path: path)
                    guard !Task.isCancelled else { return }
                    self?.display(report)
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func setDetailsVisible(_ visible: Bool) {
        isHidden = !visible
        updateWidth()
        if visible { display(last) }
    }

    @objc private func toggleTitles() {
        expanded.toggle()
        UserDefaults.standard.set(expanded, forKey: preference)
        updateWidth()
        display(last)
    }

    private func updateWidth() {
        let width: CGFloat = isHidden ? 0 : (expanded ? 320 : 134)
        sidebarWidth.constant = width
        widthChanged?(width)
        let hint = expanded ? "Hide workspace titles" : "Show workspace titles"
        toggle.image = NSImage(systemSymbolName: expanded ? "chevron.left" : "chevron.right",
                               accessibilityDescription: hint)
        toggle.toolTip = hint
        header.name.stringValue = expanded ? "    Workspaces" : ""
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let top = safeAreaInsets.top
        glass.frame = NSRect(x: 6, y: 0, width: max(0, bounds.width - 12), height: max(0, bounds.height - top - 6))
        let width = max(0, glass.bounds.width - 8)
        let height = max(0, glass.bounds.height - 34)
        header.frame = NSRect(x: 4, y: height + 3, width: width, height: 30)
        toggle.frame = NSRect(x: 5, y: height + 4, width: 26, height: 26)
        scroll.frame = NSRect(x: 4, y: 3, width: width, height: max(0, height - 3))
        list.frame.size = NSSize(width: width, height: CGFloat(rows.count) * 30)
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(x: 0, y: CGFloat(index) * 30, width: width, height: 29)
        }
    }

    func display(_ report: ResourceReport?) {
        last = report
        let data = report?.rows ?? []
        while rows.count > data.count { rows.removeLast().removeFromSuperview() }
        while rows.count < data.count {
            let row = ResourceRow(frame: .zero)
            list.addSubview(row)
            rows.append(row)
        }
        needsLayout = true
        guard let report else {
            totals.stringValue = "CPU —    RAM —"
            totals.toolTip = "Waiting for Herdr process information"
            return
        }
        for (row, value) in zip(rows, data) {
            row.display(value, expanded: expanded, warmingUp: report.warmingUp)
        }
        let total = report.total
        let cpu = report.warmingUp ? "—" : total.cpu
        let suffix = report.partial ? "  (partial)" : ""
        totals.stringValue = "CPU \(cpu)    RAM \(total.gigabytes) GB" + suffix
        totals.toolTip = "GhosttySim + Herdr · \(total.count) processes\n100% CPU = one core · RAM = physical footprint"
    }
}
