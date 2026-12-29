import AppKit

enum GhosttySimShortcut: String {
    case simulator = "s"
    case notes = "n"
    case todos = "t"
    case run = "r"

    init?(event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "r" {
            self = .run
            return
        }
        guard modifiers == [.option, .command],
              let key = event.characters(byApplyingModifiers: []) else { return nil }
        guard let panel = Self(rawValue: key.lowercased()), panel != .run else { return nil }
        self = panel
    }
}

final class WorkspaceSidebar: NSView {
    private let backdrop = SidebarBackdrop()
    let notes: NotesPanel
    let todos: TodoPanel
    private let simulator: GSPanel
    private let tabs = NSSegmentedControl(labels: ["Notes", "Todos", "Simulator"], trackingMode: .selectOne,
                                          target: nil, action: nil)
    private let split = NSButton()
    private let close = NSButton()
    private lazy var barHeight = heightAnchor.constraint(equalToConstant: 0)
    private lazy var singleWidth = widthAnchor.constraint(equalToConstant: 380)
    private var widthKey: String?
    private var herdr = false
    private var switching = false
    enum Tab: Int, CaseIterable {
        case notes, todos, simulator
    }

    private var visible: Set<Tab> {
        var result: Set<Tab> = []
        if !notes.isHidden { result.insert(.notes) }
        if !todos.isHidden { result.insert(.todos) }
        if !simulator.isHidden { result.insert(.simulator) }
        return result
    }
    private var isSplit: Bool { visible.count == 2 }
    var leftInset: CGFloat = 0 {
        didSet { if leftInset != oldValue { resized() } }
    }
    private var canSplit: Bool { (superview?.bounds.width ?? 0) - leftInset >= 900 }

    init(simulator: GSPanel, store: WorkspaceNotes, tasks: TodoStore? = nil) {
        todos = TodoPanel(store: tasks ?? .shared)
        notes = NotesPanel(store: store)
        self.simulator = simulator
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        barHeight.isActive = true
        tabs.target = self
        tabs.action = #selector(selectTab)
        tabs.segmentStyle = .rounded
        tabs.setToolTip("Notes (⌥⌘N)", forSegment: 0)
        tabs.setToolTip("Todos (⌥⌘T)", forSegment: 1)
        tabs.setToolTip("Simulator (⌥⌘S)", forSegment: 2)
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
        // The header spans the entire sidebar. Prefer its width over individual
        // panel preferences, while still allowing a narrow window to compress it.
        singleWidth.priority = .init(NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 0.5)
        let resize: (CGFloat) -> Bool = { [weak self] value in
            self?.resizeSinglePanel(value) ?? false
        }
        notes.resizeSidebar = resize
        todos.resizeSidebar = resize
        simulator.resizeSidebar = resize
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
        tabs.controlSize = width < 330 ? .small : .regular
        tabs.frame = NSRect(x: 12, y: 6, width: max(0, min(300, width - 86)), height: 26)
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
        todos.bind(key == nil ? nil : workspace.sidebarKey)
        if openedForRun && notes.available {
            notes.setVisible(false)
            todos.setVisible(false)
        }
        resized()
    }

    @objc private func resized() {
        let showTodos = notes.available && todos.requested && (simulator.isHidden || canSplit)
        let showNotes = notes.available && notes.requested &&
            (simulator.isHidden ? !showTodos || canSplit : !showTodos && canSplit)
        notes.setVisible(showNotes, rememberChoice: false)
        todos.setVisible(showTodos, rememberChoice: false)
        render()
    }

    private func resizeSinglePanel(_ value: CGFloat) -> Bool {
        guard singleWidth.isActive, let widthKey else { return false }
        let available = (superview?.bounds.width ?? 0) - leftInset - 240
        let width = min(700, max(300, min(value, available)))
        if singleWidth.constant != width {
            singleWidth.constant = width
            UserDefaults.standard.set(width, forKey: widthKey)
        }
        return true
    }

    private func updateWidth(for current: Set<Tab>) {
        guard !isHidden, current.count == 1, let tab = current.first,
              let session = GSWorkspace.shared.sidebarKey else {
            singleWidth.isActive = false
            return
        }
        let key = session + ".singleWidth"
        if widthKey != key || !singleWidth.isActive {
            widthKey = key
            if let saved = UserDefaults.standard.object(forKey: key) as? NSNumber {
                singleWidth.constant = CGFloat(saved.doubleValue)
            } else {
                // Migrate the first visible tab without overwriting split widths.
                let initial: CGFloat
                switch tab {
                case .notes: initial = notes.preferredWidth
                case .todos: initial = todos.requestedWidth
                case .simulator: initial = simulator.preferredPanelWidth
                }
                singleWidth.constant = min(700, max(300, initial))
                UserDefaults.standard.set(singleWidth.constant, forKey: key)
            }
        }
        singleWidth.isActive = true
    }

    private func render() {
        let current = visible
        isHidden = !notes.available || current.isEmpty
        updateWidth(for: current)
        simulator.setSharedHeaderVisible(!isHidden)
        barHeight.constant = isHidden ? 0 : 44
        tabs.selectedSegment = current.count == 1 ? current.first!.rawValue : -1
        split.isEnabled = canSplit
        let hint = canSplit ? "Choose two panels" : "Widen the window to split"
        split.toolTip = hint
        split.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: hint)
        needsLayout = true
    }

    private func show(_ selection: Set<Tab>, focus: Bool = false) {
        switching = true
        notes.setVisible(selection.contains(.notes))
        todos.setVisible(selection.contains(.todos))
        if simulator.isHidden == selection.contains(.simulator) { simulator.toggle() }
        switching = false
        render()
        if focus && selection == [.notes] {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.notes.isHidden else { return }
                self.notes.focus()
            }
        }
    }

    @objc private func selectTab() {
        guard let tab = Tab(rawValue: tabs.selectedSegment) else { return }
        show([tab], focus: true)
    }

    @objc private func toggleSplit() {
        let menu = NSMenu()
        for (index, name) in ["Todos + Simulator", "Notes + Simulator", "Notes + Todos"].enumerated() {
            let item = menu.addItem(withTitle: name, action: #selector(choosePair(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
            item.state = isSplit && !visible.contains(Tab(rawValue: index)!) ? .on : .off
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: split)
    }

    @objc func choosePair(_ item: NSMenuItem) {
        guard canSplit, let omitted = Tab(rawValue: item.tag) else { return }
        show(Set(Tab.allCases).subtracting([omitted]))
    }

    @objc private func closeSidebar() { show([]) }

    private func toggle(_ tab: Tab) {
        let current = visible
        if current.contains(tab) {
            show(current.subtracting([tab]))
        } else {
            show([tab], focus: true)
        }
    }

    func toggleNotes() -> Bool { toggleTool(.notes) }
    func toggleTodos() -> Bool { toggleTool(.todos) }

    private func toggleTool(_ tab: Tab) -> Bool {
        guard herdr else { return false }
        guard notes.available else { NSSound.beep(); return true }
        toggle(tab)
        return true
    }

    func toggleSimulator() {
        if notes.available { toggle(.simulator) } else { simulator.toggle() }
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
