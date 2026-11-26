import Foundation
import SystemConfiguration
import AnchorCore

enum ProxySettings {
    static let port: UInt16 = 48231
    private static let enabledKeys = ["HTTPEnable", "HTTPSEnable", "SOCKSEnable", "ProxyAutoConfigEnable", "ProxyAutoDiscoveryEnable"]
    private static var overrides: [String: Any] {
        ["HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": Int(port),
         "HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": Int(port)]
    }

    static func change(install: Bool, journal: inout Journal) throws {
        if !install && journal.originalProxies.isEmpty { return }
        guard let prefs = SCPreferencesCreate(nil, "Anchor" as CFString, nil), SCPreferencesLock(prefs, true) else {
            throw AnchorError("macOS network settings are busy. Try again in a moment.")
        }
        defer { SCPreferencesUnlock(prefs) }
        // On restore also look up services outside the current network location.
        let services: [SCNetworkService]
        if install {
            guard let location = SCNetworkSetCopyCurrent(prefs) else { throw AnchorError("macOS couldn’t find the current network location.") }
            services = (SCNetworkSetCopyServices(location) as? [SCNetworkService] ?? []).filter(SCNetworkServiceGetEnabled)
        } else { services = SCNetworkServiceCopyAll(prefs) as? [SCNetworkService] ?? [] }

        var count = 0
        for service in services {
            guard let id = SCNetworkServiceGetServiceID(service) as String?,
                  let proto = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies) else { continue }
            var config = SCNetworkProtocolGetConfiguration(proto) as? [String: Any] ?? [:]
            if install {
                if journal.originalProxies[id] == nil {
                    if enabledKeys.contains(where: { (config[$0] as? NSNumber)?.boolValue == true }) {
                        throw AnchorError("A network service already uses a proxy. Use Offline or a network location without another proxy.")
                    }
                    journal.originalProxies[id] = try PropertyListSerialization.data(fromPropertyList: config.filter { overrides.keys.contains($0.key) }, format: .binary, options: 0)
                }
                config.merge(overrides) { _, anchor in anchor }
            } else {
                guard let encoded = journal.originalProxies[id],
                      let original = try PropertyListSerialization.propertyList(from: encoded, format: nil) as? [String: Any] else { continue }
                for scheme in ["HTTP", "HTTPS"] {
                    guard config[scheme+"Proxy"] as? String == "127.0.0.1", config[scheme+"Port"] as? Int == Int(port) else { continue }
                    for suffix in ["Enable", "Proxy", "Port"] { config[scheme+suffix] = original[scheme+suffix] }
                }
            }
            guard SCNetworkProtocolSetConfiguration(proto, config as CFDictionary) else { throw AnchorError("Couldn’t update the system web proxy.") }
            count += 1
        }
        if install && count == 0 { throw AnchorError("No network service supports automatic filtering in this network location.") }
        // Save the originals before any network setting becomes visible to other apps.
        if install { try journal.save() }
        guard SCPreferencesCommitChanges(prefs), SCPreferencesApplyChanges(prefs) else { throw AnchorError("macOS couldn’t apply the web proxy settings.") }
        if !install { journal.originalProxies.removeAll(); try journal.save() }
    }
}
