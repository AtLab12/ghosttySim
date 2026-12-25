import AppKit

// No window is shown. Supply a running Herdr PID for the optional live smoke test.
private final class TestWindow: NSWindow {
    override var occlusionState: NSWindow.OcclusionState { [.visible] }
}

@main
struct CodexUsageCheck {
    static func parse(_ json: String) throws -> [CodexUsage.Reading] {
        try JSONDecoder().decode(CodexUsage.self, from: Data(json.utf8)).readings
    }

    @MainActor
    static func main() async throws {
        let plus = try parse("""
        {"rateLimits":{"primary":{"usedPercent":90,"windowDurationMins":300}},
         "rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":26,"windowDurationMins":300},
         "secondary":{"usedPercent":56,"windowDurationMins":10080,"resetsAt":1893456000}}}}
        """)
        precondition(plus.map(\.value) == ["74%", "44%"] && plus.last?.detail.contains("Resets") == true)
        let tokens = try parse("""
        {"rateLimits":{"individualLimit":{"unit":"tokens","limit":"1000000","used":"250000","remainingPercent":75}}}
        """)
        let empty = try parse("""
        {"rateLimits":{"individualLimit":{"unit":"token","limit":"100","used":"102","remainingPercent":0},"spendControlReached":true}}
        """)
        precondition(tokens.first?.value == "750,000 tokens · 75%" && tokens.first?.showsProgress == true)
        precondition(empty.first?.value == "0 tokens · 0%")
        let snapshot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: snapshot) }
        try Data(#"{"tokenBudget":1000000,"tokensUsed":250000}"#.utf8).write(to: snapshot)
        let reading = try CodexUsageReader.tokenSnapshot(at: snapshot.path)
        precondition(reading.value == tokens.first?.value)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -360)], ofItemAtPath: snapshot.path)
        precondition((try? CodexUsageReader.tokenSnapshot(at: snapshot.path)) == nil)
        precondition(CodexUsage.TokenBudget(tokenBudget: 0, tokensUsed: 0).reading() == nil)
        let usd = try parse("""
        {"rateLimits":{"individualLimit":{"unit":"usd","limit":"150.00","used":"22.55","remainingPercent":85}}}
        """)
        precondition(usd.first?.value == "$127.45 · 85%")
        let credits = try parse("""
        {"rateLimits":{"individualLimit":{"limit":"500","used":"175","remainingPercent":65}}}
        """)
        precondition(credits.first?.value == "325 cr · 65%")
        let uncapped = try parse("""
        {"rateLimits":{"individualLimit":{"limit":"unlimited","used":"18","remainingPercent":100}}}
        """)
        precondition(uncapped.first?.value == "Uncapped" && uncapped.first?.percent == nil)
        let reached = try parse(#"{"rateLimits":{"spendControlReached":true}}"#)
        precondition(reached.first?.percent == 0)
        let unknown = try parse(#"{"rateLimits":{"planType":"enterprise","credits":{"balance":"200"}}}"#)
        precondition(unknown.first?.value == "Unavailable")
        let monthly = try parse(#"{"rateLimits":{"primary":{"usedPercent":82,"windowDurationMins":43200}}}"#)
        precondition(monthly.first?.title == "Monthly" && monthly.first?.value == "18%")
        print("PASS Plus, monthly USD, credits, uncapped, exhausted, missing, monthly window")

        _ = NSApplication.shared
        let window = TestWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 600),
                                styleMask: [.titled], backing: .buffered, defer: false)
        defer { withExtendedLifetime(window) {} }
        let root = window.contentView!
        let bar = CodexUsageBar(frame: .zero)
        let ownPID = Int(getpid())
        bar.foregroundPIDs = { [ownPID] }
        let panel = NSView()
        let terminal = NSView()
        root.addSubview(terminal)
        root.addSubview(panel)
        panel.isHidden = true
        bar.install(in: root, terminal: terminal, panel: panel)
        let width = panel.widthAnchor.constraint(equalToConstant: 0)
        width.isActive = true
        root.layoutSubtreeIfNeeded()
        precondition(!CodexUsageBar.isHerdr(ownPID) && !CodexUsageBar.isHerdr(nil))
        precondition(bar.isHidden && bar.frame.height == 0)
        guard CommandLine.arguments.count == 2, let pid = Int(CommandLine.arguments[1]) else { return }
        precondition(CodexUsageBar.isHerdr(pid))
        bar.foregroundPIDs = { [ownPID, pid] }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        root.layoutSubtreeIfNeeded()
        for size: CGFloat in [0, 380, 700, 0] {
            panel.isHidden = size == 0
            width.constant = size
            try await Task.sleep(nanoseconds: 1_100_000_000)
            root.layoutSubtreeIfNeeded()
            precondition(!bar.isHidden && bar.frame.height == 36)
            precondition(bar.subviews.first?.frame == bar.bounds.insetBy(dx: 6, dy: 6))
            precondition(bar.frame.width == root.bounds.width && panel.frame.width == size)
            precondition(terminal.frame.minY == bar.frame.maxY && panel.frame.minY == bar.frame.maxY)
            precondition(terminal.frame.width == root.bounds.width - size)
        }
        window.setContentSize(NSSize(width: 380, height: 400))
        func findLabel(_ view: NSView) -> NSTextField? {
            if let label = view as? NSTextField, label.stringValue.hasPrefix("Codex") { return label }
            return view.subviews.compactMap(findLabel).first
        }
        let label = findLabel(bar)!
        for _ in 0..<80 where label.stringValue.contains("Checking") {
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        print("Live:", label.stringValue, label.frame)
        precondition(label.stringValue.contains("%"))
        func findProgress(_ view: NSView) -> NSProgressIndicator? {
            if let progress = view as? NSProgressIndicator { return progress }
            return view.subviews.compactMap(findProgress).first
        }
        let meter = findProgress(bar)!
        for fixture in [tokens, empty, plus, usd, credits, uncapped, reached, unknown, usd + plus] {
            bar.display(fixture)
            root.layoutSubtreeIfNeeded()
            if let budget = fixture.first, budget.showsProgress {
                precondition(!meter.isHidden && meter.doubleValue == Double(budget.percent!))
                precondition(label.stringValue.contains(budget.value))
            } else {
                precondition(meter.isHidden)
            }
            precondition(label.intrinsicContentSize.width <= label.frame.width, label.stringValue)
        }
        bar.foregroundPIDs = { [ownPID] }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        root.layoutSubtreeIfNeeded()
        precondition(bar.isHidden && bar.frame.height == 0)
        print("PASS Herdr split, hidden/open/resized simulator, live Codex, minimum width, hide on exit")
    }
}
