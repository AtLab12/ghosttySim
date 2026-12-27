import AppKit

private struct TargetError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

struct RunTargets: Decodable {
    struct App: Codable, Equatable {
        var name: String
        var path: String
        var command: String
        var args: [String]?
    }

    let repo: String
    let checkout: String
    let file: String
    let source: String
    let state: String
    var targets: [String: App]
    var defaultTarget: String
    let override: String
    let legacyCommand: String
    let legacyArgs: [String]
    var selected: String { override.isEmpty ? defaultTarget : override }
    var ordered: [String] { targets.keys.sorted { targets[$0]!.name < targets[$1]!.name } }

    static func read(_ directory: String) throws -> Self {
        let task = Process()
        task.executableURL = AppRunPane.executable
        task.currentDirectoryURL = URL(fileURLWithPath: directory)
        task.arguments = ["--targets"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw TargetError(String(data: data, encoding: .utf8) ?? "Cannot read targets.") }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    func select(_ id: String) throws {
        let url = URL(fileURLWithPath: state)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try id.write(to: url, atomically: true, encoding: .utf8)
    }

    static func literal<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return try String(data: encoder.encode(value), encoding: .utf8) ?? ""
    }

    // Retain legacy commands, comments and unedited target sections.
    func save(changed id: String? = nil) throws {
        let url = URL(fileURLWithPath: file)
        let files = FileManager.default
        let exists = files.fileExists(atPath: file)
        let current = exists ? try String(contentsOf: url, encoding: .utf8) : ""
        guard current == source else { throw TargetError("Settings changed. Reopen the target menu and retry.") }
        if targets.isEmpty && legacyCommand.isEmpty {
            if exists { try files.removeItem(at: url) }
            return
        }
        let original = source.isEmpty ? try "[project]\nroot = \(Self.literal(repo))" : source
        var lines: [String] = []
        var skipping = false
        for line in original.components(separatedBy: "\n") {
            let key = line.prefix { $0 != "#" }.trimmingCharacters(in: .whitespacesAndNewlines)
            if key.hasPrefix("[") && key.hasSuffix("]") {
                skipping = id.map { key == "[targets.\($0)]" } ?? false
            }
            if (skipping && !key.isEmpty) || key.hasPrefix("default_target") { continue }
            lines.append(line)
            if key == "[project]", !defaultTarget.isEmpty {
                lines.append(try "default_target = \(Self.literal(defaultTarget))")
            }
        }
        if let id, let app = targets[id] {
            lines.append(try """
            \n[targets.\(id)]
            name = \(Self.literal(app.name))
            path = \(Self.literal(app.path))
            command = \(Self.literal(app.command))
            args = \(Self.literal(app.args ?? []))
            """)
        }
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let output = lines.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
        try output.write(to: url, atomically: true, encoding: .utf8)
    }
}

final class RunTargetControl: NSStackView {
    var onRun: (() -> Void)?
    private let picker = NSButton()
    private var model: RunTargets?
    private var key: String?
    private var nextRead = Date.distantPast
    private var generation = 0
    private var problem = ""
    private var managing = false
    private var folderField: NSTextField?

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        orientation = .horizontal
        spacing = 5
        let play = NSButton(image: NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Run app")!,
                            target: self, action: #selector(run))
        play.toolTip = "Run app in Herdr (⌘R)"
        picker.title = "Run target"
        picker.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        picker.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        picker.imagePosition = .imageTrailing
        picker.cell?.lineBreakMode = .byTruncatingTail
        picker.target = self
        picker.action = #selector(showMenu)
        picker.widthAnchor.constraint(lessThanOrEqualToConstant: 148).isActive = true
        for button in [play, picker] {
            button.controlSize = .small
            button.isBordered = false
            addArrangedSubview(button)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func run() { onRun?() }

    func refresh(force: Bool = false) {
        guard !managing else { return }
        guard let workspace = GSWorkspace.shared, let path = workspace.socketPath, let active = workspace.key else {
            generation += 1
            key = nil
            model = nil
            picker.title = "Run target"
            return
        }
        let pane = AppRunPane(path: path, workspaceKey: active, checkout: workspace.checkout)
        let context = active + "\n" + (pane.checkout ?? "")
        guard force || context != key || nextRead < Date() else { return }
        if context != key {
            model = nil
            picker.title = "Run target"
        }
        key = context
        nextRead = Date().addingTimeInterval(5)
        generation += 1
        let token = generation
        Task { [weak self] in
            let result = await Task.detached {
                Result {
                    guard let cwd = pane.activeDirectory() else { throw TargetError("No active Herdr directory.") }
                    return try RunTargets.read(cwd)
                }
            }.value
            guard let self, generation == token else { return }
            model = try? result.get()
            if case .failure(let error) = result { problem = error.localizedDescription }
            let app = model.flatMap { $0.targets[$0.selected] }
            picker.title = app?.name ?? "Run target"
            picker.toolTip = app?.path ?? (model == nil ? problem : "Configure run targets")
        }
    }

    @objc private func showMenu() {
        guard let model else {
            refresh(force: true)
            showError(TargetError(problem.isEmpty ? "Waiting for a Herdr checkout." : problem))
            return
        }
        // Keep the menu and any modal editor bound to the displayed checkout.
        managing = true
        generation += 1
        defer {
            managing = false
            refresh(force: true)
        }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ id: String = "", to parent: NSMenu) -> NSMenuItem {
            let item = parent.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.representedObject = id
            item.target = self
            return item
        }
        let manage = NSMenu()
        for id in model.ordered {
            guard let app = model.targets[id] else { continue }
            let suffix = id == model.defaultTarget ? "  ·  Default" : ""
            let item = add(app.name + suffix, #selector(selectApp), id, to: menu)
            item.toolTip = app.path
            item.state = id == model.selected ? .on : .off
            let actions = NSMenu()
            _ = add("Edit…", #selector(edit), id, to: actions)
            _ = add("Delete…", #selector(removeApp), id, to: actions)
            manage.addItem(withTitle: app.name, action: nil, keyEquivalent: "").submenu = actions
        }
        if !model.targets.isEmpty {
            menu.addItem(.separator())
            if !model.override.isEmpty {
                _ = add("Reset to Repository Default", #selector(selectApp), to: menu)
            }
            if model.selected != model.defaultTarget {
                _ = add("Set as Repository Default", #selector(makeDefault), to: menu)
            }
            menu.addItem(withTitle: "Manage Targets", action: nil, keyEquivalent: "").submenu = manage
        }
        _ = add("Add Target…", #selector(edit), to: menu)
        menu.popUp(positioning: nil, at: NSPoint(x: picker.frame.minX, y: bounds.maxY), in: self)
    }

    private func showError(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.runModal()
    }

    private func change(_ update: (RunTargets) throws -> Void) {
        guard let model else { return }
        do { try update(model) } catch { showError(error) }
    }

    @objc private func selectApp(_ item: NSMenuItem) {
        change { try $0.select(item.representedObject as? String ?? "") }
    }

    @objc private func makeDefault() {
        change { original in
            var updated = original
            updated.defaultTarget = original.selected
            try updated.save()
            try updated.select("")
        }
    }

    @objc private func removeApp(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let model, let app = model.targets[id] else { return }
        let alert = NSAlert()
        alert.messageText = "Remove \(app.name) from all worktrees?"
        var updated = model
        updated.targets[id] = nil
        if id == model.defaultTarget {
            updated.defaultTarget = updated.ordered.first ?? ""
            let replacement = updated.targets[updated.defaultTarget]?.name ?? "the previous run configuration"
            alert.informativeText = "The repository will use \(replacement)."
        }
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        change { _ in try updated.save(changed: id) }
    }

    @objc private func chooseFolder() {
        guard let model else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: model.checkout)
        guard panel.runModal() == .OK, let path = panel.url?.resolvingSymlinksInPath().path else { return }
        guard path == model.checkout || path.hasPrefix(model.checkout + "/") else {
            showError(TargetError("Choose a folder inside this checkout."))
            return
        }
        folderField?.stringValue = path == model.checkout ? "." : String(path.dropFirst(model.checkout.count + 1))
    }

    @objc private func edit(_ item: NSMenuItem) {
        guard var snapshot = model else { return }
        let id = item.representedObject as? String ?? ""
        let previous = snapshot.targets[id]
        let alert = NSAlert()
        alert.messageText = previous == nil ? "Add Run Target" : "Edit Run Target"
        alert.informativeText = "Shared by all worktrees of \(snapshot.repo). Arguments are a JSON array."
        let form = NSView(frame: NSRect(x: 0, y: 0, width: 430, height: 176))
        func field(_ title: String, _ value: String, _ y: CGFloat, width: CGFloat = 334) -> NSTextField {
            let label = NSTextField(labelWithString: title)
            label.frame = NSRect(x: 0, y: y, width: 90, height: 20)
            form.addSubview(label)
            let input = NSTextField(string: value)
            input.frame = NSRect(x: 96, y: y, width: width, height: 24)
            input.cell?.isScrollable = true
            form.addSubview(input)
            return input
        }
        let name = field("Name", previous?.name ?? "", 146)
        let path = field("Folder", previous?.path ?? ".", 110, width: 240)
        folderField = path
        defer { folderField = nil }
        let browse = NSButton(title: "Choose…", target: self, action: #selector(chooseFolder))
        browse.frame = NSRect(x: 338, y: 106, width: 94, height: 32)
        form.addSubview(browse)
        let command = field("Executable", previous?.command ?? snapshot.legacyCommand, 74)
        let args = field("Arguments", (try? RunTargets.literal(previous.map { $0.args ?? [] } ?? snapshot.legacyArgs)) ?? "[]", 38)
        let primary = NSButton(checkboxWithTitle: "Repository default", target: nil, action: nil)
        primary.frame = NSRect(x: 94, y: 2, width: 300, height: 24)
        if snapshot.defaultTarget == id {
            primary.state = .on
            primary.isEnabled = false
        }
        form.addSubview(primary)
        alert.accessoryView = form
        alert.window.initialFirstResponder = name
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        while alert.runModal() == .alertFirstButtonReturn {
            do {
                let values = [name, path, command].map { $0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
                let arguments = try JSONDecoder().decode([String].self, from: Data(args.stringValue.utf8))
                guard !values.contains(""), !(values + arguments).contains(where: { $0.contains("\0") }),
                      !values[1].hasPrefix("/"), !values[1].hasPrefix("~"),
                      !values[1].split(separator: "/").contains("..") else {
                    throw TargetError("Enter a name, checkout-relative folder and executable.")
                }
                let target = id.isEmpty ? UUID().uuidString.lowercased() : id
                snapshot.targets[target] = .init(name: values[0], path: values[1], command: values[2], args: arguments)
                if primary.state == .on { snapshot.defaultTarget = target }
                try snapshot.save(changed: target)
                return
            } catch {
                showError(error)
            }
        }
    }
}
