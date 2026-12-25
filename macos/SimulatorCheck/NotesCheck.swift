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
        defer {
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
        select(first, "main")
        root.addSubview(terminal)
        root.addSubview(panel)
        footer.install(in: root, terminal: terminal, panel: panel, notesPanel: notes, header: sidebar)
        sidebar.attach(to: root, terminal: terminal)
        precondition(!sidebar.toggleNotes())
        sidebar.setHerdr(true)
        precondition(sidebar.toggleNotes())
        root.layoutSubtreeIfNeeded()
        precondition(panel.isHidden && !notes.isHidden && notes.frame.width == 380)
        let editor = notes.editor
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
        precondition(notes.isHidden && editor.string.isEmpty && editor.undoManager?.canUndo != true)
        precondition(sidebar.toggleNotes())
        editor.insertText("Leaf", replacementRange: editor.selectedRange())
        select(first, "main")
        precondition(editor.string == "First" && isBold())
        checkFormatting()
        if let output = ProcessInfo.processInfo.environment["NOTES_PREVIEW"] {
            let rect = NSRect(x: 1020, y: 0, width: 380, height: 720)
            if let rep = root.bitmapImageRepForCachingDisplay(in: rect) {
                root.cacheDisplay(in: rect, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output))
            }
        }
        let split = sidebar.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == "Show side by side" }!
        split.performClick(nil)
        root.layoutSubtreeIfNeeded()
        precondition(!panel.isHidden && !notes.isHidden && notes.frame.maxX == panel.frame.minX)
        precondition(terminal.frame.maxX == notes.frame.minX && sidebar.frame.width == 760)
        precondition(terminal.frame.width == 640 && notes.frame.maxY == sidebar.frame.minY)
        window.setContentSize(NSSize(width: 800, height: 720))
        root.layoutSubtreeIfNeeded()
        precondition(notes.isHidden && !panel.isHidden && !split.isEnabled)
        window.setContentSize(NSSize(width: 1400, height: 720))
        root.layoutSubtreeIfNeeded()
        precondition(!notes.isHidden && !panel.isHidden)
        select(second, "leaf")
        precondition(panel.isHidden && editor.string == "Leaf")
        select(first, "main")
        precondition(!panel.isHidden && !notes.isHidden)
        let tabs = sidebar.subviews.compactMap { $0 as? NSSegmentedControl }.first!
        tabs.selectedSegment = 1
        tabs.sendAction(tabs.action!, to: tabs.target)
        precondition(!panel.isHidden && notes.isHidden)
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
        let persisted = try restored.load(restored.record(for: second, checkout: "leaf").id)
        precondition(persisted.string == "Leaf")
        NotificationCenter.default.post(name: Notification.Name("GSWorkspaceRoster"), object: workspace,
                                        userInfo: ["session": session, "live": [first: "main"], "closed": second])
        select(second, "leaf")
        precondition(editor.string.isEmpty && !notes.requested)
        print("PASS rich text, undo isolation, split, tabs, workspace restoration, reconnect and cleanup")
    }
}
