import CoreGraphics
import Foundation

/// Runs off the main thread. All mutations target an explicit Herdr pane ID.
struct AppRunPane {
    let path: String
    let workspaceKey: String
    var checkout: String?

    static var executable: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/gsim")
    }

    private typealias Object = [String: Any]
    private static let label = "App run"

    private func request(_ method: String, _ params: Object = [:]) -> Object? {
        GSWorkspace.send(method, params: params, at: path)
    }

    private struct Tile {
        let id: String
        let rect: CGRect

        init?(_ pane: Object) {
            guard let id = pane["pane_id"] as? String,
                  let rect = pane["rect"] as? [String: Int],
                  let x = rect["x"], let y = rect["y"],
                  let width = rect["width"], let height = rect["height"],
                  width > 0, height > 0 else { return nil }
            self.id = id
            self.rect = CGRect(x: x, y: y, width: width, height: height)
        }
    }

    private func split(_ tiles: [Tile], cwd: String) -> String? {
        // The bottom-right tile reaches both outer edges, even in nested splits.
        guard let corner = tiles.max(by: {
            $0.rect.maxX + $0.rect.maxY < $1.rect.maxX + $1.rect.maxY
        }) else { return nil }

        // Text cells are roughly twice as tall as they are wide. Split a
        // wide bottom row to the right and a tall right column downward.
        let width = corner.rect.width
        let height = corner.rect.height
        let right = tiles.count > 1 && width > height * 2
        let length = right ? width : height
        let rows = tiles.count == 1 ? 12 : min(20, width / 2)
        let size = right ? min(56, max(32, height * 2)) : rows
        let fraction = min(0.4, max(0.2, size / length))
        let params: Object = [
            "target_pane_id": corner.id, "direction": right ? "right" : "down",
            "ratio": 1 - fraction, "focus": false, "cwd": cwd,
        ]
        guard let pane = request("pane.split", params)?["pane"] as? Object,
              let id = pane["pane_id"] as? String,
              request("pane.rename", ["pane_id": id, "label": Self.label]) != nil else { return nil }
        return id
    }

    /// Wait briefly for a newly spawned shell. Never send text into a build,
    /// editor, or another foreground process that is using the run pane.
    private func ready(_ id: String, new: Bool) -> Bool {
        for attempt in 0..<(new ? 30 : 1) {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.05) }
            guard let info = request("pane.process_info", ["pane_id": id])?["process_info"] as? Object,
                  let shell = info["shell_pid"] as? Int, shell > 0,
                  let group = info["foreground_process_group_id"] as? Int,
                  let processes = info["foreground_processes"] as? [Object],
                  processes.count == 1, let process = processes.first,
                  group == shell, process["pid"] as? Int == shell,
                  let name = process["name"] as? String,
                  ["zsh", "bash", "sh", "fish", "nu", "tcsh", "ksh", "dash"].contains(name)
            else { continue }
            return true
        }
        return false
    }

    private func directory(_ pane: Object) -> String? {
        let cwd = (pane["foreground_cwd"] as? String) ?? (pane["cwd"] as? String)
        guard let checkout, !checkout.isEmpty else { return cwd }
        // Keep directory-scoped legacy commands working inside a linked checkout.
        if let cwd, cwd.hasPrefix(checkout + "/") { return cwd }
        return checkout
    }

    func activeDirectory() -> String? {
        guard let layout = request("pane.layout")?["layout"] as? Object,
              let workspace = layout["workspace_id"] as? String,
              workspaceKey == "sim.v1.\(path).\(workspace)",
              let focused = layout["focused_pane_id"] as? String,
              let pane = request("pane.get", ["pane_id": focused])?["pane"] as? Object else { return nil }
        return directory(pane)
    }

    func run() -> String? {
        guard let layout = request("pane.layout")?["layout"] as? Object,
              let workspace = layout["workspace_id"] as? String,
              workspaceKey == "sim.v1.\(path).\(workspace)",
              let tab = layout["tab_id"] as? String,
              let focused = layout["focused_pane_id"] as? String,
              let frames = layout["panes"] as? [Object],
              let panes = request("pane.list", ["workspace_id": workspace])?["panes"] as? [Object]
        else { return "Could not identify the active Herdr workspace." }

        let tiles = frames.compactMap(Tile.init)
        let visible = panes.filter { $0["tab_id"] as? String == tab }
        guard !tiles.isEmpty, tiles.count == frames.count,
              Set(tiles.map(\.id)) == Set(visible.compactMap { $0["pane_id"] as? String }),
              let source = visible.first(where: { $0["pane_id"] as? String == focused })
        else { return "Herdr layout changed. Retry in the active tab." }

        guard let cwd = directory(source), cwd.hasPrefix("/") else { return "Missing run directory." }
        let matches = visible.filter { $0["label"] as? String == Self.label }
        guard matches.count < 2 else { return "More than one pane is named App run." }
        if layout["zoomed"] as? Bool == true,
           request("pane.zoom", ["pane_id": focused, "mode": "off"]) == nil {
            return "Could not reveal the Herdr layout."
        }
        let id: String
        if let existing = matches.first?["pane_id"] as? String {
            id = existing
        } else {
            guard let created = split(tiles, cwd: cwd) else { return "Could not create App run." }
            id = created
        }

        guard ready(id, new: matches.isEmpty) else { return "App run is busy or its shell is unavailable." }
        guard let current = request("pane.layout")?["layout"] as? Object,
              current["workspace_id"] as? String == workspace, current["tab_id"] as? String == tab,
              let pane = request("pane.get", ["pane_id": id])?["pane"] as? Object,
              pane["tab_id"] as? String == tab, pane["label"] as? String == Self.label
        else { return "Herdr switched tabs or changed the run pane." }
        // Never send a checkout path as literal terminal input. A reused shell
        // can still be in the directory that was active on the previous run.
        let binary = Self.executable.path
        guard binary.rangeOfCharacter(from: .controlCharacters) == nil else { return "Invalid app path." }
        let quoted = binary.replacingOccurrences(of: "'", with: "'\\''")
        let command = "'\(quoted)' run --from64 \(Data(cwd.utf8).base64EncodedString())"
        guard request("pane.send_input", ["pane_id": id, "text": command, "keys": ["Enter"]]) != nil
        else { return "Could not send gsim run." }
        return nil
    }
}
