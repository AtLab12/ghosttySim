import Foundation

/// Round-trip the footer's settings through the bundled CLI without a device.
@main
struct TargetCheck {
    static func main() throws {
        let files = FileManager.default
        let tmp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: tmp) }

        func invoke(_ path: String, _ args: [String]) throws -> Data {
            let process = Process()
            process.currentDirectoryURL = tmp
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            process.environment = ["XDG_CONFIG_HOME": tmp.path, "PATH": "/usr/bin:/bin"]
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            precondition(process.terminationStatus == 0)
            return data
        }

        func load() throws -> RunTargets {
            try JSONDecoder().decode(RunTargets.self, from: invoke(CommandLine.arguments[1], ["--targets"]))
        }

        _ = try invoke("/usr/bin/git", ["init", "-q"])
        var project = try load()
        let app = RunTargets.App(name: "App #1", path: ".", command: "./dev tool", args: ["--device={device.udid}"])
        project.targets["one"] = app
        project.defaultTarget = "one"
        try project.save(changed: "one")
        project = try load()
        precondition(project.targets["one"] == app)
        let legacy = "\n# retain\n[commands.run]\ncommand = \"flutter\"\n"
        try (project.source + legacy).write(toFile: project.file, atomically: true, encoding: .utf8)
        do {
            try project.save()
            preconditionFailure("Overwrote concurrent edit")
        } catch { }
        project = try load()
        project.targets["two"] = app
        try project.save(changed: "two")
        try project.select("two")
        project = try load()
        precondition(project.selected == "two")
        try project.select("")
        project = try load()
        precondition(project.selected == "one")
        project.targets["one"]?.path = "App Folder"
        try project.save(changed: "one")
        project = try load()
        precondition(project.targets["one"]?.path == "App Folder")
        project.targets["two"] = nil
        try project.save(changed: "two")
        project = try load()
        project.targets["one"] = nil
        project.defaultTarget = ""
        try project.save(changed: "one")
        project = try load()
        precondition(project.targets.isEmpty && project.source.contains(legacy))
        print("PASS footer settings round-trip, override reset, conflict detection and legacy preservation")
    }
}
