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
        let window = TestWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 100),
                                styleMask: [.titled], backing: .buffered, defer: false)
        let root = window.contentView!
        let bar = CodexUsageBar(frame: .zero)
        let ownPID = Int(getpid())
        bar.foregroundPID = { ownPID }
        root.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
        root.layoutSubtreeIfNeeded()
        precondition(!CodexUsageBar.isHerdr(ownPID) && !CodexUsageBar.isHerdr(nil))
        precondition(bar.isHidden && bar.frame.height == 0)
        guard CommandLine.arguments.count == 2, let pid = Int(CommandLine.arguments[1]) else { return }
        precondition(CodexUsageBar.isHerdr(pid))
        bar.foregroundPID = { pid }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        root.layoutSubtreeIfNeeded()
        precondition(!bar.isHidden && bar.frame.height == 44)
        func findLabel(_ view: NSView) -> NSTextField? {
            if let label = view as? NSTextField { return label }
            return view.subviews.compactMap(findLabel).first
        }
        let label = findLabel(bar)!
        for _ in 0..<80 where label.stringValue.contains("Checking") {
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        print("Live:", label.stringValue, label.frame)
        precondition(label.stringValue.contains("%"))
        for fixture in [plus, usd, credits, uncapped, reached, unknown, usd + plus] {
            bar.display(fixture)
            root.layoutSubtreeIfNeeded()
            precondition(label.intrinsicContentSize.width <= label.frame.width)
        }
        bar.foregroundPID = { ownPID }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        root.layoutSubtreeIfNeeded()
        precondition(bar.isHidden && bar.frame.height == 0)
        print("PASS Herdr gate, live Codex, minimum width, hide on exit")
    }
}
