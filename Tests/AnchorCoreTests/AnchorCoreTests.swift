import XCTest
import Darwin
@testable import AnchorCore

final class AnchorCoreTests: XCTestCase {
    func testReviewWorkspaceBreaksInheritanceButNotIndependentWorkerRules() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let contents = folder.appendingPathComponent("Review.app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier":"app.fixture.review", "CFBundleExecutable":"Review", "CFBundlePackageType":"APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        func row(_ pid: Int32, _ parent: Int32, _ path: String) -> ProcessRecord {
            var info = proc_bsdinfo(); info.pbi_pid = UInt32(pid)
            return ProcessRecord(identity: ProcessIdentity(info), parent: parent, path: path, isStopped: false)
        }
        let rows = [row(91,1,"/bin/blocked"), row(92,91,contents.path + "/MacOS/Review"), row(93,92,"/bin/git"), row(94,92,contents.path + "/Resources/codex"), row(95,94,contents.path + "/Resources/worker")]
        var p = Policy(); p.commands = ["blocked", "codex"]; p.apps = [AppRule("Review", "app.fixture.review")]; p.reviewApp = p.apps[0]
        XCTAssertEqual(Set(ProcessRules(p).pending(rows, owned: []).map(\.pid)), [91,94,95])
    }
    func testPolicyOnlyAcceptsDomainsAndExecutableNames() throws {
        try Policy().validate()
        for domain in ["https://example.com", "../tmp/a", "-api.example.com", "api..example.com", "x\ny.com", ""] {
            XCTAssertFalse(Policy.validDomain(domain), domain)
        }
        XCTAssertTrue(Policy.validDomain("my-model.eu.example.com"))
        for name in ["-e", "/bin/node", "node script", "", ".."] { XCTAssertFalse(Policy.validCommand(name)) }
        XCTAssertTrue(Policy.validCommand("my-tool"))
    }

    func testMatchesInterpreterScriptsWithoutMatchingShellText() {
        let rules = ProcessRules(Policy())
        XCTAssertTrue(rules.matchesCommand(path: "/bin/node", arguments: { ["node", "/tools/@google/gemini-cli/dist/index.js"] }))
        XCTAssertTrue(rules.matchesCommand(path: "/Users/test/.local/share/claude/versions/2.1", arguments: { [] }))
        XCTAssertFalse(rules.matchesCommand(path: "/bin/zsh", arguments: { ["zsh", "-c", "echo codex"] }))
        XCTAssertFalse(rules.matchesCommand(path: "/bin/node", arguments: { ["node","server.js","/tools/@google/gemini-cli/a"] }))
        XCTAssertFalse(rules.matchesCommand(path: "/usr/bin/git", arguments: { ["git","show","claude"] }))
    }

    func testSuspendsAndRestoresOnlyTheMatchingProcessTree() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = "AnchorFixture-" + UUID().uuidString
        let shell = folder.appendingPathComponent(name)
        try "/bin/sleep 30 & wait\n".write(to: shell, atomically: true, encoding: .utf8)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash"); task.arguments = [shell.path]
        try task.run()
        var children: [ProcessRecord] = []
        defer {
            for child in children { try? child.identity.signal(SIGCONT, uid: getuid()); try? child.identity.signal(SIGTERM, uid: getuid()) }
            if task.isRunning { kill(task.processIdentifier, SIGCONT); task.terminate() }
            task.waitUntilExit()
        }
        let until = Date().addingTimeInterval(4)
        repeat {
            children = ProcessRecord.snapshot(uid: getuid()).filter { $0.parent == task.processIdentifier }
            if children.isEmpty { usleep(25_000) }
        } while children.isEmpty && Date() < until
        let child = try XCTUnwrap(children.first)
        var policy = Policy(); policy.apps = []; policy.commands = [name]
        let rules = ProcessRules(policy)
        let pending = rules.pending(ProcessRecord.snapshot(uid: getuid()), owned: [])
        XCTAssertEqual(Set(pending.map(\.pid)), [task.processIdentifier, child.identity.pid])
        for item in pending { try item.signal(SIGSTOP, uid: getuid()) }
        usleep(80_000)
        let stopped = ProcessRecord.snapshot(uid: getuid())
        XCTAssertTrue(stopped.filter { pending.contains($0.identity) }.allSatisfy(\.isStopped))
        XCTAssertTrue(rules.pending(stopped, owned: []).isEmpty, "A pre-stopped tool must stay out of the restore journal")
        let persisted = try JSONDecoder().decode(Set<ProcessIdentity>.self, from: JSONEncoder().encode(pending))
        for item in persisted { try item.signal(SIGCONT, uid: getuid()) }
        usleep(80_000)
        XCTAssertEqual(Set(ProcessRecord.snapshot(uid: getuid()).filter { persisted.contains($0.identity) && !$0.isStopped }.map(\.identity)), pending)
    }

    func testEarlyExitGauntletCoversAllThemesAndPasteDetection() throws {
        let now = Date()
        var aiPolicy = Policy(); aiPolicy.blockAI = true; aiPolicy.blockedSocial = []
        let aiGauntlet = EarlyExitGauntlet.make(for: Session(uid: 501, ends: now.addingTimeInterval(15 * 60), policy: aiPolicy), now: now, seed: 42)
        XCTAssertEqual(aiGauntlet.theme, .nonAI)
        XCTAssertEqual(aiGauntlet.excuses.count, 5)
        XCTAssertEqual(aiGauntlet.mathChallenges.count, 3)
        XCTAssertTrue(aiGauntlet.confession.contains("15 minutes"))

        var socialPolicy = Policy(); socialPolicy.blockAI = false; socialPolicy.blockedSocial = ["X / Twitter", "Instagram"]
        let socialGauntlet = EarlyExitGauntlet.make(for: Session(uid: 501, ends: now.addingTimeInterval(30 * 60), policy: socialPolicy), now: now, seed: 42)
        XCTAssertEqual(socialGauntlet.theme, .social)
        XCTAssertTrue(socialGauntlet.openingRoast.contains("X / Twitter"))
        XCTAssertEqual(socialGauntlet.waitSeconds, 10)
        XCTAssertEqual(socialGauntlet.holdSeconds, 5.0)

        var bothPolicy = Policy(); bothPolicy.blockAI = true; bothPolicy.blockedSocial = ["X / Twitter"]
        let bothGauntlet = EarlyExitGauntlet.make(for: Session(uid: 501, ends: now.addingTimeInterval(20 * 60), policy: bothPolicy), now: now, seed: 42)
        XCTAssertEqual(bothGauntlet.theme, .both)

        XCTAssertFalse(EarlyExitGauntlet.detectPaste(previous: "I a", updated: "I am"))
        XCTAssertTrue(EarlyExitGauntlet.detectPaste(previous: "", updated: aiGauntlet.confession))
        XCTAssertTrue(EarlyExitGauntlet.confessionMatches(aiGauntlet.confession, target: aiGauntlet.confession))
        XCTAssertFalse(EarlyExitGauntlet.confessionMatches(aiGauntlet.confession + " ", target: aiGauntlet.confession))
    }

}
