import Foundation
import Darwin

public struct ProcessIdentity: Codable, Hashable {
    public let pid: pid_t
    let seconds: UInt64
    let microseconds: UInt64
    init(_ info: proc_bsdinfo) {
        pid = pid_t(info.pbi_pid); seconds = info.pbi_start_tvsec; microseconds = info.pbi_start_tvusec
    }
    public static func stopped(_ pid: pid_t) -> Self? {
        guard let info = processInfo(pid), info.pbi_uid == getuid(), info.pbi_status == SSTOP else { return nil }
        return Self(info)
    }
    public func signal(_ value: Int32, uid: uid_t) throws {
        guard let info = processInfo(pid), info.pbi_uid == uid, self == ProcessIdentity(info) else { return }
        if kill(pid, value) != 0 && errno != ESRCH {
            throw AnchorError("Couldn’t change the state of process \(pid): \(String(cString: strerror(errno))).")
        }
    }
}

private func processInfo(_ pid: pid_t) -> proc_bsdinfo? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout.size(ofValue: info))
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    return info
}

public struct ProcessRecord {
    public let identity: ProcessIdentity
    let parent: pid_t
    let path: String
    let isStopped: Bool
    public static func snapshot(uid: uid_t) -> [ProcessRecord] {
        let capacity = max(256, Int(proc_listallpids(nil, 0)) + 256)
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: 4096)
        return pids.prefix(Int(count)).compactMap { pid in
            guard pid > 1, let info = processInfo(pid), info.pbi_uid == uid,
                  proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
            return ProcessRecord(identity: ProcessIdentity(info), parent: pid_t(info.pbi_ppid),
                                 path: String(cString: buffer), isStopped: info.pbi_status == SSTOP)
        }
    }
}

public final class ProcessRules {
    private let apps: [AppRule], review: AppRule?, commands: Set<String>
    private enum Disposition { case pause, review, other }
    private var appMatches: [String: Disposition] = [:]
    public init(_ policy: Policy) {
        apps = policy.apps; review = policy.reviewApp; commands = Set(policy.commands)
    }
    private func appDisposition(_ path: String) -> Disposition {
        guard let end = path.range(of: ".app/Contents/") else { return .other }
        let root = String(path[..<end.lowerBound]) + ".app"
        if let cached = appMatches[root] { return cached }
        let id = Bundle(url: URL(fileURLWithPath: root))?.bundleIdentifier ?? ""
        let match: Disposition = review?.matches(id) == true ? .review : (apps.contains { $0.matches(id) } ? .pause : .other)
        appMatches[root] = match
        return match
    }
    // Read argv only. Shell command strings and environment variables are never used as rules.
    private func arguments(_ pid: pid_t) -> [String] {
        var key = [CTL_KERN, KERN_PROCARGS2, pid], length = 0
        guard sysctl(&key, 3, nil, &length, nil, 0) == 0, length > 4 else { return [] }
        var data = [UInt8](repeating: 0, count: length)
        guard sysctl(&key, 3, &data, &length, nil, 0) == 0, length > 4 else { return [] }
        let argc = data.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0, let end = data[4..<length].firstIndex(of: 0) else { return [] }
        var start = end
        while start < length && data[start] == 0 { start += 1 }
        var args: [String] = []
        while args.count < min(8, Int(argc)), start < length, let next = data[start..<length].firstIndex(of: 0) {
            args.append(String(decoding: data[start..<next], as: UTF8.self)); start = next + 1
        }
        return args
    }

    func matchesCommand(path: String, arguments: () -> [String]) -> Bool {
        let name = URL(fileURLWithPath: path).lastPathComponent
        if commands.contains(name) { return true }
        if commands.contains("claude") && path.contains("/.local/share/claude/versions/") { return true }
        let runtimes = ["node", "bun", "deno", "python", "python3", "ruby", "bash", "sh", "zsh"]
        guard runtimes.contains(name) || name.hasPrefix("python3.") else { return false }
        let argv = arguments()
        // Skip common interpreter flags, never search expressions or arguments passed to a script.
        var args = argv.dropFirst()
        let flags = ["--no-warnings", "--enable-source-maps", "--experimental-strip-types", "-u", "-B"]
        while let flag = args.first, flags.contains(flag) || flag.hasPrefix("--max-old-space-size=") { args = args.dropFirst() }
        if name.hasPrefix("python"), args.first == "-m", let module = args.dropFirst().first {
            return commands.contains(module)
        }
        guard let script = args.first, !script.hasPrefix("-") else { return false }
        let url = URL(fileURLWithPath: script)
        if commands.contains(url.lastPathComponent) { return true }
        if ["js","cjs","mjs","ts","py","sh","rb"].contains(url.pathExtension),
           commands.contains(url.deletingPathExtension().lastPathComponent) { return true }
        let packageRules = ["gemini": "/@google/gemini-cli/", "claude": "/@anthropic-ai/claude-code/",
                            "codex": "/@openai/codex/", "copilot": "/@github/copilot/",
                            "opencode": "/opencode-ai/"]
        return packageRules.contains { commands.contains($0.key) && script.contains($0.value) }
    }

    public func pending(_ records: [ProcessRecord], owned: Set<ProcessIdentity>) -> Set<ProcessIdentity> {
        var children: [pid_t: [ProcessRecord]] = [:], queue: [ProcessRecord] = []
        var reviewMembers = Set<pid_t>(), selectedWorkers = Set<pid_t>()
        for row in records {
            children[row.parent, default: []].append(row)
            let disposition = appDisposition(row.path)
            // A review app starts a new tree even when launched from a blocked tool. Still match
            // explicitly selected CLI workers inside its bundle and among its descendants.
            let command = matchesCommand(path: row.path, arguments: { arguments(row.identity.pid) })
            if disposition == .review {
                reviewMembers.insert(row.identity.pid)
                if command { selectedWorkers.insert(row.identity.pid) }
            }
            if owned.contains(row.identity) || disposition == .pause || command {
                queue.append(row)
            }
        }
        let reviewRoots = Set(records.lazy.filter { reviewMembers.contains($0.identity.pid) && !reviewMembers.contains($0.parent) && !selectedWorkers.contains($0.identity.pid) }.map { $0.identity.pid })
        var seen = Set<pid_t>(), pending = Set<ProcessIdentity>()
        while let row = queue.popLast() {
            guard seen.insert(row.identity.pid).inserted, !reviewRoots.contains(row.identity.pid) else { continue }
            let name = URL(fileURLWithPath: row.path).lastPathComponent
            if name == "Anchor" || name == "AnchorGuard" || name == "AnchorNotice" { continue }
            if !row.isStopped { pending.insert(row.identity) }
            queue.append(contentsOf: children[row.identity.pid] ?? [])
        }
        return pending
    }
}
