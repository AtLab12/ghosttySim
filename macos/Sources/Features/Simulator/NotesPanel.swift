import AppKit

final class NoteDivider: NSView {
    var resize: ((CGFloat) -> Void)?
    private var start: CGFloat = 0

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { resize?(380) }
        start = (superview?.frame.width ?? 0) + event.locationInWindow.x
    }

    override func mouseDragged(with event: NSEvent) {
        resize?(start - event.locationInWindow.x)
    }
}

final class NotesPanel: NSView, NSTextViewDelegate {
    private let store: WorkspaceNotes
    private let scroll = NSTextView.scrollableTextView()
    private let title = NSTextField(labelWithString: "")
    private lazy var formatting = SidebarFormatting(editor: editor, history: history, legacyImport: true)
    private var toolbar: NSStackView { formatting.toolbar }
    private let divider = NoteDivider()
    private let history = UndoManager()
    private var scope: String?
    private var sidebarKey: String?
    private var preference: WorkspaceNotes.Layout? {
        didSet {
            if let sidebarKey, let preference, preference != oldValue {
                store.saveLayout(preference, for: sidebarKey)
            }
        }
    }
    private var record: WorkspaceNotes.Record?
    private var dirty = false
    private var restoreOffset: CGFloat?
    private(set) lazy var editor: NSTextView = {
        guard let view = scroll.documentView as? NSTextView else { fatalError("Missing document view") }
        return view
    }()
    var resizeSidebar: ((CGFloat) -> Bool)?
    var returnFocus: (() -> Void)?
    var preferredWidth: CGFloat { preference?.width ?? 380 }
    var requested: Bool { preference?.visible == true }
    var available: Bool { record != nil }
    var editing: Bool { window?.firstResponder === editor }
    private lazy var collapsed = widthAnchor.constraint(equalToConstant: 0)
    private lazy var minimum = widthAnchor.constraint(greaterThanOrEqualToConstant: 280)
    private lazy var width = widthAnchor.constraint(equalToConstant: 380)

    init(store: WorkspaceNotes) {
        self.store = store
        super.init(frame: .zero)
        isHidden = true
        collapsed.isActive = true
        minimum.priority = .init(951)
        width.priority = .init(NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 2)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        title.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        title.textColor = .secondaryLabelColor
        title.lineBreakMode = .byTruncatingMiddle
        addSubview(title)
        editor.isRichText = true
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.drawsBackground = false
        editor.textContainerInset = NSSize(width: 10, height: 10)
        editor.delegate = self
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        addSubview(scroll)
        addSubview(toolbar)
        divider.toolTip = "Drag to resize Notes. Double-click to reset."
        divider.resize = { [weak self] value in
            guard let self, self.resizeSidebar?(value) != true else { return }
            self.preference?.width = min(700, max(280, value))
            self.width.constant = self.preferredWidth
        }
        addSubview(divider)
        NotificationCenter.default.addObserver(self, selector: #selector(flush),
                                               name: NSApplication.willTerminateNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { flush() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func layout() {
        super.layout()
        let top = bounds.height
        title.frame = NSRect(x: 19, y: top - 23, width: max(0, bounds.width - 35), height: 16)
        toolbar.frame = NSRect(x: 17, y: top - 55, width: toolbar.fittingSize.width, height: 28)
        scroll.frame = NSRect(x: 6, y: 6, width: max(0, bounds.width - 12), height: max(0, top - 66))
        divider.frame = NSRect(x: 0, y: 0, width: 7, height: top)
        if let offset = restoreOffset, !isHidden, scroll.frame.width > 0 {
            editor.layoutManager?.ensureLayout(for: editor.textContainer!)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
            restoreOffset = nil
        }
    }

    func bind(key: String?, sidebarKey: String?, checkout: String, label: String) {
        if key == scope && (checkout.isEmpty || record?.checkout == checkout) { return }
        flush()
        if editing {
            window?.makeFirstResponder(nil)
            returnFocus?()
        }
        editor.breakUndoCoalescing()
        history.removeAllActions()
        scope = key
        record = key.map { store.record(for: $0, checkout: checkout) }
        self.sidebarKey = sidebarKey
        preference = sidebarKey.flatMap { key in record.map { store.layout(for: key, seed: $0) } }
        title.stringValue = label
        editor.isEditable = false
        editor.textStorage?.setAttributedString(NSAttributedString(string: ""))
        dirty = false
        guard let record else { return }
        do {
            let saved = try store.load(record.id)
            let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.textColor]
            let text = saved ?? NSAttributedString(string: "Focus. Think. Stay calm. You got it.\n\n", attributes: style)
            editor.textStorage?.setAttributedString(text)
            editor.setSelectedRange(NSRange(location: saved == nil ? text.length : 0, length: 0))
            if text.length == 0 || saved == nil { editor.typingAttributes = style }
            editor.isEditable = true
            formatting.updateSize()
            restoreOffset = record.scroll
            needsLayout = true
        } catch {
            title.stringValue = "Unable to open note"
        }
    }

    func setVisible(_ visible: Bool, rememberChoice: Bool = true) {
        if !visible && !isHidden {
            flush()
            if editing { returnFocus?() }
        }
        isHidden = !visible
        collapsed.isActive = !visible
        minimum.isActive = visible
        width.constant = preferredWidth
        width.isActive = visible
        if rememberChoice && requested != visible {
            preference?.visible = visible
        }
    }

    private func remember() {
        if let scope, let record { store.update(record, for: scope) }
    }

    func undoManager(for view: NSTextView) -> UndoManager? { history }

    func textDidChange(_ notification: Notification) {
        dirty = true
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(save), object: nil)
        perform(#selector(save), with: nil, afterDelay: 0.3)
    }

    @objc private func save() {
        guard dirty, let record else { return }
        do {
            try store.save(editor.attributedString(), id: record.id)
            dirty = false
        } catch {
            title.stringValue = "Save failed — copy your note before quitting"
        }
    }

    @objc func flush() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(save), object: nil)
        save()
        if !isHidden, restoreOffset == nil {
            record?.scroll = scroll.contentView.bounds.minY
            remember()
        }
    }

    func focus() { window?.makeFirstResponder(editor) }
    func textViewDidChangeSelection(_ notification: Notification) { formatting.updateSize() }

    func handle(_ event: NSEvent) -> Bool {
        guard editing else { return false }
        if event.keyCode == 53 && event.modifierFlags.isDisjoint(with: [.command, .shift, .control, .option]) {
            returnFocus?()
            return true
        }
        return formatting.handle(event)
    }
}

@MainActor
final class SidebarFormatting: NSObject {
    let toolbar = NSStackView()
    private let size = NSPopUpButton()
    private let editor: NSTextView
    private let history: UndoManager
    private let legacyImport: Bool

    init(editor: NSTextView, history: UndoManager, legacyImport: Bool = false) {
        self.editor = editor
        self.history = history
        self.legacyImport = legacyImport
        super.init()
        configureToolbar()
    }

    private func focus() { editor.window?.makeFirstResponder(editor) }

    private func configureToolbar() {
        toolbar.spacing = 4
        size.controlSize = .small
        size.addItems(withTitles: [10, 11, 12, 13, 14, 16, 18, 20, 24, 28, 32, 40].map(String.init))
        size.selectItem(withTitle: "14")
        size.toolTip = "Font size"
        size.target = self
        size.action = #selector(changeSize)
        toolbar.addArrangedSubview(size)
        func button(_ symbol: String, _ hint: String, _ action: Selector) {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: hint)!
            let control = NSButton(image: image, target: self, action: action)
            control.bezelStyle = .accessoryBarAction
            control.toolTip = hint
            control.widthAnchor.constraint(equalToConstant: 28).isActive = true
            toolbar.addArrangedSubview(control)
        }
        button("bold", "Bold (⌘B)", #selector(bold))
        button("italic", "Italic (⌘I)", #selector(italic))
        button("underline", "Underline (⌘U)", #selector(toggleUnderline))
        button("strikethrough", "Strikethrough", #selector(strike))
        if legacyImport, let legacy = UserDefaults.standard.string(forKey: "GhosttySim.localNotes"), !legacy.isEmpty {
            button("square.and.arrow.down", "Insert previous shared scratchpad", #selector(importLegacy))
        }
    }

    @objc private func importLegacy() {
        guard editor.isEditable, let text = UserDefaults.standard.string(forKey: "GhosttySim.localNotes") else { return }
        focus()
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    private typealias Attributes = [NSAttributedString.Key: Any]

    private func format(_ transform: (inout Attributes) -> Void) {
        guard editor.isEditable else { return }
        focus()
        let range = editor.selectedRange()
        if range.length == 0 {
            var attributes = editor.typingAttributes
            transform(&attributes)
            editor.typingAttributes = attributes
        } else {
            let original = editor.attributedString().attributedSubstring(from: range)
            let result = NSMutableAttributedString(attributedString: original)
            original.enumerateAttributes(in: NSRange(location: 0, length: range.length)) { attributes, run, _ in
                var changed = attributes
                transform(&changed)
                result.setAttributes(changed, range: run)
            }
            guard editor.shouldChangeText(in: range, replacementString: nil) else { return }
            editor.textStorage?.replaceCharacters(in: range, with: result)
            editor.didChangeText()
            editor.setSelectedRange(range)
        }
        updateSize()
    }

    private var current: Attributes {
        let selection = editor.selectedRange()
        guard selection.length > 0 else { return editor.typingAttributes }
        return editor.attributedString().attributes(at: selection.location, effectiveRange: nil)
    }

    private func font(_ attributes: Attributes) -> NSFont {
        attributes[.font] as? NSFont ?? .systemFont(ofSize: 14)
    }

    func updateSize() {
        let value = String(Int(font(current).pointSize))
        if size.item(withTitle: value) == nil { size.addItem(withTitle: value) }
        size.selectItem(withTitle: value)
    }

    private func setSize(_ points: CGFloat) {
        format { $0[.font] = NSFontManager.shared.convert(font($0), toSize: min(96, max(8, points))) }
    }

    @objc private func changeSize() { setSize(CGFloat(Int(size.titleOfSelectedItem ?? "") ?? 14)) }

    private func trait(_ mask: NSFontTraitMask) {
        let manager = NSFontManager.shared
        let remove = manager.traits(of: font(current)).contains(mask)
        format {
            let previous = font($0)
            $0[.font] = remove ? manager.convert(previous, toNotHaveTrait: mask)
                : manager.convert(previous, toHaveTrait: mask)
        }
    }

    private func line(_ key: NSAttributedString.Key) {
        let remove = (current[key] as? Int ?? 0) != 0
        format { $0[key] = remove ? nil : NSUnderlineStyle.single.rawValue }
    }

    @objc private func bold() { trait(.boldFontMask) }
    @objc private func italic() { trait(.italicFontMask) }
    @objc private func toggleUnderline() { line(.underlineStyle) }
    @objc private func strike() { line(.strikethroughStyle) }

    func handle(_ event: NSEvent) -> Bool {
        guard editor.window?.firstResponder === editor else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        guard modifiers == .command || modifiers == [.command, .shift] else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        // Consume editing commands before Ghostty dispatches terminal key bindings.
        case "c" where modifiers == .command: editor.copy(nil)
        case "v" where modifiers == .command: editor.paste(nil)
        case "x" where modifiers == .command: editor.cut(nil)
        case "a" where modifiers == .command: editor.selectAll(nil)
        case "b": bold()
        case "i": italic()
        case "u": toggleUnderline()
        case "=", "+": setSize(font(current).pointSize + 1)
        case "-": setSize(font(current).pointSize - 1)
        case "z":
            if modifiers.contains(.shift) { history.redo() } else { history.undo() }
        default: return false
        }
        return true
    }
}
