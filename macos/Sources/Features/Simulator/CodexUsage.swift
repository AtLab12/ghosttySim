import Foundation

/// A read-only subset of the Codex app-server account/rateLimits/read response.
struct CodexUsage: Decodable {
    struct Window: Decodable {
        let usedPercent: Int
        let windowDurationMins: Int?
        let resetsAt: TimeInterval?
    }

    struct Budget: Decodable {
        let limit: String
        let used: String
        let remainingPercent: Int
        let unit: String?
        let resetsAt: TimeInterval?
    }

    struct Bucket: Decodable {
        let limitId: String?
        let primary: Window?
        let secondary: Window?
        let individualLimit: Budget?
        let spendControlReached: Bool?
        let planType: String?
    }

    struct Reading {
        let title: String
        let value: String
        let detail: String
        let percent: Int?
        let showsProgress: Bool

        init(_ title: String, _ value: String, percent: Int? = nil, reset: TimeInterval? = nil,
             showsProgress: Bool = false) {
            self.showsProgress = showsProgress
            self.title = title
            self.value = value
            self.percent = percent
            var text = "\(title)  \(value)"
            if let reset, reset > 0 {
                text += "   Resets " + Date(timeIntervalSince1970: reset).formatted(date: .abbreviated, time: .shortened)
            }
            detail = text
        }
    }

    struct TokenBudget: Decodable {
        let tokenBudget: Int64
        let tokensUsed: Int64

        func reading(reset: TimeInterval? = nil) -> Reading? {
            guard tokenBudget > 0, tokensUsed >= 0 else { return nil }
            let remaining = max(0, tokenBudget - tokensUsed)
            let percent = Int((Double(remaining) / Double(tokenBudget) * 100).rounded())
            let count = remaining.formatted(.number.locale(Locale(identifier: "en_US")))
            return Reading("Tokens", "\(count) tokens · \(percent)%", percent: percent,
                           reset: reset, showsProgress: true)
        }
    }

    let rateLimits: Bucket?
    let rateLimitsByLimitId: [String: Bucket]?
    let ordinaryUsageAllowed: Bool?

    var readings: [Reading] {
        let legacy = rateLimits?.limitId == nil || rateLimits?.limitId == "codex" ? rateLimits : nil
        guard let bucket = rateLimitsByLimitId?["codex"] ?? legacy else { return [] }
        var values: [Reading] = []
        if let budget = bucket.individualLimit, ["token", "tokens"].contains(budget.unit?.lowercased() ?? ""),
           let cap = Int64(budget.limit), let used = Int64(budget.used),
           let reading = TokenBudget(tokenBudget: cap, tokensUsed: used).reading(reset: budget.resetsAt) {
            values.append(reading)
            if bucket.spendControlReached == true && used < cap {
                values.append(Reading("Budget", "Limit reached", percent: 0))
            }
        } else if bucket.spendControlReached == true {
            values.append(Reading("Budget", "Limit reached", percent: 0))
        } else if let budget = bucket.individualLimit {
            if budget.limit.lowercased() == "unlimited" {
                values.append(Reading("Budget", "Uncapped"))
            } else {
                let left = min(100, max(0, budget.remainingPercent))
                let value = Self.remaining(budget).map { "\($0) · \(left)%" } ?? "\(left)%"
                values.append(Reading("Monthly", value, percent: left, reset: budget.resetsAt))
            }
        }
        for window in [bucket.primary, bucket.secondary].compactMap({ $0 }) {
            guard let minutes = window.windowDurationMins, minutes > 0 else { continue }
            let title: String
            switch minutes {
            case 300: title = "5h"
            case 10080: title = "Weekly"
            case 40320...44640: title = "Monthly"
            default: title = minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes)m"
            }
            let left = 100 - min(100, max(0, window.usedPercent))
            values.append(Reading(title, "\(left)%", percent: left, reset: window.resetsAt))
        }
        if values.isEmpty, let plan = bucket.planType,
           plan.contains("enterprise") || plan.contains("business") || ["team", "ent26"].contains(plan) {
            values.append(Reading("Budget", "Unavailable"))
        }
        if ordinaryUsageAllowed == false && bucket.spendControlReached != true {
            values.insert(Reading("Usage", "Restricted", percent: 0), at: 0)
        }
        return values
    }

    private static func remaining(_ budget: Budget) -> String? {
        let locale = Locale(identifier: "en_US_POSIX")
        guard let cap = Decimal(string: budget.limit, locale: locale),
              let spent = Decimal(string: budget.used, locale: locale) else { return nil }
        let amount = max(0, cap - spent)
        switch budget.unit {
        case "usd": return amount.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
        case "credit", nil: return amount.formatted(.number.precision(.fractionLength(0...2))) + " cr"
        default: return nil
        }
    }
}

enum CodexUsageReader {
    private struct Reply: Decodable {
        let id: Int
        let result: CodexUsage?
    }

    enum Failure: Error {
        case missingClient
        case unavailable
    }

    // Finder launches typically lack the user's shell PATH. Use a known
    // installation or an explicit absolute path, never a project executable.
    static func executable() -> URL? {
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser.path
        let override = UserDefaults.standard.string(forKey: "GsimCodexPath")
        let bundledCLI = "/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
        var locations = [
            "/Applications/ChatGPT.app" + bundledCLI,
            "/Applications/Codex.app" + bundledCLI,
            home + "/Applications/ChatGPT.app" + bundledCLI,
            home + "/Applications/Codex.app" + bundledCLI,
            "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex", "/usr/local/bin/codex", home + "/.local/bin/codex"
        ]
        let versions = home + "/.nvm/versions/node"
        if let installed = try? manager.contentsOfDirectory(atPath: versions) {
            for version in installed.sorted(by: { $0.localizedStandardCompare($1) == .orderedDescending }) {
                locations.append(versions + "/" + version + "/bin/codex")
            }
        }
        for path in override.map({ [$0] }) ?? locations where path.hasPrefix("/") && manager.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    static func tokenSnapshot(at path: String) throws -> CodexUsage.Reading {
        guard path.hasPrefix("/") else { throw Failure.unavailable }
        let url = URL(fileURLWithPath: path)
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
        guard info.isRegularFile == true, let size = info.fileSize, size <= 4096,
              let modified = info.contentModificationDate, abs(modified.timeIntervalSinceNow) <= 300,
              let reading = try JSONDecoder().decode(CodexUsage.TokenBudget.self, from: Data(contentsOf: url)).reading()
        else { throw Failure.unavailable }
        return reading
    }

    static func read() async throws -> [CodexUsage.Reading] {
        // Optional company-managed snapshot. Never infer account tokens from
        // a thread's context window, credits or time-based rate limits.
        if let path = UserDefaults.standard.string(forKey: "GsimTokenBudgetPath") {
            return [try tokenSnapshot(at: path)]
        }
        guard let url = executable() else { throw Failure.missingClient }
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = url
        process.arguments = ["app-server", "--listen", "stdio://"]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = url.deletingLastPathComponent().path + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        try process.run()
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: timeout)
        defer {
            timeout.cancel()
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
        }
        return try await withTaskCancellationHandler {
            let hello = #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"ghosttysim","version":"1","title":"GhosttySim"}}}"#
            try input.fileHandleForWriting.write(contentsOf: Data((hello + "\n").utf8))
            let decoder = JSONDecoder()
            for try await line in output.fileHandleForReading.bytes.lines {
                try Task.checkCancellation()
                guard let response = try? decoder.decode(Reply.self, from: Data(line.utf8)) else { continue }
                if response.id == 1 {
                    let request = """
                    {"method":"initialized","params":{}}
                    {"id":2,"method":"account/rateLimits/read","params":{"excludeResetCreditDetails":true}}
                    """
                    try input.fileHandleForWriting.write(contentsOf: Data((request + "\n").utf8))
                } else if response.id == 2 {
                    guard let values = response.result?.readings, !values.isEmpty else { throw Failure.unavailable }
                    return values
                }
            }
            throw Failure.unavailable
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
