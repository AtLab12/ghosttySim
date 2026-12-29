import AppKit

final class TodoForm: NSView, NSTextViewDelegate, NSTextFieldDelegate {
    private let heading = NSTextField(labelWithString: "")
    let title = NSTextField()
    let link = NSTextField()
    private let dueLabel = NSTextField(labelWithString: "Due date")
    let dueDate = NSDatePicker()
    private var defaultDay: String?
    var dueDay: String { TodoStore.day(dueDate.dateValue, in: dueDate.timeZone ?? .current) }
    private let body = NSTextView.scrollableTextView()
    private let hint = NSTextField(labelWithString: "Description")
    private let history = UndoManager()
    private(set) lazy var editor: NSTextView = {
        guard let text = body.documentView as? NSTextView else { fatalError("Missing document view") }
        return text
    }()
    private lazy var formatting = SidebarFormatting(editor: editor, history: history)
    private let cancel = NSButton()
    private let save = NSButton()
    private let trash = NSButton()
    private let progress = NSButton(checkboxWithTitle: "In progress", target: nil, action: nil)
    private var original: DailyTodo?
    private(set) var hasChanges = false
    private(set) var isPreview = false
    var id: UUID? { original?.id }
    var dismiss: (() -> Void)?
    var saveTask: (() -> Void)?
    var toggleProgress: ((UUID) -> Void)?
    var deleteTask: ((UUID) -> Void)?
    var editing: Bool {
        guard let target = window?.firstResponder else { return false }
        return target === editor || target === title.currentEditor() || target === link.currentEditor()
            || target === dueDate || target === dueDate.currentEditor()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.045).cgColor
        layer?.cornerRadius = 9
        heading.font = .systemFont(ofSize: 16, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail
        hint.textColor = .placeholderTextColor
        hint.font = .systemFont(ofSize: 16)
        for field in [title, link] {
            field.font = .systemFont(ofSize: 16)
            field.bezelStyle = .roundedBezel
            field.usesSingleLineMode = true
            field.delegate = self
        }
        title.placeholderString = "Title"
        link.placeholderString = "Link (optional)"
        dueLabel.font = .systemFont(ofSize: 15, weight: .medium)
        dueLabel.textColor = .secondaryLabelColor
        dueDate.setAccessibilityLabel("Due date")
        dueDate.datePickerStyle = .textFieldAndStepper
        dueDate.datePickerElements = .yearMonthDay
        dueDate.presentsCalendarOverlay = true
        dueDate.font = .systemFont(ofSize: 15)
        dueDate.target = self
        dueDate.action = #selector(changeDate)
        dueDate.isContinuous = true
        editor.isRichText = true
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.delegate = self
        editor.textContainerInset = NSSize(width: 4, height: 6)
        editor.backgroundColor = NSColor(white: 0.095, alpha: 1)
        body.borderType = .noBorder
        body.autohidesScrollers = true
        body.scrollerStyle = .overlay
        body.backgroundColor = editor.backgroundColor
        body.wantsLayer = true
        body.layer?.cornerRadius = 6
        body.layer?.masksToBounds = true
        for button in [cancel, save, trash] {
            button.target = self
            button.bezelStyle = .rounded
            button.controlSize = .regular
        }
        progress.target = self
        progress.action = #selector(changeProgress)
        progress.controlSize = .small
        addSubview(progress)
        trash.toolTip = "Delete task"
        trash.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Delete task")
        trash.isBordered = false
        trash.action = #selector(removeTask)
        cancel.action = #selector(closeForm)
        save.action = #selector(submit)
        for view in [heading, title, link, dueLabel, dueDate, formatting.toolbar, body, trash, cancel, save] { addSubview(view) }
        editor.addSubview(hint)
        hint.frame = NSRect(x: 9, y: 6, width: 120, height: 22)
        title.nextKeyView = link
        link.nextKeyView = dueDate
        dueDate.nextKeyView = editor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var controlsHeight: CGFloat { isPreview ? 86 : 218 }

    func preferredHeight(available: CGFloat) -> CGFloat {
        // Share the space left after the controls between the description and task list.
        let descriptionHeight = min(480, max(120, ((available - controlsHeight) * 0.6).rounded()))
        return min(controlsHeight + descriptionHeight, max(0, available - 40))
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let top = bounds.height
        let statusWidth = progress.isHidden ? 0 : ceil(progress.fittingSize.width)
        progress.frame = NSRect(x: width - 12 - statusWidth, y: top - 30, width: statusWidth, height: 22)
        heading.frame = NSRect(x: 12, y: top - 30, width: max(0, width - 30 - statusWidth), height: 22)
        trash.frame = NSRect(x: 10, y: 8, width: 28, height: 32)
        title.frame = NSRect(x: 10, y: top - 66, width: max(0, width - 20), height: 29)
        link.frame = NSRect(x: 10, y: top - 101, width: max(0, width - 20), height: 29)
        dueLabel.frame = NSRect(x: 12, y: top - 132, width: 78, height: 22)
        let pickerWidth = min(max(0, width - 98), max(148, dueDate.fittingSize.width))
        dueDate.frame = NSRect(x: width - 10 - pickerWidth, y: top - 136, width: pickerWidth, height: 29)
        let toolbar = formatting.toolbar
        toolbar.frame = NSRect(x: 10, y: top - 166, width: toolbar.fittingSize.width, height: 26)
        body.frame = NSRect(x: 10, y: 48, width: max(0, width - 20), height: max(0, top - controlsHeight))
        save.frame = NSRect(x: width - 112, y: 8, width: 104, height: 32)
        cancel.frame = NSRect(x: width - 198, y: 8, width: 84, height: 32)
    }

    private func setDueDay(_ day: String) {
        dueDate.timeZone = .current
        dueDate.dateValue = TodoStore.date(for: day) ?? Date()
    }

    private func updateProgress(_ item: DailyTodo?) {
        progress.isHidden = item == nil || item?.completedDay != nil
        progress.state = item?.inProgress == true ? .on : .off
        needsLayout = true
    }

    func refreshTask(from store: TodoStore) {
        // A task can be rescheduled from its menu while the editor is open.
        if let original {
            guard let item = store.item(original.id) else {
                close()
                return
            }
            self.original?.startedAt = item.startedAt
            self.original?.completedDay = item.completedDay
            updateProgress(item)
            if original.plannedDay != item.plannedDay && dueDay == original.plannedDay {
                setDueDay(item.plannedDay)
                self.original?.plannedDay = item.plannedDay
            }
            return
        }
        let today = store.today
        guard let defaultDay, defaultDay != today, dueDay == defaultDay else { return }
        setDueDay(today)
        self.defaultDay = today
    }

    @objc private func changeDate() {
        defaultDay = nil
        hasChanges = true
    }

    func show(_ item: DailyTodo?, preview: Bool, dueDay: String) throws {
        let text = try item?.details.map {
            try NSAttributedString(data: $0, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                   documentAttributes: nil)
        } ?? NSAttributedString(string: "")
        if editing { window?.makeFirstResponder(nil) }
        original = item
        isPreview = preview
        isHidden = false
        heading.stringValue = preview ? item?.title ?? "" : item == nil ? "New task" : "Edit task"
        heading.textColor = .labelColor
        heading.toolTip = heading.stringValue
        title.stringValue = item?.title ?? ""
        link.stringValue = item?.link ?? ""
        defaultDay = item == nil ? dueDay : nil
        setDueDay(dueDay)
        dueLabel.isHidden = preview
        dueDate.isHidden = preview
        title.isHidden = preview
        link.isHidden = preview
        formatting.toolbar.isHidden = preview
        trash.isHidden = item == nil
        updateProgress(item)
        save.title = preview ? "Edit" : "Save task"
        save.toolTip = preview ? "Edit task" : "Save task (⌘Return)"
        cancel.title = preview ? "Close" : "Cancel"
        editor.isEditable = !preview
        editor.isSelectable = true
        editor.breakUndoCoalescing()
        history.removeAllActions()
        editor.textStorage?.setAttributedString(text)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.scrollToBeginningOfDocument(nil)
        if text.length == 0 {
            editor.typingAttributes = [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.textColor]
        }
        formatting.updateSize()
        hint.stringValue = preview ? "No description" : "Description"
        hint.isHidden = text.length != 0
        hasChanges = false
        superview?.needsLayout = true
        needsLayout = true
        if preview { window?.makeFirstResponder(editor) } else { window?.makeFirstResponder(title) }
    }

    func close() {
        if editing { window?.makeFirstResponder(nil) }
        isHidden = true
        original = nil
        defaultDay = nil
        hasChanges = false
    }

    func error(_ message: String) {
        heading.stringValue = message
        heading.toolTip = message
        heading.textColor = TodoPalette.orange
    }

    func undoManager(for view: NSTextView) -> UndoManager? { history }
    func controlTextDidChange(_ obj: Notification) { hasChanges = true }
    func textViewDidChangeSelection(_ notification: Notification) { formatting.updateSize() }

    func textDidChange(_ notification: Notification) {
        hasChanges = true
        hint.isHidden = !editor.string.isEmpty
    }

    @objc private func changeProgress() {
        // The store notification updates the checkbox only after a successful write.
        updateProgress(original)
        if let id { toggleProgress?(id) }
    }

    @objc private func removeTask() { if let id { deleteTask?(id) } }
    @objc private func closeForm() { dismiss?() }

    @objc private func submit() {
        if isPreview {
            guard let original else { return }
            do { try show(original, preview: false, dueDay: original.plannedDay) } catch { self.error(error.localizedDescription) }
        } else {
            saveTask?()
        }
    }

    func handle(_ event: NSEvent) -> Bool {
        guard editing else { return false }
        let input = window?.firstResponder as? NSTextView
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if event.keyCode == 53 && modifiers.isEmpty && input?.hasMarkedText() != true {
            closeForm()
            return true
        }
        if event.keyCode == 36 && modifiers == .command {
            if !event.isARepeat { submit() }
            return true
        }
        guard let input else { return false }
        if input === editor && !isPreview { return formatting.handle(event) }
        guard modifiers == .command || modifiers == [.command, .shift] else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c": input.copy(nil)
        case "a": input.selectAll(nil)
        case "v" where input.isEditable: input.pasteAsPlainText(nil)
        case "x" where input.isEditable: input.cut(nil)
        case "z" where input.isEditable:
            if modifiers.contains(.shift) { input.undoManager?.redo() } else { input.undoManager?.undo() }
        default: return false
        }
        return true
    }
}
