import AppKit

// Offscreen. No Herdr connection, simulator selection or user note files.
@main
struct NotesCheck {
    @MainActor
    static func main() throws {
        _ = NSApplication.shared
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
        let sidebar = WorkspaceSidebar(simulator: panel, store: store)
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
        footer.install(in: root, terminal: terminal, panel: panel, notesPanel: notes, header: sidebar)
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
            let rect = sidebar.frame.union(notes.isHidden ? panel.frame : notes.frame)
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
        let split = sidebar.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == "Show side by side" }!
        split.performClick(nil)
        root.layoutSubtreeIfNeeded()
        precondition(!panel.isHidden && !notes.isHidden && notes.frame.maxX == panel.frame.minX)
        precondition(terminal.frame.maxX == notes.frame.minX && sidebar.frame.width == 790)
        precondition(terminal.frame.width == 610 && notes.frame.maxY == sidebar.frame.minY)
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
        precondition(panel.frame.width == 515 && notes.frame.width == 320)
        precondition((panel.value(forKey: "settings") as? [String: Any])?["udid"] as? String == "second")
        select(first, "main")
        precondition(!panel.isHidden && !notes.isHidden)
        precondition((panel.value(forKey: "settings") as? [String: Any])?["udid"] as? String == "first")
        let tabs = sidebar.subviews.compactMap { $0 as? NSSegmentedControl }.first!
        tabs.selectedSegment = 1
        tabs.sendAction(tabs.action!, to: tabs.target)
        precondition(!panel.isHidden && notes.isHidden)
        select(second, "leaf")
        precondition(!panel.isHidden && notes.isHidden && panel.frame.width == 515 && tabs.selectedSegment == 1)
        select(first, "main")
        try checkBackdrop("simulator")
        tabs.selectedSegment = 0
        tabs.sendAction(tabs.action!, to: tabs.target)
        precondition(panel.isHidden && !notes.isHidden)
        _ = panel.prepare(forRun: nil)
        precondition(!panel.isHidden && notes.isHidden)
        precondition(sidebar.toggleNotes())
        precondition(panel.isHidden && !notes.isHidden)
        select(nil, "")
        precondition(sidebar.isHidden)
        select(first, "main")
        precondition(editor.string == "First")
        let restored = WorkspaceNotes(defaults: defaults, folder: folder)
        let layout = restored.layout(for: workspace.sidebarKey, seed: restored.record(for: second, checkout: "leaf"))
        precondition(layout.visible && layout.width == 320)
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
        print("PASS shared layout, divider widths, device isolation, rich text, undo isolation, split, tabs, workspace restoration, reconnect and cleanup")
    }
}
