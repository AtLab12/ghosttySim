import Foundation

// Compile alongside GsimIntegration.swift and pass a built GhosttySim.app.
@main
struct SkillCheck {
    static func main() throws {
        let files = FileManager.default
        let suite = UUID().uuidString
        let home = files.temporaryDirectory.appendingPathComponent(suite)
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? files.removeItem(at: home)
        }
        let contents = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Contents")
        let first = home.appendingPathComponent("first/Contents")
        let second = home.appendingPathComponent("second/Contents")
        let skill = "Resources/skills/gsim-setup"
        for path in [skill, "MacOS/gsim"] {
            let item = first.appendingPathComponent(path)
            try files.createDirectory(at: item.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: contents.appendingPathComponent(path), to: item)
        }
        let shared = home.appendingPathComponent(".agents/skills/gsim-setup")
        let claude = home.appendingPathComponent(".claude/skills/gsim-setup")
        let cli = home.appendingPathComponent(".local/bin/gsim")
        for location in [first, first, second] {
            if location == second {
                try files.createDirectory(at: second.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files.moveItem(at: first, to: second)
            }
            GsimIntegration.install(contents: location, home: home, defaults: defaults)
            for link in [shared, claude] {
                precondition(files.fileExists(atPath: link.appendingPathComponent("SKILL.md").path))
                precondition(files.fileExists(atPath: link.appendingPathComponent("agents/openai.yaml").path))
            }
            precondition(files.isExecutableFile(atPath: cli.path))
        }
        try files.removeItem(at: shared)
        try files.createDirectory(at: shared, withIntermediateDirectories: false)
        try files.removeItem(at: cli)
        try files.createSymbolicLink(atPath: cli.path, withDestinationPath: "custom")
        GsimIntegration.install(contents: second, home: home, defaults: defaults)
        let destination = try files.destinationOfSymbolicLink(atPath: cli.path)
        precondition(destination == "custom")
        precondition(!files.fileExists(atPath: shared.appendingPathComponent("SKILL.md").path))
        print("Skill registration checks passed")
    }
}
