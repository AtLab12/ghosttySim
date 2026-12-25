import AppKit

/// The simulator keeps ownership of its device, width and visibility (including
/// requests from gsim run). Notes visibility plus simulator visibility encode
/// the four states: closed, Notes, Simulator and split.
final class WorkspaceSidebar: NSView {
    private let backdrop = SidebarBackdrop()
    let notes: NotesPanel
    private let simulator: GSPanel
    private let tabs = NSSegmentedControl(labels: ["Notes", "Simulator"], trackingMode: .selectOne,
                                          target: nil, action: nil)
    private let split = NSButton()
    private let close = NSButton()
    private lazy var barHeight = heightAnchor.constraint(equalToConstant: 0)
    private var herdr = false
    private var switching = false
    private var isSplit: Bool { !notes.isHidden && !simulator.isHidden }
    var leftInset: CGFloat = 0 {
        didSet { if leftInset != oldValue { resized() } }
    }
    private var canSplit: Bool { (superview?.bounds.width ?? 0) - leftInset >= 900 }

    init(simulator: GSPanel, store: WorkspaceNotes) {
        notes = NotesPanel(store: store)
        self.simulator = simulator
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        barHeight.isActive = true
        tabs.target = self
        tabs.action = #selector(selectTab)
        tabs.segmentStyle = .rounded
        tabs.setToolTip("Notes (⌘⇧N)", forSegment: 0)
        tabs.setToolTip("Simulator (⌘⇧S)", forSegment: 1)
        addSubview(tabs)
        split.target = self
        split.action = #selector(toggleSplit)
        split.isBordered = false
        addSubview(split)
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close sidebar")
        close.toolTip = "Close sidebar"
        close.isBordered = false
        close.target = self
        close.action = #selector(closeSidebar)
        addSubview(close)
        simulator.didRestore = { [weak self] in self?.restored(openedForRun: $0) }
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func attach(to parent: NSView, terminal: NSView) {
        // Keep the Metal surface and editor above the glass in their existing
        // coordinate systems so dragging and simulator input stay unchanged.
        parent.addSubview(backdrop, positioned: .below, relativeTo: simulator)
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: simulator.bottomAnchor),
        ])
        let room = terminal.widthAnchor.constraint(greaterThanOrEqualToConstant: 240)
        room.priority = .init(955)
        let minimum = notes.widthAnchor.constraint(greaterThanOrEqualToConstant: 0)
        NSLayoutConstraint.activate([room, minimum])
        parent.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(resized),
                                               name: NSView.frameDidChangeNotification, object: parent)
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        tabs.frame = NSRect(x: 16, y: 6, width: max(0, min(250, width - 96)), height: 26)
        split.frame = NSRect(x: width - 73, y: 6, width: 28, height: 26)
        close.frame = NSRect(x: width - 41, y: 6, width: 28, height: 26)
    }

    func setHerdr(_ enabled: Bool) {
        herdr = enabled
        restored()
    }

    private func restored(openedForRun: Bool = false) {
        guard !switching else { return }
        let workspace = GSWorkspace.shared!
        let key: String? = herdr ? workspace.key : nil
        let checkout = workspace.checkout ?? ""
        notes.bind(key: key, sidebarKey: workspace.sidebarKey, checkout: checkout,
                   label: workspace.workspaceLabel ?? "Notes")
        if openedForRun && !notes.isHidden {
            // gsim run requested a simulator while the Notes tab was selected.
            notes.setVisible(false)
        }
        resized()
    }

    @objc private func resized() {
        let show = notes.requested && (simulator.isHidden || canSplit)
        notes.setVisible(show, rememberChoice: false)
        render()
    }

    private func render() {
        isHidden = !notes.available || (notes.isHidden && simulator.isHidden)
        simulator.setSharedHeaderVisible(!isHidden)
        barHeight.constant = isHidden ? 0 : 44
        tabs.selectedSegment = isSplit ? -1 : notes.isHidden ? 1 : 0
        split.isEnabled = canSplit
        let hint = isSplit ? "Return to one tab" : canSplit ? "Show side by side" : "Widen the window to split"
        split.toolTip = hint
        split.image = NSImage(systemSymbolName: isSplit ? "rectangle" : "rectangle.split.2x1",
                              accessibilityDescription: hint)
        needsLayout = true
    }

    private func show(notes includeNotes: Bool, simulator includeSimulator: Bool, focus: Bool = false) {
        switching = true
        notes.setVisible(includeNotes)
        if simulator.isHidden == includeSimulator { simulator.toggle() }
        switching = false
        render()
        if includeNotes && focus {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.notes.isHidden else { return }
                self.notes.focus()
            }
        }
    }

    @objc private func selectTab() {
        let selected = tabs.selectedSegment == 0
        show(notes: selected, simulator: !selected, focus: selected)
    }

    @objc private func toggleSplit() {
        if isSplit {
            let selected = notes.editing
            show(notes: selected, simulator: !selected, focus: selected)
        } else if canSplit {
            show(notes: true, simulator: true)
        }
    }

    @objc private func closeSidebar() { show(notes: false, simulator: false) }

    func toggleNotes() -> Bool {
        guard herdr else { return false }
        guard notes.available else { NSSound.beep(); return true }
        show(notes: notes.isHidden, simulator: isSplit, focus: true)
        return true
    }

    func toggleSimulator() {
        show(notes: isSplit, simulator: simulator.isHidden)
    }
}

private final class SidebarBackdrop: NSView {
    private let glass: NSView

    override init(frame: NSRect) {
        if #available(macOS 26, *) {
            let effect = NSGlassEffectView()
            effect.cornerRadius = 10
            glass = effect
        } else {
            let effect = NSVisualEffectView()
            effect.material = .hudWindow
            effect.blendingMode = .withinWindow
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 10
            effect.layer?.masksToBounds = true
            glass = effect
        }
        super.init(frame: frame)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.075, alpha: 1).cgColor
        addSubview(glass)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        glass.frame = NSRect(x: 6, y: 0, width: max(0, bounds.width - 12),
                             height: max(0, bounds.height - safeAreaInsets.top - 6))
    }
}
