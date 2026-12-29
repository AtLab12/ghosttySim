import AppKit

// Offscreen. No Herdr connection, simulator selection or user note files.
@main
struct NotesCheck {
    @MainActor
    private static func checkShortcuts() {
        let keys: [(GhosttySimShortcut, UInt16)] = [(.notes, 45), (.simulator, 1), (.todos, 17), (.run, 15)]
        for (shortcut, code) in keys {
            func match(_ flags: NSEvent.ModifierFlags) -> GhosttySimShortcut? {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                             timestamp: 0, windowNumber: 0, context: nil,
                                             characters: shortcut.rawValue, charactersIgnoringModifiers: shortcut.rawValue,
                                             isARepeat: false, keyCode: code)!
                return GhosttySimShortcut(event: event)
            }
            precondition(match([.option, .command]) == (shortcut == .run ? nil : shortcut))
            precondition(match([.shift, .command]) == nil)
            precondition(match([.command]) == (shortcut == .run ? .run : nil))
            precondition(match([.control, .option, .command]) == nil)
        }
        print("PASS Command-R, Option-Command panel shortcuts and modifier exclusions")
    }

    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        checkShortcuts()
        let session = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(session)
        let defaults = UserDefaults(suiteName: session)!
        let first = "sim.v1.\(session).w1"
        let second = "sim.v1.\(session).w2"
        let layoutKey = "GhosttySim.sidebar.v1.\(session).simulator"
        UserDefaults.standard.set(["width": 470, "visible": false, "udid": "first"], forKey: first)
        UserDefaults.standard.set(["width": 620, "visible": true, "udid": "second"], forKey: second)
        defer {
            UserDefaults.standard.removeObject(forKey: layoutKey)
            UserDefaults.standard.removeObject(forKey: "GhosttySim.sidebar.v1.\(session).singleWidth")
            UserDefaults.standard.removeObject(forKey: "GhosttySim.sidebar.v1.\(session).todos")
            defaults.removePersistentDomain(forName: session)
            UserDefaults.standard.removeObject(forKey: first)
            UserDefaults.standard.removeObject(forKey: second)
            try? FileManager.default.removeItem(at: folder)
        }
        let workspace = GSWorkspace.shared!
        workspace.setValue(session, forKey: "path")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 720),
                              styleMask: [.titled], backing: .buffered, defer: false)
        defer { withExtendedLifetime(window) {} }
        let root = window.contentView!
        let oldRecord: [String: Any] = ["id": UUID().uuidString, "checkout": "main", "width": 420,
                                         "visible": true, "scroll": 0]
        defaults.set(try JSONSerialization.data(withJSONObject: [first: oldRecord]),
                     forKey: "GhosttySim.workspaceNotes.v1")
        let store = WorkspaceNotes(defaults: defaults, folder: folder)
        let panel = GSPanel(frame: .zero)
        let taskFile = folder.appendingPathComponent("tasks.json")
        var clock = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 10))!
        let tasks = TodoStore(file: taskFile, now: { clock })
        let sidebar = WorkspaceSidebar(simulator: panel, store: store, tasks: tasks)
        let todos = sidebar.todos
        let notes = sidebar.notes
        let terminal = NSView()
        let footer = CodexUsageBar(frame: .zero)
        func select(_ key: String?, _ checkout: String) {
            workspace.setValue(key, forKey: "key")
            workspace.setValue(checkout, forKey: "checkout")
            workspace.setValue(checkout, forKey: "workspaceLabel")
            NotificationCenter.default.post(name: Notification.Name("GSWorkspaceChanged"), object: workspace)
            root.layoutSubtreeIfNeeded()
        }
        func resize(_ view: NSView, by delta: CGFloat) {
            let divider = view.subviews.first { $0.toolTip?.contains("Drag to resize") == true }!
            func mouse(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 200), modifierFlags: [],
                                   timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                   eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            divider.mouseDown(with: mouse(.leftMouseDown, 600))
            divider.mouseDragged(with: mouse(.leftMouseDragged, 600 - delta))
            if view === panel { divider.mouseUp(with: mouse(.leftMouseUp, 600 - delta)) }
            root.layoutSubtreeIfNeeded()
        }
        select(first, "main")
        root.addSubview(terminal)
        root.addSubview(panel)
        todos.progressChanged = { footer.setTodoProgress($0) }
        footer.toggleTodos = { _ = sidebar.toggleTodos() }
        footer.install(in: root, terminal: terminal, panel: panel, notesPanel: notes, header: sidebar, todoPanel: todos)
        sidebar.attach(to: root, terminal: terminal)
        precondition(!sidebar.toggleNotes())
        sidebar.setHerdr(true)
        root.layoutSubtreeIfNeeded()
        precondition(panel.isHidden && !notes.isHidden && notes.frame.width == 420)
        let editor = notes.editor
        let starter = "Focus. Think. Stay calm. You got it.\n\n"
        precondition(editor.string == starter && editor.selectedRange().location == starter.utf16.count)
        editor.selectAll(nil)
        editor.insertText("First", replacementRange: editor.selectedRange())
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        editor.selectAll(nil)
        let buttons = (notes.subviews.first { $0 is NSStackView })!.subviews.compactMap { $0 as? NSButton }
        buttons.first { $0.toolTip == "Bold (⌘B)" }!.performClick(nil)
        func isBold() -> Bool {
            let font = editor.attributedString().attribute(.font, at: 0, effectiveRange: nil) as? NSFont
            return font.map { NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } ?? false
        }
        precondition(isBold())
        func key(_ value: String, _ flags: NSEvent.ModifierFlags = .command) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                         windowNumber: window.windowNumber, context: nil, characters: value,
                                         charactersIgnoringModifiers: value, isARepeat: false, keyCode: 0)!
            precondition(notes.handle(event))
        }
        key("z")
        precondition(!isBold())
        key("z", [.command, .shift])
        precondition(isBold())
        key("i")
        key("u")
        key("=")
        func checkFormatting() {
            let attrs = editor.attributedString().attributes(at: 0, effectiveRange: nil)
            let font = attrs[.font] as? NSFont
            precondition(font?.pointSize == 15 && (attrs[.underlineStyle] as? Int) == 1)
            precondition(font.map { NSFontManager.shared.traits(of: $0).contains(.italicFontMask) } == true)
        }
        checkFormatting()
        select(second, "leaf")
        precondition(!notes.isHidden && panel.isHidden && editor.string == starter && editor.undoManager?.canUndo != true)
        resize(notes, by: -100)
        precondition(notes.frame.width == 320)
        notes.focus()
        key("a")
        precondition(editor.selectedRange().length == starter.utf16.count)
        editor.insertText("Leaf", replacementRange: editor.selectedRange())
        select(first, "main")
        precondition(editor.string == "First" && isBold())
        checkFormatting()
        precondition(notes.frame.width == 320)
        func checkBackdrop(_ mode: String) throws {
            root.layoutSubtreeIfNeeded()
            let rect = sidebar.frame.union(notes.isHidden ? (todos.isHidden ? panel.frame : todos.frame) : notes.frame)
            if #available(macOS 26, *) {
                let glass = root.subviews.flatMap(\.subviews).compactMap { $0 as? NSGlassEffectView }.first!
                precondition(glass.superview?.frame == rect && glass.cornerRadius == 10)
                precondition(glass.frame == NSRect(x: 6, y: 0, width: rect.width - 12, height: rect.height - 6))
                precondition(glass.superview?.hitTest(NSPoint(x: rect.midX, y: rect.midY)) == nil)
            }
            if let output = ProcessInfo.processInfo.environment["NOTES_PREVIEW"],
               let rep = root.bitmapImageRepForCachingDisplay(in: rect) {
                root.cacheDisplay(in: rect, to: rep)
                let url = URL(fileURLWithPath: output)
                let path = mode == "notes" ? url : url.deletingPathExtension().appendingPathExtension(mode + ".png")
                try rep.representation(using: .png, properties: [:])?.write(to: path)
            }
        }
        try checkBackdrop("notes")
        let split = sidebar.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == "Choose two panels" }!
        let pair = NSMenuItem()
        pair.tag = 1
        sidebar.choosePair(pair)
        root.layoutSubtreeIfNeeded()
        precondition(!panel.isHidden && !notes.isHidden && notes.frame.maxX == panel.frame.minX)
        precondition(terminal.frame.maxX == notes.frame.minX && sidebar.frame.width == 890)
        precondition(terminal.frame.width == 510 && notes.frame.maxY == sidebar.frame.minY)
        try checkBackdrop("split")
        resize(panel, by: 45)
        precondition(panel.frame.width == 515)
        window.setContentSize(NSSize(width: 800, height: 720))
        root.layoutSubtreeIfNeeded()
        precondition(notes.isHidden && !panel.isHidden && !split.isEnabled)
        window.setContentSize(NSSize(width: 1400, height: 720))
        root.layoutSubtreeIfNeeded()
        precondition(!notes.isHidden && !panel.isHidden)
        select(second, "leaf")
        precondition(!panel.isHidden && !notes.isHidden && editor.string == "Leaf")
        precondition(panel.frame.width == 515 && notes.frame.width == 420)
        precondition((panel.value(forKey: "settings") as? [String: Any])?["udid"] as? String == "second")
        select(first, "main")
        precondition(!panel.isHidden && !notes.isHidden)
        precondition((panel.value(forKey: "settings") as? [String: Any])?["udid"] as? String == "first")
        let tabs = sidebar.subviews.compactMap { $0 as? NSSegmentedControl }.first!
        tabs.selectedSegment = 2
        tabs.sendAction(tabs.action!, to: tabs.target)
        precondition(!panel.isHidden && notes.isHidden)
        select(second, "leaf")
        precondition(!panel.isHidden && notes.isHidden && panel.frame.width == 320 && tabs.selectedSegment == 2)
        select(first, "main")
        try checkBackdrop("simulator")
        resize(panel, by: 180)
        precondition(panel.frame.width == 500)
        tabs.selectedSegment = 1
        tabs.sendAction(tabs.action!, to: tabs.target)
        root.layoutSubtreeIfNeeded()
        precondition(todos.frame.width == 500 && terminal.frame.width == 900)
        window.setContentSize(NSSize(width: 640, height: 720))
        root.layoutSubtreeIfNeeded()
        let constrained = todos.frame.width
        precondition(constrained == 400)
        sidebar.toggleSimulator()
        root.layoutSubtreeIfNeeded()
        precondition(panel.frame.width == constrained)
        precondition(sidebar.toggleTodos())
        window.setContentSize(NSSize(width: 1400, height: 720))
        root.layoutSubtreeIfNeeded()
        precondition(todos.frame.width == 500)
        resize(todos, by: -180)
        precondition(todos.frame.width == 320)
        tabs.selectedSegment = 0
        tabs.sendAction(tabs.action!, to: tabs.target)
        precondition(panel.isHidden && !notes.isHidden)
        root.layoutSubtreeIfNeeded()
        precondition(notes.frame.width == 320)
        _ = panel.prepare(forRun: nil)
        root.layoutSubtreeIfNeeded()
        precondition(panel.frame.width == 320)
        precondition(!panel.isHidden && notes.isHidden)
        precondition(sidebar.toggleNotes())
        precondition(panel.isHidden && !notes.isHidden)
        select(nil, "")
        precondition(sidebar.isHidden)
        select(first, "main")
        precondition(editor.string == "First")
        let restored = WorkspaceNotes(defaults: defaults, folder: folder)
        let layout = restored.layout(for: workspace.sidebarKey, seed: restored.record(for: second, checkout: "leaf"))
        precondition(layout.visible && layout.width == 420)
        let persisted = try restored.load(restored.record(for: second, checkout: "leaf").id)
        precondition(persisted?.string == "Leaf")
        NotificationCenter.default.post(name: Notification.Name("GSWorkspaceRoster"), object: workspace,
                                        userInfo: ["session": session, "live": [first: "main"], "closed": second])
        select(second, "leaf")
        precondition(editor.string == starter && notes.requested && notes.frame.width == 320)
        editor.selectAll(nil)
        editor.delete(nil)
        select(first, "main")
        precondition(editor.string == "First")
        select(second, "leaf")
        precondition(editor.string.isEmpty)
        precondition(sidebar.toggleNotes())
        select(first, "main")
        precondition(sidebar.isHidden && notes.isHidden && panel.isHidden)
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        func click(_ title: String) {
            let buttons = views(todos).compactMap { $0 as? NSButton }
            guard let button = buttons.first(where: { !$0.isHiddenOrHasHiddenAncestor && ($0.title == title || $0.toolTip == title) })
            else { fatalError("Missing button " + title) }
            button.performClick(nil)
            root.layoutSubtreeIfNeeded()
        }
        let empty = NSAttributedString(string: "")
        try tasks.save(id: nil, title: "Check staging build", link: "", details: empty)
        try tasks.save(id: nil, title: "Prepare release notes", link: "", details: empty)
        try tasks.apply(.toggle, to: tasks.items[1].id)
        precondition(tasks.progress == "Todos 1/2")
        clock = Calendar.current.date(byAdding: .day, value: 1, to: clock)!
        tasks.refreshDay()
        precondition(tasks.progress == "Todos 0/0" && tasks.delayed.count == 1)
        precondition(sidebar.toggleTodos())
        root.layoutSubtreeIfNeeded()
        precondition(tabs.selectedSegment == 1 && !todos.isHidden && notes.isHidden && panel.isHidden)
        click("New task")
        let form = todos.subviews.compactMap { $0 as? TodoForm }.first!
        precondition(form.dueDay == tasks.today)
        click("Save task")
        precondition(tasks.items.count == 2 && !form.isHidden)
        form.title.stringValue = "Review pull request"
        form.link.stringValue = "https://github.com/AtLab12/ghosttySim"
        let description = """
        Check workspace switching and the simulator layout.

        1. Open a workspace and choose a device.
        2. Split Todos and Simulator side by side.
        3. Switch to a second workspace and choose another device.

        Return to the first workspace and check that its original device is still selected.
        """
        form.editor.insertText(description, replacementRange: form.editor.selectedRange())
        let submitEvent = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                            timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        precondition(todos.handle(submitEvent))
        precondition(tasks.progress == "Todos 0/1" && form.isHidden)
        precondition(!views(todos).contains { ($0 as? NSButton)?.title == "Desc" })
        click("Review pull request")
        let currentID = tasks.dueToday[0].id
        click("In progress")
        precondition(tasks.item(currentID)?.inProgress == true && tasks.progress == "Todos 0/1")
        precondition(TodoStore(file: taskFile).item(currentID)?.inProgress == true)
        precondition(views(todos).contains { ($0 as? NSTextField)?.stringValue == "In progress" })
        click("In progress")
        precondition(tasks.item(currentID)?.inProgress == false)
        click("In progress")
        let body = form.editor.enclosingScrollView!
        let list = todos.subviews.compactMap { $0 as? NSScrollView }.first!
        precondition(form.isPreview && form.editor.string == description)
        precondition(body.frame.height >= 280 && list.frame.minY > form.frame.maxY)
        try checkBackdrop("description")
        func clickBackground(_ view: NSView) {
            let point = view.convert(NSPoint(x: 4, y: 4), to: nil)
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                                           timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                           eventNumber: 0, clickCount: 1, pressure: 1)!
            NSApp.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            root.layoutSubtreeIfNeeded()
        }
        clickBackground(form)
        precondition(!form.isHidden)
        let other = views(todos).compactMap { $0 as? NSButton }.first { $0.title == "Check staging build" }!
        let center = other.convert(NSPoint(x: other.bounds.midX, y: other.bounds.midY), to: nil)
        // A hidden window does not track the native button's mouse-up.
        // Deliver the down event to the monitor and the button action in the same turn.
        precondition(root.hitTest(center) === other)
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: center, modifierFlags: [],
                                      timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                      eventNumber: 1, clickCount: 1, pressure: 1)!
        NSApp.sendEvent(down)
        if form.id == currentID { other.sendAction(other.action!, to: other.target) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        precondition(form.isPreview && form.id == tasks.delayed.first?.id)
        clickBackground(terminal)
        precondition(form.isHidden && tasks.item(currentID)?.inProgress == true)
        click("Review pull request")
        click("Edit")
        let editHeight = body.frame.height
        precondition(editHeight >= 210 && list.frame.minY > form.frame.maxY)
        try checkBackdrop("description-edit")
        window.setContentSize(NSSize(width: 1400, height: 480))
        root.layoutSubtreeIfNeeded()
        precondition(body.frame.height >= 100 && body.frame.height < editHeight)
        precondition(list.frame.height >= 40 && list.frame.minY > form.frame.maxY)
        try checkBackdrop("description-short")
        window.setContentSize(NSSize(width: 1400, height: 1000))
        root.layoutSubtreeIfNeeded()
        precondition(body.frame.height > editHeight && form.editor.string == description)
        window.setContentSize(NSSize(width: 1400, height: 720))
        root.layoutSubtreeIfNeeded()
        form.title.stringValue = "Review sidebar changes"
        clickBackground(terminal)
        precondition(!form.isHidden && form.title.stringValue == "Review sidebar changes")
        click("Save task")
        try tasks.save(id: nil, title: "Test keyboard shortcuts", link: "", details: empty)
        try tasks.save(id: nil, title: "Update onboarding", link: "", details: empty)
        precondition(tasks.item(currentID)?.inProgress == true)
        click("Mark done")
        precondition(tasks.item(currentID)?.startedAt == nil)
        click("Test keyboard shortcuts")
        precondition(form.isPreview && form.editor.string.isEmpty)
        click("Close")
        precondition(tasks.progress == "Todos 1/3")
        try tasks.save(id: nil, title: "Verify daily planner", link: "https://example.com",
                       details: NSAttributedString(string: "Verify saved progress"))
        click("New task")
        try checkBackdrop("todos")
        resize(todos, by: -80)
        precondition(todos.frame.width == 300)
        try checkBackdrop("todos-narrow")
        resize(todos, by: 80)
        click("Cancel")
        func chooseDueDate(_ date: Date) {
            form.dueDate.dateValue = date
            form.dueDate.sendAction(form.dueDate.action!, to: form.dueDate.target)
            precondition(form.hasChanges)
        }
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: clock)!
        let nextWeek = Calendar.current.date(byAdding: .day, value: 7, to: clock)!
        click("New task")
        form.title.stringValue = "Ship release"
        chooseDueDate(nextWeek)
        click("Save task")
        precondition(tasks.planned.count == 1 && tasks.delayed.count == 1 && tasks.progress == "Todos 1/4")
        let future = tasks.planned[0]
        click("Verify daily planner")
        click("Edit")
        precondition(form.dueDay == tasks.today)
        chooseDueDate(tomorrow)
        click("Save task")
        precondition(tasks.progress == "Todos 1/3" && tasks.planned.map(\.plannedDay) ==
                     [TodoStore.day(tomorrow), TodoStore.day(nextWeek)])
        let rescheduled = tasks.planned[0]
        let headers = views(todos).compactMap { ($0 as? NSTextField)?.stringValue }
            .filter { $0.hasPrefix("  ") }
        precondition(headers == ["  TODAY  1/3", "  DELAYED  1", "  PLANNED TASKS  2"])
        try checkBackdrop("due-dates")
        click("Ship release")
        click("Edit")
        precondition(form.dueDay == future.plannedDay)
        try tasks.apply(.moveToToday, to: future.id)
        precondition(form.dueDay == tasks.today)
        click("Save task")
        precondition(tasks.dueToday.last?.id == future.id && tasks.progress == "Todos 1/4")
        try tasks.apply(.delete, to: future.id)
        try tasks.apply(.delete, to: rescheduled.id)
        select(second, "leaf")
        precondition(!todos.isHidden && tasks.progress == "Todos 1/3")
        let indicator = views(footer).compactMap { $0 as? NSButton }.first { $0.title == "Todos 1/3" }!
        precondition(!indicator.isHidden)
        pair.tag = 2
        sidebar.choosePair(pair)
        precondition(!notes.isHidden && !todos.isHidden && panel.isHidden)
        try checkBackdrop("notes-todos")
        pair.tag = 0
        sidebar.choosePair(pair)
        precondition(notes.isHidden && !todos.isHidden && !panel.isHidden)
        try checkBackdrop("todos-sim")
        let old = tasks.delayed[0]
        try tasks.apply(.moveToToday, to: old.id)
        precondition(tasks.delayed.isEmpty && tasks.item(old.id)?.created == old.created)
        try tasks.apply(.toggle, to: tasks.items[2].id)
        precondition(tasks.progress == "Todos 0/4")
        try tasks.apply(.delete, to: old.id)
        let savedTasks = TodoStore(file: taskFile, now: { clock })
        precondition(savedTasks.items == tasks.items && tasks.progress == "Todos 0/3")
        precondition(savedTasks.dueToday.first?.title == "Review sidebar changes")
        try tasks.save(id: nil, title: "Due tomorrow", link: "", details: empty, dueDay: TodoStore.day(tomorrow))
        let scheduled = tasks.planned[0]
        try tasks.save(id: nil, title: "Finished early", link: "", details: empty, dueDay: scheduled.plannedDay)
        try tasks.apply(.toggle, to: tasks.items.last!.id)
        precondition(tasks.planned == [scheduled])
        if todos.isHidden { precondition(sidebar.toggleTodos()) }
        root.layoutSubtreeIfNeeded()
        click("New task")
        clock = tomorrow
        NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
        precondition(form.dueDay == TodoStore.day(clock))
        precondition(tasks.dueToday == [scheduled] && tasks.planned.isEmpty && tasks.progress == "Todos 0/1")
        precondition(tasks.delayed.count == 3 && tasks.completed.count == 2)
        chooseDueDate(nextWeek)
        clock = Calendar.current.date(byAdding: .day, value: 4, to: clock)!
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        precondition(form.dueDay == TodoStore.day(nextWeek))
        precondition(tasks.dueToday.isEmpty && tasks.delayed.last == scheduled && tasks.progress == "Todos 0/0")
        let reopened = TodoStore(file: taskFile, now: { clock })
        precondition(reopened.delayed == tasks.delayed && reopened.completed == tasks.completed)
        try reopened.apply(.toggle, to: scheduled.id)
        precondition(reopened.delayed.count == 3 && reopened.progress == "Todos 1/1")
        print("PASS due dates, rescheduling, planned order, midnight, wake and relaunch")
        precondition(DailyTodo.webURL("https://example.com") != nil && DailyTodo.webURL("file:///tmp/x") == nil)
        print("PASS daily planning, history, editing, validation, footer, persistence and all split pairs")
        print("PASS shared layout, divider widths, device isolation, rich text, undo isolation, split, tabs, workspace restoration, reconnect and cleanup")
    }
}
