import Foundation
import AnchorCore

// Direct connections from the owner's sockets are denied regardless of executable, TLS,
// API format or proxy settings. The guard's own approved upstreams use a different UID.
enum EgressCheck {
    private static let families = [("inet", "4", "192.0.2.1"), ("inet6", "6", "2001:db8::1")]
    static func rules(uid: uid_t) -> String {
        families.flatMap { family, n, _ in ["tcp", "udp"].map {
            "block return out quick on ! lo0 \(family) proto \($0) all user = \(uid) label \"anchor-\($0)\(n)\""
        } }.joined(separator: "\n")
    }

    // Confirm that the installed rules actually match owner traffic. A network timeout
    // alone (or a failed DNS lookup) doesn't prove anything. Reserved numeric targets
    // avoid third-party API calls; only probe families with a non-loopback route.
    static func verify(uid: uid_t, anchor: String) throws {
        func counters() throws -> [String: UInt64] {
            let output = try command("/sbin/pfctl", ["-a", anchor, "-s", "labels"])
            var result: [String: UInt64] = [:]
            for line in output.split(separator: "\n") {
                let fields = line.split(whereSeparator: \.isWhitespace)
                if fields.count >= 8, fields[0].hasPrefix("anchor-"), let packets = UInt64(fields[2]) { result[String(fields[0]), default: 0] += packets }
            }
            return result
        }
        let installed = try counters()
        for (family, n, address) in families {
            let route = try? command("/sbin/route", ["-n", "get", "-" + family, address])
            let iface = route?.split(separator: "\n").compactMap { line -> Substring? in
                let fields = line.split(whereSeparator: \.isWhitespace); return fields.count == 2 && fields[0] == "interface:" ? fields[1] : nil
            }.first
            for transport in ["tcp", "udp"] {
                let label = "anchor-" + transport + n
                guard installed[label] != nil else { throw AnchorError("The direct network block didn’t load. Anchor couldn’t start the session.") }
                guard let iface, iface != "lo0" else { continue }
                let before = try counters()[label] ?? 0
                let tcp = transport == "tcp"
                let args = ["-n", "-H", "-u", "#\(uid)", "--", "/usr/bin/nc", "-" + n, "-n", "-w", "1"] + (tcp ? ["-G", "1", "-z"] : ["-u"]) + [address, "443"]
                let succeeded = (try? command("/usr/bin/sudo", args, input: tcp ? Data() : Data([0]))) != nil
                guard !(tcp && succeeded), let after = try counters()[label], after > before else {
                    throw AnchorError("Couldn’t verify the IPv\(n) \(transport.uppercased()) block. Anchor stopped the session and will restore your network settings.")
                }
            }
        }
    }
}
