import Foundation
import Darwin

public struct NetworkCounts: Codable, Equatable {
    public var checked = 0
    public var blocked = 0
    public var unavailable = false
    public init() {}
}

public final class GateStats: @unchecked Sendable {
    private let lock = NSLock()
    private var value: NetworkCounts
    public init(_ initial: NetworkCounts = .init()) { value = initial }
    public func snapshot() -> NetworkCounts { lock.withLock { value } }
    func record(checked: Bool, allowed: Bool, unavailable: Bool? = nil) {
        lock.withLock {
            if checked { value.checked += 1 }
            if !allowed { value.blocked += 1 }
            if let unavailable { value.unavailable = unavailable }
        }
    }
}

public actor DomainGate {
    public typealias Classify = @Sendable (String) async throws -> ReviewResult
    private let domains: Set<String>, aiEnabled: Bool, classify: Classify, stats: GateStats
    private var cache: [String: (allow: Bool, expires: Date)] = [:]
    private var pending: [String: Task<(Bool, Bool), Never>] = [:]
    private var outageUntil = Date.distantPast
    // These non-inference Microsoft hosts are needed to refresh the signed-in user's Azure credentials.
    static let identityHosts: Set<String> = ["login.microsoftonline.com", "management.azure.com", "login.windows.net"]
    public init(policy: Policy, stats: GateStats = GateStats(), classify: @escaping Classify) {
        self.domains = Set(policy.domains); self.aiEnabled = policy.aiEnabled; self.classify = classify; self.stats = stats
    }
    public func allows(_ raw: String) async -> Bool {
        let host = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        var ip = in_addr()
        guard Policy.validDomain(host), inet_aton(host, &ip) == 0 else { stats.record(checked: false, allowed: false); return false }
        let labels = host.split(separator: ".")
        if aiEnabled && Catalog.matchesRegionalService(labels) { stats.record(checked: false, allowed: false); return false }
        var parts = labels[...]
        while parts.count >= 2 {
            if domains.contains(parts.joined(separator: ".")) { stats.record(checked: false, allowed: false); return false }
            parts = parts.dropFirst()
        }
        if !aiEnabled { stats.record(checked: false, allowed: true); return true }
        if Self.identityHosts.contains(host) || Catalog.googleSearchHosts.contains(host) { return true }
        if let saved = cache[host], saved.expires > Date() {
            stats.record(checked: false, allowed: saved.allow); return saved.allow
        }
        if let task = pending[host] {
            let (allow, _) = await task.value; stats.record(checked: false, allowed: allow); return allow
        }
        guard Date() >= outageUntil else { stats.record(checked: false, allowed: false); return false }
        let task = Task { [classify] in
            do { let result = try await classify(host); return (result.choice == "ordinary" && result.confidence >= 0.80, false) }
            catch { return (false, true) }
        }
        pending[host] = task
        let (allow, failed) = await task.value
        pending[host] = nil
        if failed { outageUntil = Date().addingTimeInterval(12) }
        cache[host] = (allow, failed ? outageUntil : .distantFuture)
        stats.record(checked: true, allowed: allow, unavailable: failed)
        return allow
    }
}
