import Foundation
import Darwin

struct ResourceReport: Sendable {
    struct Usage: Sendable, Equatable {
        var tenths = 0
        var megabytes = 0
        var count = 0

        static func + (lhs: Self, rhs: Self) -> Self {
            Self(tenths: lhs.tenths + rhs.tenths, megabytes: lhs.megabytes + rhs.megabytes,
                 count: lhs.count + rhs.count)
        }

        var gigabytes: String { String(format: "%.3f", Double(megabytes) / 1000) }
        var cpu: String { "\(tenths / 10).\(tenths % 10)%" }
    }

    struct Row: Sendable {
        let id: String
        let number: Int
        let title: String
        let focused: Bool
        var usage = Usage()
    }

    let rows: [Row]
    let warmingUp: Bool
    let partial: Bool
    // Add displayed units so rounding never causes a discrepancy.
    var total: Usage { rows.reduce(Usage()) { $0 + $1.usage } }
}

/// The Herdr server owns PTYs, so its shells usually aren't children of Ghostty.
/// Seed both trees and let the nearest pane root override Shared.
actor ResourceSampler {
    static let shared = ResourceSampler()
    static let common = "_shared"

    struct Sample {
        let birth: UInt64
        let cpu: UInt64
        let bytes: UInt64
    }

    private var previous: [pid_t: Sample] = [:]
    private var owners: [pid_t: String] = [:]
    private var timestamp: UInt64 = 0
    private var last: ResourceReport?
    private var session: String?
    private var lastRead = Date.distantPast

    private static func parents() -> [pid_t: pid_t]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(getuid())]
        var bytes = 0
        let stride = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, nil, &bytes, nil, 0) == 0 else { return nil }
        var entries = [kinfo_proc](repeating: kinfo_proc(), count: bytes / stride + 64)
        bytes = entries.count * stride
        guard sysctl(&mib, 4, &entries, &bytes, nil, 0) == 0 else { return nil }
        var result: [pid_t: pid_t] = [:]
        for entry in entries.prefix(bytes / stride) {
            result[entry.kp_proc.p_pid] = entry.kp_eproc.e_ppid
        }
        return result
    }

    private static func sample(_ pid: pid_t) -> Sample? {
        var info = rusage_info_v2()
        let code = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        guard code == 0 else { return nil }
        return Sample(birth: info.ri_proc_start_abstime, cpu: info.ri_user_time + info.ri_system_time,
                      bytes: info.ri_phys_footprint)
    }

    static func group(parents: [pid_t: pid_t], roots: [pid_t: String]) -> [pid_t: String] {
        var children: [pid_t: [pid_t]] = [:]
        for (pid, parent) in parents { children[parent, default: []].append(pid) }
        var assigned = roots
        var queue = Array(roots.keys)
        while let parent = queue.popLast() {
            for pid in children[parent] ?? [] where assigned[pid] == nil {
                assigned[pid] = assigned[parent]
                queue.append(pid)
            }
        }
        return assigned
    }

    func read(path: String) -> ResourceReport? {
        if session != path {
            session = path
            previous.removeAll()
            owners.removeAll()
            timestamp = 0
            last = nil
        } else if (0..<1).contains(Date().timeIntervalSince(lastRead)) {
            return last
        } else if Date().timeIntervalSince(lastRead) > 8 {
            // Resume with a fresh baseline after the window was hidden.
            timestamp = 0
            previous.removeAll()
        }
        guard let data = GSWorkspace.resourceSnapshot(at: path),
              let spaces = data["workspaces"] as? [[String: Any]],
              let pids = data["owners"] as? [NSNumber: String],
              let parents = Self.parents() else { return nil }
        var rows = spaces.compactMap { space -> ResourceReport.Row? in
            guard let id = space["id"] as? String, let number = space["number"] as? Int,
                  let title = space["title"] as? String else { return nil }
            return .init(id: id, number: number, title: title, focused: space["focused"] as? Bool == true)
        }
        guard rows.count == spaces.count else { return nil }
        rows.append(.init(id: Self.common, number: 0, title: "Shared", focused: false))
        var roots: [pid_t: String] = [getpid(): Self.common]
        let server = (data["server"] as? NSNumber)?.int32Value ?? 0
        if server > 1 { roots[server] = Self.common }
        for (pid, id) in pids where pid.int32Value > 1 { roots[pid.int32Value] = id }

        // Retain background jobs reparented to launchd after we observed them.
        // Match birth time too, because PID numbers are reused.
        let live = Set(rows.map(\.id))
        for (pid, owner) in owners where parents[pid] == 1 && roots[pid] == nil && live.contains(owner) {
            if let old = previous[pid], old.birth == Self.sample(pid)?.birth { roots[pid] = owner }
        }
        owners = Self.group(parents: parents, roots: roots)
        let now = mach_absolute_time()
        var samples: [pid_t: Sample] = [:]
        var ticks: [String: UInt64] = [:]
        var bytes: [String: UInt64] = [:]
        var counts: [String: Int] = [:]
        var partial = data["partial"] as? Bool == true
        for (pid, owner) in owners {
            guard let current = Self.sample(pid) else {
                if roots[pid] != nil || errno != ESRCH { partial = true }
                continue
            }
            samples[pid] = current
            counts[owner, default: 0] += 1
            bytes[owner, default: 0] += current.bytes
            if let old = previous[pid], old.birth == current.birth, current.cpu >= old.cpu {
                ticks[owner, default: 0] += current.cpu - old.cpu
            } else if current.birth >= timestamp && timestamp > 0 {
                ticks[owner, default: 0] += current.cpu
            }
        }
        let elapsed = Double(max(1, now - timestamp))
        for index in rows.indices {
            let id = rows[index].id
            rows[index].usage = .init(tenths: Int((Double(ticks[id] ?? 0) * 1000 / elapsed).rounded()),
                                      megabytes: Int((Double(bytes[id] ?? 0) / 1_000_000).rounded()),
                                      count: counts[id] ?? 0)
        }
        last = ResourceReport(rows: rows, warmingUp: timestamp == 0, partial: partial)
        timestamp = now
        previous = samples
        lastRead = Date()
        return last
    }
}
