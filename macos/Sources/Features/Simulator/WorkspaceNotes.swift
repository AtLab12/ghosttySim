import AppKit

@MainActor
final class WorkspaceNotes: NSObject {
    struct Record: Codable {
        var id = UUID()
        var checkout: String
        // Old per-workspace values are read only for migration.
        var visible: Bool?
        var width: CGFloat?
        var scroll: CGFloat = 0
    }

    struct Layout: Codable, Equatable {
        var visible: Bool
        var width: CGFloat
    }

    func layout(for sidebarKey: String, seed: Record) -> Layout {
        if let data = defaults.data(forKey: sidebarKey + ".notes"),
           let layout = try? JSONDecoder().decode(Layout.self, from: data) {
            return layout
        }
        return Layout(visible: seed.visible ?? false, width: seed.width ?? 380)
    }

    func saveLayout(_ layout: Layout, for sidebarKey: String) {
        if let data = try? JSONEncoder().encode(layout) { defaults.set(data, forKey: sidebarKey + ".notes") }
    }

    static let shared = WorkspaceNotes()
    private let defaults: UserDefaults
    private let folder: URL
    private let indexKey = "GhosttySim.workspaceNotes.v1"
    private var records: [String: Record] = [:]
    private var pending: [UUID: Data] = [:]

    init(defaults: UserDefaults = .standard, folder: URL = URL.applicationSupportDirectory
        .appendingPathComponent("GhosttySim/Notes", isDirectory: true)) {
        self.defaults = defaults
        self.folder = folder
        if let data = defaults.data(forKey: indexKey),
           let saved = try? JSONDecoder().decode([String: Record].self, from: data) {
            records = saved
        }
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(reconcile),
                                               name: Notification.Name("GSWorkspaceRoster"), object: nil)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: indexKey) }
    }

    func record(for key: String, checkout: String) -> Record {
        if var existing = records[key] {
            if checkout.isEmpty || existing.checkout == checkout { return existing }
            if existing.checkout.isEmpty {
                existing.checkout = checkout
                update(existing, for: key)
                return existing
            }
            remove(key)
        }
        let record = Record(checkout: checkout)
        records[key] = record
        persist()
        return record
    }

    func update(_ record: Record, for key: String) {
        guard records[key]?.id == record.id else { return }
        records[key] = record
        persist()
    }

    private func file(_ id: UUID) -> URL {
        folder.appendingPathComponent(id.uuidString + ".rtf")
    }

    // A missing file is a new note. An explicitly cleared RTF must stay empty.
    func load(_ id: UUID) throws -> NSAttributedString? {
        let url = file(id)
        let data: Data
        if let draft = pending[id] {
            data = draft
        } else {
            do {
                data = try Data(contentsOf: url)
            } catch CocoaError.fileReadNoSuchFile {
                return nil
            }
        }
        return try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                      documentAttributes: nil)
    }

    func save(_ text: NSAttributedString, id: UUID) throws {
        guard records.values.contains(where: { $0.id == id }) else { return }
        let data = try text.data(from: NSRange(location: 0, length: text.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        pending[id] = data
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: file(id), options: .atomic)
        pending[id] = nil
    }

    private func remove(_ key: String) {
        guard let id = records.removeValue(forKey: key)?.id else { return }
        pending[id] = nil
        try? FileManager.default.removeItem(at: file(id))
    }

    @objc private func reconcile(_ note: Notification) {
        guard let session = note.userInfo?["session"] as? String else { return }
        let live = note.userInfo?["live"] as? [String: String]
        let closed = note.userInfo?["closed"] as? String
        for (key, record) in records where key.hasPrefix("sim.v1.\(session).") {
            let path = live?[key]
            let replaced = !record.checkout.isEmpty && path?.isEmpty == false && path != record.checkout
            if key == closed || (live != nil && path == nil) || replaced {
                remove(key)
            }
        }
        persist()
    }
}
