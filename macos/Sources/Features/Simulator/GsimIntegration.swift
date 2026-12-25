import Foundation
import OSLog

enum GsimIntegration {
    static func install(
        contents: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        defaults: UserDefaults = .standard
    ) {
        let files = FileManager.default
        let skill = "Resources/skills/gsim-setup"
        // Launching from the read-only installer must not leave dangling links.
        guard (try? contents.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) != true,
              files.fileExists(atPath: contents.appendingPathComponent(skill + "/SKILL.md").path),
              files.isExecutableFile(atPath: contents.appendingPathComponent("MacOS/gsim").path),
              !contents.pathComponents.contains("AppTranslocation") else { return }

        let links = [
            ".agents/skills/gsim-setup": skill,
            ".claude/skills/gsim-setup": skill,
            ".local/bin/gsim": "MacOS/gsim"
        ]
        for (relative, resource) in links {
            let link = home.appendingPathComponent(relative)
            let target = contents.appendingPathComponent(resource)
            let key = "GsimLink." + relative
            do {
                if let existing = try? files.destinationOfSymbolicLink(atPath: link.path) {
                    // Only repair our own broken links after the app moves.
                    guard existing == defaults.string(forKey: key),
                          existing != target.path, !files.fileExists(atPath: link.path) else { continue }
                    try files.removeItem(at: link)
                } else if files.fileExists(atPath: link.path) {
                    continue
                }
                try files.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files.createSymbolicLink(at: link, withDestinationURL: target)
                defaults.set(target.path, forKey: key)
            } catch {
                Logger().error("Could not register \(relative): \(error.localizedDescription)")
            }
        }
    }
}
