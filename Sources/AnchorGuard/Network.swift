import AnchorCore
import Darwin
import Foundation

private let anchor = "com.apple/000.anchor.focus"
private let pf = "/sbin/pfctl"

struct Journal: Codable {
    var paused = Set<ProcessIdentity>()
    var pfToken: String?
    var boot: String?
    var originalProxies: [String: Data] = [:]
    var restoring = false
    var failure: String?
    static let folder = Files.folder.appendingPathComponent("Private", isDirectory: true)
    static let file = folder.appendingPathComponent("recovery.json")
    static func moderator(_ session: Session) -> URL { folder.appendingPathComponent("moderator-" + session.id.uuidString) }
    func save() throws { try Files.save(self, Self.file) }
}

private func interfaceAddresses() throws -> Set<String> {
    var first: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&first) == 0 else { throw AnchorError("Couldn’t read the active network interfaces.") }
    defer { freeifaddrs(first) }
    var addresses = Set<String>(), item = first
    while let current = item {
        let iface = current.pointee
        item = iface.ifa_next
        guard iface.ifa_flags & UInt32(IFF_LOOPBACK) == 0, let sa = iface.ifa_addr,
              [AF_INET, AF_INET6].contains(Int32(sa.pointee.sa_family)) else { continue }
        var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 {
            addresses.insert(String(cString: name).components(separatedBy: "%")[0])
        }
    }
    return addresses
}

private func clearConnections(to address: String, bothDirections: Bool) throws {
    let any = address.contains(":") ? "::/0" : "0.0.0.0/0"
    _ = try command(pf, ["-k", any, "-k", address])
    if bothDirections { _ = try command(pf, ["-k", address]) }
}

final class NetworkBlock {
    let session: Session
    let stats: GateStats
    private var proxy: WebProxy?
    private let ruleFile = Files.folder.appendingPathComponent("network.conf")
    init(_ session: Session) {
        self.session = session
        let old = try? Files.read(GuardStatus.self, Files.status)
        stats = GateStats(old?.id == session.id ? old?.network ?? NetworkCounts() : NetworkCounts())
    }

    func activate(_ journal: inout Journal) throws {
        let main = try command(pf, ["-sr"]).split(separator: "\n")
        guard main.last?.contains("anchor \"com.apple/*\"") == true,
              !main.contains(where: { $0.hasPrefix("pass ") && $0.contains(" quick ") }) else {
            throw AnchorError("Your Mac uses a custom firewall configuration. Anchor couldn’t attach its rules.")
        }

        if session.policy.mode == .providers {
            let client = Foundry(owner: session.uid, localProxy: ProxySettings.port)
            let gate = DomainGate(policy: session.policy, stats: stats) { try await client.classify(host: $0) }
            var moderator: TaskModerator?
            if session.policy.moderated == true {
                let setup = try ModerationSetup.readPrivate(Journal.moderator(session), owner: 0)
                let session = self.session
                moderator = TaskModerator(setup: setup, foundry: client, userBlocks: session.policy.extraDomains) { Date() < session.ends && !TestOverride.requested(session) }
            }
            proxy = try WebProxy(gate: gate, port: ProxySettings.port, ends: session.ends, moderator: moderator)
        }
        if journal.pfToken == nil {
            let enabled = try command(pf, ["-E"])
            guard let line = enabled.components(separatedBy: "\n").last(where: { $0.contains("Token") }),
                  let token = line.split(whereSeparator: { !$0.isNumber }).last else {
                throw AnchorError("macOS didn’t return a firewall reference.")
            }
            journal.pfToken = String(token); try journal.save()
        }
        let rule = session.policy.mode == .offline ? "block drop quick on ! lo0 all" :
            EgressCheck.rules(uid: session.uid)
        try (rule + "\n").write(to: ruleFile, atomically: true, encoding: .utf8)
        _ = try command(pf, ["-a", anchor, "-f", ruleFile.path])
        for address in try interfaceAddresses() { try clearConnections(to: address, bothDirections: true) }
        if session.policy.mode == .providers {
            try EgressCheck.verify(uid: session.uid, anchor: anchor)
            try ProxySettings.change(install: true, journal: &journal)
        }
    }

    func release(_ journal: inout Journal) throws {
        var proxyError: Error?
        do { try ProxySettings.change(install: false, journal: &journal) }
        catch { proxyError = error }
        if let token = journal.pfToken {
            _ = try command(pf, ["-a", anchor, "-F", "all"])
            _ = try command(pf, ["-X", token])
            journal.pfToken = nil; try journal.save()
        }
        proxy?.stop(); proxy = nil
        if let proxyError { throw proxyError }
    }
}
