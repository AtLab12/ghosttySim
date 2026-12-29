import AppKit

enum TodoPalette {
    static let progress = NSColor(srgbRed: 0xF2 / 255.0, green: 0xF3 / 255.0, blue: 0xAE / 255.0, alpha: 1)
    static let orange = NSColor(srgbRed: 0xF0 / 255.0, green: 0x80 / 255.0, blue: 0x3C / 255.0, alpha: 1)
    static let blue = NSColor(srgbRed: 0x44 / 255.0, green: 0x64 / 255.0, blue: 0xAD / 255.0, alpha: 1)
}

private final class TodoList: NSView {
    override var isFlipped: Bool { true }
}

private final class TodoCaption: NSTextField {
    var startsSection = true
}

private final class TodoRow: NSView {
    enum Action { case toggle, toggleProgress, edit, preview, open, copyLink, move, delete }
    private let check = NSButton()
    private let title = NSButton()
    private let due = NSTextField(labelWithString: "")
    var rowHeight: CGFloat { due.isHidden ? 30 : 46 }
    private static let tagRadius: CGFloat = 5
    private let badge = NSView()
    private let badgeLabel = NSTextField(labelWithString: "In progress")
    private let link = NSButton()
    private let more = NSButton()
    private let action: (Action) -> Void

    init(item: DailyTodo, today: String, selected: Bool, action: @escaping (Action) -> Void) {
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        if selected { layer?.backgroundColor = TodoPalette.blue.withAlphaComponent(0.32).cgColor }
        let done = item.completedDay != nil
        let delayed = !done && item.plannedDay < today
        due.isHidden = done || item.plannedDay == today
        if !due.isHidden {
            due.stringValue = "Due " + TodoStore.displayDate(item.plannedDay)
            due.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            due.textColor = delayed ? TodoPalette.orange : .secondaryLabelColor
            addSubview(due)
        }
        for button in [check, title, link, more] {
            button.target = self
            button.isBordered = false
            button.title = ""
            button.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
            addSubview(button)
        }
        check.toolTip = done ? "Reopen task" : "Mark done"
        check.image = NSImage(systemSymbolName: done ? "checkmark.circle.fill" : "circle",
                              accessibilityDescription: check.toolTip)
        check.contentTintColor = done ? .systemGreen : delayed ? TodoPalette.orange : .secondaryLabelColor
        check.action = #selector(mark)
        title.alignment = .left
        title.cell?.lineBreakMode = .byTruncatingTail
        title.attributedTitle = NSAttributedString(string: item.title, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .medium),
            .foregroundColor: done ? NSColor.secondaryLabelColor : NSColor.labelColor,
            .strikethroughStyle: done ? 1 : 0
        ])
        title.toolTip = item.title + " · Due " + TodoStore.displayDate(item.plannedDay)
        title.action = #selector(preview)
        badge.isHidden = !item.inProgress
        if item.inProgress {
            badgeLabel.font = .systemFont(ofSize: 11, weight: .medium)
            badgeLabel.alignment = .center
            badgeLabel.textColor = NSColor(white: 0.12, alpha: 1)
            badge.wantsLayer = true
            badge.layer?.backgroundColor = TodoPalette.progress.cgColor
            badge.layer?.cornerRadius = Self.tagRadius
            badge.addSubview(badgeLabel)
            addSubview(badge)
        }
        link.title = "Link"
        link.isEnabled = !item.link.isEmpty
        link.toolTip = link.isEnabled ? item.link : "Edit the task to add a link"
        if link.isEnabled {
            link.wantsLayer = true
            link.layer?.cornerRadius = Self.tagRadius
            link.layer?.backgroundColor = TodoPalette.blue.cgColor
            link.contentTintColor = .white
        } else {
            link.contentTintColor = .tertiaryLabelColor
        }
        link.action = #selector(openLink)
        more.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "Task actions")
        more.action = #selector(actions)
        let menu = NSMenu()
        func add(_ name: String, _ selector: Selector) {
            menu.addItem(withTitle: name, action: selector, keyEquivalent: "").target = self
        }
        add("Edit task…", #selector(edit))
        add(done ? "Reopen" : "Mark done", #selector(mark))
        if item.plannedDay != today || done { add("Move to Today", #selector(moveToday)) }
        if link.isEnabled { add("Copy link", #selector(copyLink)) }
        menu.addItem(.separator())
        add("Delete task…", #selector(removeTask))
        self.menu = menu
        for button in [title, check, link] { button.menu = menu }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let end = bounds.width
        let y = bounds.height - 29
        check.frame = NSRect(x: 2, y: y, width: 26, height: 28)
        let badgeWidth = badge.isHidden ? 0 : ceil(badgeLabel.intrinsicContentSize.width) + 12
        let titleEnd = end - 73 - badgeWidth
        title.frame = NSRect(x: 32, y: y, width: max(0, titleEnd - 36), height: 28)
        due.frame = NSRect(x: 30, y: 3, width: max(0, end - 32), height: 16)
        link.frame = NSRect(x: end - 69, y: y + 4, width: 42, height: 20)
        if !badge.isHidden {
            badge.frame = NSRect(x: titleEnd, y: link.frame.minY, width: badgeWidth, height: link.frame.height)
            let height = ceil(badgeLabel.intrinsicContentSize.height)
            badgeLabel.frame = NSRect(x: 0, y: (badge.bounds.height - height) / 2, width: badgeWidth, height: height)
        }
        more.frame = NSRect(x: end - 26, y: y, width: 24, height: 28)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === due || hit === badge || hit === badgeLabel ? self : hit
    }

    override func mouseDown(with event: NSEvent) { preview() }

    @objc private func actions() { menu?.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: more) }
    @objc private func mark() { action(.toggle) }
    @objc private func edit() { action(.edit) }
    @objc private func preview() { action(.preview) }
    @objc private func openLink() { action(.open) }
    @objc private func copyLink() { action(.copyLink) }
    @objc private func moveToday() { action(.move) }
    @objc private func removeTask() { action(.delete) }
}

final class TodoPanel: NSView {
    private let store: TodoStore
    private let heading = NSTextField(labelWithString: "Todos")
    private let date = NSTextField(labelWithString: "")
    private let create = NSButton()
    private let scroll = NSScrollView()
    private let list = TodoList()
    private let divider = NoteDivider()
    private let form = TodoForm()
    private var clickMonitor: Any?
    private var historyVisible = false
    private var layoutKey: String?
    private lazy var collapsed = widthAnchor.constraint(equalToConstant: 0)
    private lazy var preferred = widthAnchor.constraint(equalToConstant: 380)
    private lazy var minimum = widthAnchor.constraint(greaterThanOrEqualToConstant: 300)
    private(set) var requestedWidth: CGFloat = 380
    private(set) var requested = false
    var progressChanged: ((String) -> Void)? {
        didSet { progressChanged?(store.progress) }
    }
    var resizeSidebar: ((CGFloat) -> Bool)?
    var returnFocus: (() -> Void)?

    init(store: TodoStore) {
        self.store = store
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        isHidden = true
        collapsed.isActive = true
        widthAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
        preferred.priority = .init(NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 3)
        minimum.priority = .init(951)
        heading.font = .systemFont(ofSize: 19, weight: .semibold)
        date.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        date.textColor = .secondaryLabelColor
        create.title = "New task"
        create.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        create.imagePosition = .imageLeading
        create.bezelStyle = .rounded
        create.controlSize = .regular
        create.target = self
        create.action = #selector(newTask)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        for view in [heading, date, create, scroll, form, divider] { addSubview(view) }
        divider.toolTip = "Drag to resize Todos. Double-click to reset."
        divider.resize = { [weak self] value in
            guard let self, self.resizeSidebar?(value) != true else { return }
            self.requestedWidth = min(700, max(300, value))
            self.preferred.constant = self.requestedWidth
            self.remember()
        }
        form.saveTask = { [weak self] in self?.save() }
        form.dismiss = { [weak self] in self?.dismiss() }
        form.toggleProgress = { [weak self] id in self?.perform(.toggleProgress, id: id) }
        form.deleteTask = { [weak self] id in self?.delete(id) }
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: TodoStore.changed, object: store)
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
        guard window != nil else { return }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.handleOutsideClick(event)
            return event
        }
    }

    private func handleOutsideClick(_ event: NSEvent) {
        guard event.window === window, !form.isHiddenOrHasHiddenAncestor, form.isPreview,
              !form.bounds.contains(form.convert(event.locationInWindow, from: nil)) else { return }

        // Let the clicked control finish first. Reloading now would replace the
        // row under the pointer, and restoring terminal focus could steal the click.
        let previous = form.id
        DispatchQueue.main.async { [weak self] in
            guard let self, !form.isHidden, form.isPreview, form.id == previous else { return }
            form.close()
            reload()
        }
    }

    func bind(_ key: String?) {
        store.refreshDay()
        guard let key, layoutKey != key + ".todos" else { return }
        layoutKey = key + ".todos"
        let settings = UserDefaults.standard.dictionary(forKey: key + ".todos")
        requested = settings?["visible"] as? Bool ?? false
        requestedWidth = (settings?["width"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 380
    }

    private func remember() {
        guard let layoutKey else { return }
        UserDefaults.standard.set(["visible": requested, "width": requestedWidth], forKey: layoutKey)
    }

    func setVisible(_ visible: Bool, rememberChoice: Bool = true) {
        if rememberChoice && visible != requested {
            requested = visible
            remember()
        }
        if !visible && !isHidden && form.editing {
            window?.makeFirstResponder(nil)
            returnFocus?()
        }
        isHidden = !visible
        collapsed.isActive = !visible
        minimum.isActive = visible
        preferred.constant = requestedWidth
        preferred.isActive = visible
    }

    override func layout() {
        super.layout()
        let top = bounds.height
        let width = max(0, bounds.width - 28)
        heading.frame = NSRect(x: 18, y: top - 36, width: 61, height: 26)
        date.frame = NSRect(x: 82, y: top - 33, width: 90, height: 20)
        create.frame = NSRect(x: bounds.width - 122, y: top - 38, width: 108, height: 32)
        let listTop = top - 48
        let formInset: CGFloat = 8
        let gap: CGFloat = 4
        let available = listTop - formInset - gap
        let formHeight = form.isHidden ? 0 : form.preferredHeight(available: available)
        form.frame = NSRect(x: 14, y: formInset, width: width, height: formHeight)
        let bottom = form.isHidden ? formInset : form.frame.maxY + gap
        scroll.frame = NSRect(x: 14, y: bottom, width: width, height: max(0, listTop - bottom))
        let listWidth = scroll.contentSize.width
        var y: CGFloat = 0
        for row in list.subviews {
            let height: CGFloat
            if let task = row as? TodoRow {
                height = task.rowHeight
            } else if let caption = row as? TodoCaption {
                if caption.startsSection && y > 0 { y += 12 }
                height = caption.intrinsicContentSize.height
            } else {
                // Completed disclosure
                y += 8
                height = 26
            }
            row.frame = NSRect(x: 0, y: y, width: listWidth, height: height)
            y += height
        }
        list.frame.size = NSSize(width: listWidth, height: y)
        divider.frame = NSRect(x: 0, y: 0, width: 7, height: top)
    }

    private func caption(_ text: String, color: NSColor = .secondaryLabelColor, startsSection: Bool = true) {
        let field = TodoCaption(labelWithString: "  " + text)
        field.startsSection = startsSection
        field.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        list.addSubview(field)
    }

    @objc private func reload() {
        form.refreshTask(from: store)
        progressChanged?(store.progress)
        date.stringValue = TodoStore.displayDate(store.today)
        list.subviews.forEach { $0.removeFromSuperview() }
        needsLayout = true
        create.isEnabled = !store.loadFailed
        if store.loadFailed {
            caption("Cannot read saved tasks", color: TodoPalette.orange)
            return
        }
        func add(_ item: DailyTodo) {
            let row = TodoRow(item: item, today: store.today, selected: item.id == form.id) { [weak self] action in
                self?.perform(action, id: item.id)
            }
            list.addSubview(row)
        }
        caption("TODAY  " + store.fraction)
        let today = store.dueToday
        for item in today { add(item) }
        if today.isEmpty {
            caption(store.fraction == "0/0" ? "Plan your day with New task." : "All done for today.",
                    startsSection: false)
        }
        let delayed = store.delayed
        if !delayed.isEmpty {
            caption("DELAYED  \(delayed.count)", color: TodoPalette.orange)
            for item in delayed { add(item) }
        }
        let planned = store.planned
        if !planned.isEmpty {
            caption("PLANNED TASKS  \(planned.count)")
            for item in planned { add(item) }
        }
        let done = store.completed
        guard !done.isEmpty else { return }
        let disclosure = NSButton(title: " Completed  \(done.count)", target: self, action: #selector(history))
        disclosure.isBordered = false
        disclosure.alignment = .left
        disclosure.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        disclosure.image = NSImage(systemSymbolName: historyVisible ? "chevron.down" : "chevron.right",
                                   accessibilityDescription: nil)
        disclosure.imagePosition = .imageLeading
        list.addSubview(disclosure)
        if historyVisible {
            let groups = Dictionary(grouping: done, by: { $0.completedDay ?? "" })
            for day in groups.keys.sorted(by: >) {
                caption(TodoStore.displayDate(day))
                for item in groups[day] ?? [] { add(item) }
            }
        }
    }

    @objc private func history() {
        historyVisible.toggle()
        reload()
    }

    @objc private func newTask() { present(nil, preview: false) }

    private func present(_ item: DailyTodo?, preview: Bool) {
        if form.hasChanges {
            let alert = NSAlert()
            alert.messageText = "Discard unsaved task changes?"
            alert.addButton(withTitle: "Keep editing")
            alert.addButton(withTitle: "Discard")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        do {
            store.refreshDay()
            try form.show(item, preview: preview, dueDay: item?.plannedDay ?? store.today)
            reload()
        } catch { NSAlert(error: error).runModal() }
    }

    private func dismiss() {
        form.close()
        reload()
        returnFocus?()
    }

    private func save() {
        do {
            store.refreshDay()
            try store.save(id: form.id, title: form.title.stringValue, link: form.link.stringValue,
                           details: form.editor.attributedString(), dueDay: form.dueDay)
            dismiss()
        } catch { form.error(error.localizedDescription) }
    }

    private func delete(_ id: UUID) {
        guard let item = store.item(id) else { return }
        let alert = NSAlert()
        alert.messageText = "Delete “\(item.title)”?"
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Delete")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do { try store.apply(.delete, to: id) } catch { NSAlert(error: error).runModal() }
    }

    private func perform(_ action: TodoRow.Action, id: UUID) {
        guard let item = store.item(id) else { return }
        do {
            switch action {
            case .toggle: try store.apply(.toggle, to: id)
            case .toggleProgress: try store.apply(.toggleProgress, to: id)
            case .move: try store.apply(.moveToToday, to: id)
            case .delete: delete(id)
            case .edit: present(item, preview: false)
            case .preview: present(item, preview: true)
            case .copyLink:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.link, forType: .string)
            case .open:
                if let url = DailyTodo.webURL(item.link) { NSWorkspace.shared.open(url) }
            }
        } catch { NSAlert(error: error).runModal() }
    }

    func handle(_ event: NSEvent) -> Bool {
        guard !isHidden && !form.isHidden else { return false }
        return form.handle(event)
    }
}
