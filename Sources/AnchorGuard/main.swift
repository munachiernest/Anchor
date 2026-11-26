import AnchorCore
import Darwin
import Foundation

private let fm = FileManager.default
private let label = "app.anchor.focus.guard"
private let binary = Files.folder.appendingPathComponent("AnchorGuard")
private let plist = URL(fileURLWithPath: "/Library/LaunchDaemons/\(label).plist")

private func install(_ args: [String]) throws {
    guard (5...6).contains(args.count), let uid = uid_t(args[2]), uid >= 500, getpwuid(uid) != nil,
          let minutes = Int(args[3]), (1...1440).contains(minutes),
          let data = Data(base64Encoded: args[4]), data.count < 200_000 else {
        throw AnchorError("Choose a duration between 1 and 1,440 minutes.")
    }
    let policy = try JSONDecoder().decode(Policy.self, from: data)
    try policy.validate()
    guard (policy.moderated == true) == (args.count == 6) else { throw AnchorError("Missing Negotiate session details.") }
    let setup = try args.count == 6 ? ModerationSetup.readPrivate(URL(fileURLWithPath: args[5]), owner: uid) : nil
    try fm.createDirectory(at: Files.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
    var info = stat()
    guard lstat(Files.folder.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == 0,
          info.st_mode & 0o022 == 0 else { throw AnchorError("The system Anchor folder must be owned by root and writable only by root.") }
    try fm.createDirectory(at: Journal.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let lock = open(Files.folder.appendingPathComponent("start.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW, 0o600)
    guard lock >= 0 else { throw AnchorError("Couldn’t reserve this session.") }
    defer { close(lock) }
    guard flock(lock, LOCK_EX | LOCK_NB) == 0, !fm.fileExists(atPath: Files.session.path) else {
        throw AnchorError("A focus session is already running or restoring access.")
    }
    let source = URL(fileURLWithPath: args[0]).standardizedFileURL
    if source != binary {
        try Data(contentsOf: source).write(to: binary, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
    }
    let job: [String: Any] = [
        "Label": label, "ProgramArguments": [binary.path, "run"],
        "KeepAlive": ["PathState": [Files.session.path: true]], "ThrottleInterval": 3,
        "ProcessType": "Interactive"
    ]
    try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0).write(to: plist, options: .atomic)
    if (try? command("/bin/launchctl", ["print", "system/" + label])) == nil {
        _ = try command("/bin/launchctl", ["bootstrap", "system", plist.path])
    }
    if fm.fileExists(atPath: Journal.file.path) { throw AnchorError("The previous session still needs recovery.") }
    let session = Session(uid: uid, ends: Date().addingTimeInterval(TimeInterval(minutes * 60)), policy: policy)
    try Files.save(GuardStatus(session, .preparing), Files.status)
    try TestOverride.prepare(session)
    do {
        if session.requiresNotice == true { try NoticeLease(session).prepare(owner: uid) }
        if let setup {
            try setup.write(to: Journal.moderator(session))
            try setup.write(to: ModerationSetup.ownerFile(session), owner: uid)
        }
        try Files.save(session, Files.session)
    } catch {
        NoticeLease(session).remove()
        unlink(Journal.moderator(session).path); unlink(ModerationSetup.ownerFile(session).path)
        TestOverride.remove(session); throw error
    }
}

private func run() throws {
    guard fm.fileExists(atPath: Files.session.path) else { return }
    let session = try Files.read(Session.self, Files.session)
    var journal = fm.fileExists(atPath: Journal.file.path) ? try Files.read(Journal.self, Journal.file) : Journal()
    let boot = try command("/usr/sbin/sysctl", ["-n", "kern.bootsessionuuid"])
    if journal.boot != boot {
        journal.pfToken = nil
        journal.paused.removeAll()
        journal.boot = boot; try journal.save()
    }
    let network = NetworkBlock(session), rules = ProcessRules(session.policy)
    let lease = NoticeLease(session)
    func focusing() -> Bool { Date() < session.ends && !TestOverride.requested(session) }
    if !journal.restoring && focusing() {
        do {
            if session.requiresNotice == true {
                let deadline = ProcessInfo.processInfo.systemUptime + 8
                while focusing() && !lease.ready {
                    guard ProcessInfo.processInfo.systemUptime < deadline else { throw AnchorError("App pause notices didn’t start. Quit and reopen Anchor, then start a new session.") }
                    Thread.sleep(forTimeInterval: 0.1)
                }
            }
            if focusing() { try network.activate(&journal) }
            var lastStatus: GuardStatus?, nextScan = Date.distantPast
            while focusing() {
                if Date() >= nextScan {
                    if session.requiresNotice == true && !lease.ready { throw AnchorError("App pause notices closed. Anchor ended the session to restore access.") }
                    let rows = ProcessRecord.snapshot(uid: session.uid)
                    let pending = rules.pending(rows, owned: journal.paused)
                    if !pending.isEmpty {
                        journal.paused.formUnion(pending); try journal.save()
                        for item in pending { try item.signal(SIGSTOP, uid: session.uid) }
                    }
                    let paused = Set(rows.lazy.map(\.identity).filter { journal.paused.contains($0) })
                    let status = GuardStatus(session, .active, paused.count, network: session.policy.mode == .providers ? network.stats.snapshot() : nil, pausedProcesses: paused)
                    if lastStatus != status {
                        try Files.save(status, Files.status); lastStatus = status
                    }
                    nextScan = Date().addingTimeInterval(0.4)
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
        } catch { journal.failure = error.localizedDescription }
    }
    journal.restoring = true; try journal.save()
    let previous = try? Files.read(GuardStatus.self, Files.status)
    let count = max(journal.paused.count, previous?.id == session.id ? previous?.count ?? 0 : 0)
    let totals = session.policy.mode == .providers ? network.stats.snapshot() : nil
    try Files.save(GuardStatus(session, .restoring, count, journal.failure, network: totals), Files.status)
    // Give resumed tools their normal network first, and still resume them if a preference needs a retry.
    var networkError: Error?
    do { try network.release(&journal) } catch { networkError = error }
    var resumeError: Error?
    for item in journal.paused {
        do { try item.signal(SIGCONT, uid: session.uid); journal.paused.remove(item) }
        catch { resumeError = error }
    }
    try journal.save()
    if let networkError { throw networkError }
    if let resumeError { throw resumeError }
    try Files.save(GuardStatus(session, journal.failure == nil ? .finished : .failed, count, journal.failure, network: totals), Files.status)
    try fm.removeItem(at: Journal.file)
    unlink(Journal.moderator(session).path); unlink(ModerationSetup.ownerFile(session).path)
    try fm.removeItem(at: Files.session)
    lease.remove()
    TestOverride.remove(session)
}

do {
    if CommandLine.arguments.dropFirst().first == "override" {
        guard CommandLine.arguments.count == 3 else { throw AnchorError("Usage: AnchorGuard override CODE") }
        guard fm.fileExists(atPath: Files.session.path) else { print("No active session."); exit(0) }
        let session = try Files.read(Session.self, Files.session)
        try TestOverride.request(CommandLine.arguments[2], for: session)
        print("Override accepted. Anchor will restore access now.")
        exit(0)
    }
    guard geteuid() == 0 else { throw AnchorError("Starting a session requires macOS administrator approval.") }
    umask(0o022)
    switch CommandLine.arguments.dropFirst().first {
    case "start": try install(CommandLine.arguments)
    case "run": try run()
    default: throw AnchorError("Start a session from Anchor.")
    }
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1)
}
