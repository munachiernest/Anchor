import Foundation

public struct ReviewResult: Decodable {
    public let choice: String
    public let confidence: Double
}

// The guard obtains Azure credentials as the session owner. It never runs the user's Azure CLI as root.
enum DirectJSON {
    private static let requests: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "app.anchor.focus.foundry"
        queue.maxConcurrentOperationCount = 6
        return queue
    }()
    // Config travels on stdin: neither the bearer token nor the user's message is in argv.
    static func post(_ url: String, header: String, body: Data, timeout: Int) async throws -> (Data, Int) {
        func quote(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        let json = String(decoding: body, as: UTF8.self)
        guard !header.contains(where: { $0.isNewline }), !json.contains(where: { $0 == "\r" || $0 == "\n" }) else { throw AnchorError("Invalid JSON request.") }
        let config = Data("header = \"\(quote(header))\"\ndata-binary = \"\(quote(json))\"\n".utf8)
        return try await withCheckedThrowingContinuation { continuation in
            requests.addOperation {
                continuation.resume(with: Result {
                    let args = ["-q", "--noproxy", "*", "--silent", "--show-error", "--max-time", String(timeout), "--max-filesize", "4194304", "--proto", "=https", "--header", "Content-Type: application/json", "--config", "-", "--write-out", "\\n%{http_code}", url]
                    let output = try command("/usr/bin/curl", args, input: config)
                    guard let split = output.lastIndex(of: "\n"), let code = Int(output[output.index(after: split)...]) else { throw AnchorError("Unreadable service response.") }
                    return (Data(output[..<split].utf8), code)
                })
            }
        }
    }
}

public actor Foundry {
    private let owner: uid_t?
    private let localProxy: UInt16?
    private var credential: (header: String, expires: Date)?
    public init(owner: uid_t? = nil, localProxy: UInt16? = nil) { self.owner = owner; self.localProxy = localProxy }
    private let service = "https://terox-wcus-foundry.services.ai.azure.com/providers/microsoft/v1/systemone"

    private func azure(_ args: [String]) throws -> String {
        guard let az = ["/opt/homebrew/bin/az", "/usr/local/bin/az"].first(where: FileManager.default.isExecutableFile) else {
            throw AnchorError("Sign in with Azure CLI to enable Microsoft Decision.")
        }
        if let owner, geteuid() == 0 {
            var env = ["/usr/bin/env"]
            if let port = localProxy {
                env += ["HTTPS_PROXY=http://127.0.0.1:\(port)", "HTTP_PROXY=http://127.0.0.1:\(port)", "NO_PROXY=localhost,127.0.0.1"]
            }
            return try command("/usr/bin/sudo", ["-n", "-H", "-u", "#\(owner)", "--"] + env + [az] + args)
        }
        return try command(az, args)
    }

    private func header(useKey: Bool) throws -> String {
        if let credential, credential.expires > Date(), !useKey { return credential.header }
        let result: String
        if let key = ProcessInfo.processInfo.environment["AZURE_DECISION_KEY"], !key.isEmpty {
            result = "api-key: " + key
        } else if useKey {
            result = "api-key: " + (try azure(["cognitiveservices", "account", "keys", "list", "-g", "teroxsystems", "-n", "terox-wcus-foundry", "--query", "key1", "-o", "tsv"]))
        } else {
            result = "Authorization: Bearer " + (try azure(["account", "get-access-token", "--resource", "https://cognitiveservices.azure.com/", "--query", "accessToken", "-o", "tsv"]))
        }
        guard !result.contains("\n"), !result.contains("\r") else { throw AnchorError("Azure returned an invalid credential.") }
        credential = (result, Date().addingTimeInterval(useKey ? 86400 : 2400))
        return result
    }

    public func score(state: [String: String], instructions: String, criteria: [String: String]) async throws -> ReviewResult {
        let env = ProcessInfo.processInfo.environment
        guard let url = URL(string: env["AZURE_DECISION_ENDPOINT"] ?? service), url.scheme == "https",
              url.host?.hasSuffix(".services.ai.azure.com") == true else { throw AnchorError("Use an HTTPS Microsoft Foundry endpoint.") }
        let payload: [String: Any] = [
            "model": env["AZURE_DECISION_DEPLOYMENT"] ?? "decision-1",
            "state": String(decoding: try JSONEncoder().encode(state), as: UTF8.self),
            "questions": ["policy": ["type": "choice", "instructions": instructions, "criteria": criteria]]
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        func send(_ header: String) async throws -> (Data, Int) {
            try await DirectJSON.post(url.absoluteString, header: header, body: body, timeout: 18)
        }
        var (data, code) = try await send(try header(useKey: false))
        if [401,403].contains(code), url.absoluteString == service {
            (data, code) = try await send(try header(useKey: true))
        }
        guard (200..<300).contains(code) else { throw AnchorError("Microsoft Decision returned HTTP \(code). Check Azure access.") }
        struct Reply: Decodable { let answers: [String: ReviewResult] }
        guard let result = try JSONDecoder().decode(Reply.self, from: data).answers["policy"],
              criteria.keys.contains(result.choice), (0...1).contains(result.confidence) else {
            throw AnchorError("Microsoft Decision returned an unreadable recommendation.")
        }
        return result
    }

    public func classify(host: String) async throws -> ReviewResult {
        try await score(state: ["hostname": host],
                        instructions: "Classify this hostname for a personal AI-free work session. Consider model inference, hosted assistants, AI IDE services, AI gateways, and hosts serving both AI and ordinary content. Use only the hostname. If identity or purpose is ambiguous choose unknown.",
                        criteria: ["ai": "An AI provider, assistant, model API, inference gateway or mixed-use host offering these.",
                                   "ordinary": "A recognizable non-AI internet destination with no indication it serves an assistant or model inference.",
                                   "unknown": "Insufficient evidence to identify the service."])
    }
}
