import AppKit

struct DailyTodo: Codable, Equatable, Identifiable {
    let id: UUID
    let created: Date
    // Local due date in yyyy-MM-dd, using the original storage key for existing tasks.
    var plannedDay: String
    var completedDay: String?
    // Absent on tasks saved before progress tracking.
    var startedAt: Date?
    var inProgress: Bool { completedDay == nil && startedAt != nil }
    var title: String
    var link: String
    var details: Data?

    static func webURL(_ text: String) -> URL? {
        guard !text.isEmpty, !text.contains(where: { $0.isWhitespace }) else { return nil }
        let source = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: source), let scheme = url.scheme?.lowercased(),
              ["https", "http"].contains(scheme), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, !text.hasPrefix("/") else { return nil }
        return url
    }
}

/// Store civil dates for planning. Delayed is derived, never copied at midnight.
@MainActor
final class TodoStore: NSObject {
    static let shared = TodoStore(file: URL.applicationSupportDirectory
        .appendingPathComponent("GhosttySim/Todos/tasks.json"))
    static let changed = Notification.Name("GhosttySim.todosChanged")
    private let file: URL
    private let now: () -> Date
    private(set) var items: [DailyTodo] = []
    private(set) var today: String
    private(set) var loadFailed = false

    enum Failure: String, LocalizedError {
        case title = "Enter a task title."
        case link = "Enter a valid HTTP or HTTPS link."
        case read = "Cannot read tasks. The original file is preserved."
        case missing = "This task no longer exists."
        var errorDescription: String? { rawValue }
    }

    init(file: URL, now: @escaping () -> Date = Date.init) {
        self.file = file
        self.now = now
        today = Self.day(now())
        super.init()
        do {
            items = try JSONDecoder().decode([DailyTodo].self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            // First launch.
        } catch {
            loadFailed = true
        }
        let center = NotificationCenter.default
        for event in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange,
                      NSApplication.didBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(refreshDay), name: event, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshDay),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
    }

    static func day(_ date: Date, in zone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func date(for day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        // Noon avoids daylight saving transitions at midnight.
        let calendar = Calendar(identifier: .gregorian)
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    static func displayDate(_ day: String) -> String {
        day.split(separator: "-").reversed().joined(separator: "/")
    }

    @objc func refreshDay() {
        let current = Self.day(now())
        guard current != today else { return }
        today = current
        notify()
    }

    private func notify() {
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    var dueToday: [DailyTodo] { items.filter { $0.completedDay == nil && $0.plannedDay == today } }
    var delayed: [DailyTodo] {
        items.filter { $0.completedDay == nil && $0.plannedDay < today }.sorted { $0.plannedDay < $1.plannedDay }
    }
    var planned: [DailyTodo] {
        items.filter { $0.completedDay == nil && $0.plannedDay > today }.sorted { $0.plannedDay < $1.plannedDay }
    }
    var completed: [DailyTodo] { items.filter { $0.completedDay != nil } }
    var progress: String { loadFailed ? "Todos —" : "Todos " + fraction }

    var fraction: String {
        let done = items.filter { $0.completedDay == today }.count
        return "\(done)/\(done + dueToday.count)"
    }

    func item(_ id: UUID) -> DailyTodo? { items.first { $0.id == id } }

    private func persist(_ updated: [DailyTodo]) throws {
        guard !loadFailed else { throw Failure.read }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(updated).write(to: file, options: .atomic)
        items = updated
        notify()
    }

    func save(id: UUID?, title: String, link: String, details: NSAttributedString, dueDay: String? = nil) throws {
        refreshDay()
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Failure.title }
        guard address.isEmpty || DailyTodo.webURL(address) != nil else { throw Failure.link }
        let data = details.length == 0 ? nil : try details.data(
            from: NSRange(location: 0, length: details.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        var updated = items
        if let id {
            guard let index = updated.firstIndex(where: { $0.id == id }) else { throw Failure.missing }
            updated[index].title = name
            updated[index].link = address
            updated[index].details = data
            if let dueDay { updated[index].plannedDay = dueDay }
        } else {
            updated.append(DailyTodo(id: UUID(), created: now(), plannedDay: dueDay ?? today,
                                     title: name, link: address, details: data))
        }
        try persist(updated)
    }

    enum Change { case toggle, toggleProgress, moveToToday, delete }

    func apply(_ action: Change, to id: UUID) throws {
        refreshDay()
        var updated = items
        guard let index = updated.firstIndex(where: { $0.id == id }) else { throw Failure.missing }
        switch action {
        case .toggle:
            updated[index].completedDay = updated[index].completedDay == nil ? today : nil
            updated[index].startedAt = nil
        case .toggleProgress:
            guard updated[index].completedDay == nil else { return }
            updated[index].startedAt = updated[index].inProgress ? nil : now()
        case .moveToToday:
            updated[index].plannedDay = today
            updated[index].completedDay = nil
        case .delete:
            updated.remove(at: index)
        }
        try persist(updated)
    }
}
