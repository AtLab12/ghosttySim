import AppKit

private final class ResourceWindow: NSWindow {
    override var occlusionState: NSWindow.OcclusionState { [.visible] }
}

@main
struct ResourceCheck {
    private static func checkGroups() {
        let map = ResourceSampler.group(
            parents: [10: 1, 11: 10, 12: 11, 13: 12, 14: 11, 15: 14, 16: 10, 17: 16, 18: 1],
            roots: [10: "shared", 11: "a", 12: "a", 16: "b"])
        precondition(map == [10: "shared", 11: "a", 12: "a", 13: "a", 14: "a", 15: "a", 16: "b", 17: "b"])
        print("PASS nested foreground and background jobs, sibling workspaces, unrelated process excluded")
    }

    @MainActor
    static func main() async throws {
        checkGroups()
        guard CommandLine.arguments.count > 1, let pid = Int(CommandLine.arguments[1]) else { return }
        _ = NSApplication.shared
        if let path = ProcessInfo.processInfo.environment["HERDR_SOCKET_PATH"] {
            guard let first = await ResourceSampler.shared.read(path: path) else { fatalError("Missing Herdr snapshot") }
            precondition(first.warmingUp)
            try await Task.sleep(nanoseconds: 1_200_000_000)
            guard let next = await ResourceSampler.shared.read(path: path) else { fatalError("Missing second sample") }
            precondition(!next.warmingUp && next.total.megabytes > 0 && next.total.count >= 2)
            precondition(next.rows.last?.id == ResourceSampler.common)
            print("Live session:", next.rows.count - 1, "workspaces,", next.total.count, "processes, partial:", next.partial)
        }
        let window = ResourceWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 330),
                                    styleMask: [.titled], backing: .buffered, defer: false)
        defer { withExtendedLifetime(window) {} }
        let root = window.contentView!
        let footer = CodexUsageBar(frame: .zero)
        footer.setTodoProgress("Todos 3/7")
        let sidebar = ResourceSidebar(totals: footer.totals)
        let terminal = NSView()
        let panel = NSView()
        root.addSubview(panel)
        root.addSubview(terminal)
        panel.widthAnchor.constraint(equalToConstant: 0).isActive = true
        footer.foregroundPIDs = { [pid] }
        footer.detailsChanged = { sidebar.setDetailsVisible($0) }
        footer.herdrChanged = { sidebar.setActive($0) }
        footer.install(in: root, terminal: terminal, panel: panel, resources: sidebar)
        root.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 1_200_000_000)
        let report = ResourceReport(rows: [
            .init(id: "w1", number: 1, title: "Experiments", focused: false,
                  usage: .init(tenths: 115, megabytes: 218, count: 4)),
            .init(id: "w2", number: 2, title: "Worktree with an unusually long title", focused: true,
                  usage: .init(tenths: 1023, megabytes: 2058, count: 11)),
            .init(id: "w3", number: 3, title: "Leaf", focused: false,
                  usage: .init(tenths: 0, megabytes: 5, count: 1)),
            .init(id: ResourceSampler.common, number: 0, title: "Shared", focused: false,
                  usage: .init(tenths: 34, megabytes: 350, count: 3)),
        ], warmingUp: false, partial: false)
        precondition(report.total == .init(tenths: 1172, megabytes: 2631, count: 19))
        sidebar.display(report)
        footer.display([.init("5h", "75%", percent: 75), .init("Weekly", "42%", percent: 42)])
        precondition(footer.totals.stringValue == "CPU 117.2%    RAM 2.631 GB")
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let toggle = views(sidebar).compactMap { $0 as? NSButton }.first { $0.toolTip?.contains("workspace titles") == true }!
        func check(_ name: String) throws {
            root.layoutSubtreeIfNeeded()
            precondition(!sidebar.isHidden && terminal.frame.minX == sidebar.frame.maxX)
            precondition(sidebar.frame.minY == footer.frame.maxY && footer.frame.width == root.bounds.width)
            let labels = views(sidebar).compactMap { $0 as? NSTextField }
            let fields = labels.map(\.stringValue)
            let shared = labels.first { $0.stringValue == "Shared" }!
            precondition(shared.frame.width >= shared.intrinsicContentSize.width)
            precondition(fields.contains("Shared") && fields.contains("102.3%") && fields.contains("2.058") && fields.contains("0.005"))
            if let folder = ProcessInfo.processInfo.environment["RESOURCE_PREVIEW"],
               let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
                root.cacheDisplay(in: root.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/" + name + ".png"))
            }
        }
        let details = views(footer).compactMap { $0 as? NSButton }.first { $0.title == "Detailed stats" }!
        root.layoutSubtreeIfNeeded()
        precondition(sidebar.isHidden && sidebar.frame.width == 0 && terminal.frame.width == root.bounds.width)
        details.performClick(nil)
        try check("compact")
        let small = sidebar.frame.width
        precondition(small == 134)
        toggle.performClick(nil)
        try check("expanded")
        precondition(sidebar.frame.width == 320)
        details.performClick(nil)
        root.layoutSubtreeIfNeeded()
        precondition(sidebar.isHidden && sidebar.frame.width == 0 && terminal.frame.width == root.bounds.width)
        precondition(footer.totals.stringValue == "CPU 117.2%    RAM 2.631 GB")
        details.performClick(nil)
        try check("reopened")
        precondition(sidebar.frame.width == 320)
        window.setContentSize(NSSize(width: 560, height: 330))
        try check("narrow")
        precondition(footer.frame.height == 56)
        toggle.performClick(nil)
        footer.foregroundPIDs = { [] }
        try await Task.sleep(nanoseconds: 1_100_000_000)
        root.layoutSubtreeIfNeeded()
        precondition(sidebar.frame.width == 0 && footer.frame.height == 0)
        print("PASS compact and expanded views, exact footer total, narrow layout and teardown")
    }
}
