import Foundation

public enum NetworkMode: String, Codable, CaseIterable {
    case providers, offline
    public var title: String { self == .providers ? "Automatic filtering" : "Offline" }
}

public struct AppRule: Codable, Hashable, Identifiable {
    public var id: String { bundleID }
    public let name: String
    public let bundleID: String
    public init(_ name: String, _ bundleID: String) {
        self.name = name
        self.bundleID = bundleID
    }
    public func matches(_ id: String) -> Bool {
        id == bundleID || (bundleID == "com.t3tools.t3code" && id.hasPrefix("com.t3tools.t3code.dev."))
    }
}

public struct Policy: Codable, Equatable {
    public var mode: NetworkMode = .providers
    public var apps = Catalog.apps
    public var commands = Catalog.commands
    public var extraDomains: [String] = []
    public var reviewApp: AppRule?
    public var moderated: Bool?
    public var blockAI: Bool?
    public var blockedSocial: [String]?
    public init() {}
    public var aiEnabled: Bool { blockAI ?? true }
    public var socialEnabled: [String] { blockedSocial ?? [] }
    public var domains: [String] {
        let ai = aiEnabled ? Catalog.providers.flatMap(\.domains) : []
        let social = Catalog.socialProviders.filter { socialEnabled.contains($0.name) }.flatMap(\.domains)
        return Array(Set(ai + social + extraDomains)).sorted()
    }
    public func validate() throws {
        if moderated == true && mode != .providers { throw AnchorError("Negotiate needs Automatic filtering.") }
        if moderated == true && !aiEnabled { throw AnchorError("Negotiate requires AI filtering.") }
        let knownSocial = Set(Catalog.socialProviders.map(\.name))
        guard apps.count <= 256, commands.count <= 256, extraDomains.count <= 256, socialEnabled.count <= 64,
              socialEnabled.allSatisfy(knownSocial.contains),
              (apps + [reviewApp].compactMap { $0 }).allSatisfy({ !$0.bundleID.isEmpty && $0.bundleID != "app.anchor.focus" && $0.bundleID.utf8.count <= 255 }),
              commands.allSatisfy(Policy.validCommand), extraDomains.allSatisfy(Policy.validDomain)
        else { throw AnchorError("Review the app, command and domain names before starting.") }
    }
    public static func validDomain(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let letters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        return text.utf8.count <= 253 && parts.count >= 2 && parts.allSatisfy {
            (1...63).contains($0.utf8.count) && $0.first != "-" && $0.last != "-" && $0.unicodeScalars.allSatisfy(letters.contains)
        }
    }
    public static func validCommand(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 128 && text != "." && text != ".." && !text.hasPrefix("-") &&
        text.unicodeScalars.allSatisfy(CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._+-").contains)
    }
}

public struct Provider: Identifiable {
    public var id: String { name }
    public let name: String
    public let domains: [String]
    public let regionalHosts: [String]
    init(_ name: String, _ domains: [String], regionalHosts: [String] = []) { self.name = name; self.domains = domains; self.regionalHosts = regionalHosts }
}

public enum Catalog {
    public static let apps = [
        AppRule("T3 Code", "com.t3tools.t3code"), AppRule("ChatGPT (classic)", "com.openai.chat"),
        AppRule("Claude", "com.anthropic.claudefordesktop"), AppRule("Cursor", "com.todesktop.230313mzl4w4u92"),
        AppRule("Codex / ChatGPT", "com.openai.codex"), AppRule("Windsurf", "com.exafunction.windsurf"),
        AppRule("Ollama", "com.electron.ollama")
    ]
    public static let commands = ["claude", "codex", "t3", "gemini", "copilot", "opencode", "aider", "ollama", "llama-server"]
    // Exact hosts, not domain suffixes. Search and AI Mode share www.google.com.
    static let googleSearchHosts: Set<String> = [
        "google.com", "www.google.com", "suggestqueries.google.com",
        "accounts.google.com", "consent.google.com",
        "www.gstatic.com", "ssl.gstatic.com", "fonts.gstatic.com", "fonts.googleapis.com",
        "encrypted-tbn0.gstatic.com", "encrypted-tbn1.gstatic.com", "encrypted-tbn2.gstatic.com", "encrypted-tbn3.gstatic.com"
    ]
    public static let providers = [
        Provider("OpenAI", ["openai.com", "chatgpt.com", "oaiusercontent.com"]),
        Provider("Anthropic", ["anthropic.com", "claude.ai", "claude.com"]),
        Provider("Google Gemini", ["gemini.google.com", "aistudio.google.com", "prediction.vertexai.goog", "alkalimakersuite-pa.clients6.google.com"] +
                 ["generativelanguage", "aiplatform", "cloudcode-pa", "cloudaicompanion", "firebasevertexai", "alkalimakersuite-pa"].flatMap { ["\($0).googleapis.com", "\($0).mtls.googleapis.com"] },
                 regionalHosts: ["*-aiplatform.googleapis.com", "*-aiplatform.mtls.googleapis.com", "aiplatform.*.rep.googleapis.com"]),
        Provider("Microsoft", ["openai.azure.com", "services.ai.azure.com", "inference.ai.azure.com", "models.ai.azure.com", "copilot.microsoft.com", "githubcopilot.com", "copilot.cloud.microsoft"]),
        Provider("Amazon Bedrock", ["bedrock.amazonaws.com", "bedrock-runtime.amazonaws.com"], regionalHosts:
                 ["bedrock-runtime", "bedrock-runtime-fips", "bedrock-mantle", "bedrock-agent-runtime"].flatMap { ["\($0).*.amazonaws.com", "\($0).*.api.aws", "\($0).*.amazonaws.com.cn"] }),
        Provider("OpenRouter", ["openrouter.ai"]), Provider("DeepSeek", ["deepseek.com"]),
        Provider("xAI", ["x.ai", "grok.com"]), Provider("Perplexity", ["perplexity.ai"]),
        Provider("Mistral", ["mistral.ai"]), Provider("Groq", ["groq.com"]),
        Provider("Cohere", ["cohere.ai", "cohere.com"]), Provider("Together AI", ["together.xyz", "together.ai"]),
        Provider("Hugging Face Inference", ["router.huggingface.co", "endpoints.huggingface.cloud"]),
        Provider("Fireworks AI", ["fireworks.ai"]), Provider("Replicate", ["api.replicate.com"]),
        Provider("Cursor", ["cursor.sh", "api2.cursor.sh"]), Provider("Windsurf", ["codeium.com", "windsurf.com"])
    ]
    public static let socialProviders = [
        Provider("X / Twitter", ["x.com", "twitter.com", "t.co", "twimg.com"]),
        Provider("Instagram", ["instagram.com", "cdninstagram.com", "ig.me"]),
        Provider("TikTok", ["tiktok.com", "tiktokcdn.com", "tiktokv.com", "musical.ly"]),
        Provider("Reddit", ["reddit.com", "redd.it", "redditmedia.com", "redditstatic.com"]),
        Provider("YouTube", ["youtube.com", "youtu.be", "ytimg.com", "googlevideo.com", "youtube-nocookie.com"]),
        Provider("Threads", ["threads.net", "threads.com"]),
        Provider("Facebook", ["facebook.com", "fb.com", "fbcdn.net", "messenger.com"]),
        Provider("LinkedIn", ["linkedin.com", "licdn.com"]),
        Provider("Bluesky", ["bsky.app", "bsky.social"]),
        Provider("Twitch", ["twitch.tv", "jtvnw.net"])
    ]
    public static let defaultSocialNames = ["X / Twitter", "Instagram", "TikTok", "Reddit", "Threads", "Facebook", "Bluesky"]
    private static let templates = providers.flatMap(\.regionalHosts).map { $0.split(separator: ".") }
    static func matchesRegionalService(_ labels: [Substring]) -> Bool {
        templates.contains { pattern in
            labels.count >= pattern.count && zip(pattern, labels.suffix(pattern.count)).allSatisfy { rule, label in
                if rule.first == "*" { let end = rule.dropFirst(); return label.count > end.count && label.hasSuffix(end) }
                return label == rule
            }
        }
    }
}

public struct Session: Codable, Equatable {
    public let id: UUID
    public let uid: uid_t
    public let ends: Date
    public let policy: Policy
    // Optional so that an older session can still finish or be overridden after an app update.
    public let requiresNotice: Bool?
    public init(uid: uid_t, ends: Date, policy: Policy) {
        self.id = UUID(); self.uid = uid; self.ends = ends; self.policy = policy
        self.requiresNotice = !policy.apps.isEmpty || !policy.commands.isEmpty
    }
}

public struct GuardStatus: Codable, Equatable {
    public enum Phase: String, Codable { case preparing, active, restoring, finished, failed }
    public let id: UUID
    public let phase: Phase
    public let count: Int
    public let message: String?
    public let network: NetworkCounts?
    public let pausedProcesses: Set<ProcessIdentity>?
    public init(_ session: Session, _ phase: Phase, _ count: Int = 0, _ message: String? = nil, network: NetworkCounts? = nil, pausedProcesses: Set<ProcessIdentity>? = nil) {
        id = session.id; self.phase = phase; self.count = count; self.message = message; self.network = network
        self.pausedProcesses = pausedProcesses
    }
}

public enum Files {
    public static let folder = URL(fileURLWithPath: "/Library/Application Support/Anchor", isDirectory: true)
    public static let session = folder.appendingPathComponent("session.json")
    public static let status = folder.appendingPathComponent("status.json")
    public static func read<T: Decodable>(_ type: T.Type, _ url: URL) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }
    public static func save<T: Encodable>(_ value: T, _ url: URL) throws {
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}

public struct AnchorError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public func command(_ path: String, _ arguments: [String], input: Data? = nil) throws -> String {
    let task = Process(), pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = arguments
    task.standardOutput = pipe; task.standardError = pipe
    let stdin = Pipe()
    if input != nil { task.standardInput = stdin }
    try task.run()
    if let input {
        try stdin.fileHandleForWriting.write(contentsOf: input)
        try stdin.fileHandleForWriting.close()
    }
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    task.waitUntilExit()
    guard task.terminationStatus == 0 else {
        throw AnchorError(output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "The system command failed." : String(output.prefix(1000)))
    }
    return output.trimmingCharacters(in: .whitespacesAndNewlines)
}
