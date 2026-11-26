import Foundation
import Network

struct ProxyRequest {
    let host: String
    let port: UInt16
    let tunnel: Bool
    let initial: Data

    init?(_ header: Data, remainder: Data) {
        let lines = String(decoding: header, as: UTF8.self).components(separatedBy: "\r\n")
        guard let line = lines.first else { return nil }
        let fields = line.split(separator: " ")
        guard fields.count == 3, fields[2].hasPrefix("HTTP/1.") else { return nil }
        tunnel = fields[0] == "CONNECT"
        if tunnel {
            let parts = fields[1].split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, let value = UInt16(parts[1]), value > 0 else { return nil }
            host = String(parts[0]); port = value; initial = remainder
        } else {
            guard let url = URLComponents(string: String(fields[1])), url.scheme?.lowercased() == "http",
                  let name = url.host, url.user == nil, url.password == nil, url.fragment == nil,
                  let value = UInt16(exactly: url.port ?? 80), value > 0 else { return nil }
            host = name; port = value
            let path = (url.percentEncodedPath.isEmpty ? "/" : url.percentEncodedPath) + (url.percentEncodedQuery.map { "?" + $0 } ?? "")
            var outgoing = ["\(fields[0]) \(path) HTTP/1.1", "Host: " + name + (port == 80 ? "" : ":\(port)")]
            let removed = ["host", "connection", "proxy-connection", "proxy-authorization", "x-anchor-token", "x-anchor-notice"]
            for field in lines.dropFirst() where !field.isEmpty {
                guard let colon = field.firstIndex(of: ":"), field.first?.isWhitespace == false else { return nil }
                if !removed.contains(field[..<colon].lowercased()) { outgoing.append(field) }
            }
            outgoing.append("Connection: close")
            initial = Data((outgoing.joined(separator: "\r\n") + "\r\n\r\n").utf8) + remainder
        }
    }
}

// All mutable tunnel state is confined to its serial network queue.
private final class ProxyTunnel: @unchecked Sendable {
    let id = UUID()
    let client: NWConnection, queue: DispatchQueue, gate: DomainGate
    let local: FocusGateway
    let onClose: (UUID) -> Void
    var remote: NWConnection?
    var buffer = Data(), closed = false, finishedDirections = 0
    init(_ client: NWConnection, _ queue: DispatchQueue, _ gate: DomainGate, _ local: FocusGateway, onClose: @escaping (UUID) -> Void) {
        self.client = client; self.queue = queue; self.gate = gate; self.local = local; self.onClose = onClose
    }
    func start() {
        client.stateUpdateHandler = { [weak self] state in if case .failed = state { self?.close() } }
        client.start(queue: queue)
        readHeader()
    }
    func close() {
        guard !closed else { return }
        closed = true; client.cancel(); remote?.cancel(); onClose(id)
    }
    func reply(_ status: String, _ message: String) {
        reply(status, data: Data(message.utf8), type: "text/plain; charset=utf-8")
    }
    func reply(_ status: String, data body: Data, type: String, extra: String = "") {
        guard !closed else { return }
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\n\(extra)Connection: close\r\nContent-Length: \(body.count)\r\n\r\n"
        client.send(content: Data(head.utf8) + body, completion: .contentProcessed { [weak self] _ in self?.close() })
    }
    func serveLocal(_ head: RequestHead, path: String, body: Data) {
        guard head.headers["host"] == local.authority else { reply("400 Bad Request", "Invalid local address."); return }
        if head.method == "GET", path == "/blocked" {
            reply("200 OK", data: local.page, type: "text/html; charset=utf-8", extra: "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'\r\n"); return
        }
        if head.method == "HEAD", head.headers["x-anchor-notice"] == "1", path.hasPrefix("/notice/") {
            let host = String(path.dropFirst(8))
            reply(local.recentlyDenied(host) ? "204 No Content" : "404 Not Found", data: Data(), type: "text/plain", extra: "X-Anchor-Notice: 1\r\n"); return
        }
        guard head.method == "POST", ["/v1/chat/completions", "/v1/review"].contains(path), let moderator = local.moderator else { reply("404 Not Found", "No such session resource."); return }
        guard head.headers["origin"] == nil, moderator.authorized(head.headers["x-anchor-token"]) else { reply("403 Forbidden", "Use the token for this session."); return }
        guard head.headers["content-type"]?.components(separatedBy: ";").first?.lowercased() == "application/json", head.headers["transfer-encoding"] == nil,
              let n = head.headers["content-length"].flatMap(Int.init), (1...32768).contains(n), body.count <= n else { reply("400 Bad Request", "Expected up to 32 KiB of JSON with a Content-Length."); return }
        func handle(_ data: Data) {
            Task { [weak self] in
                let result = await moderator.handle(body: data, token: head.headers["x-anchor-token"], authorization: head.headers["authorization"], preview: path == "/v1/review")
                guard let self else { return }
                self.queue.async { self.reply(result.status, data: result.data, type: "application/json") }
            }
        }
        if body.count == n { handle(body); return }
        let needed = n - body.count
        client.receive(minimumIncompleteLength: needed, maximumLength: needed) { [weak self] more, _, _, err in
            guard err == nil, let more, more.count == needed else { self?.close(); return }; handle(body + more)
        }
    }
    func readHeader() {
        client.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, eof, error in
            guard let self, !closed else { return }
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let header = Data(buffer.prefix(upTo: end.lowerBound)), body = Data(buffer.suffix(from: end.upperBound)); buffer.removeAll()
                guard header.count <= 32768, let head = RequestHead(header) else { reply("400 Bad Request", "Invalid HTTP headers."); return }
                let localPrefix = "http://" + local.authority
                if head.target.hasPrefix("/") || head.target.hasPrefix(localPrefix + "/") {
                    serveLocal(head, path: head.target.hasPrefix("/") ? head.target : String(head.target.dropFirst(localPrefix.count)), body: body); return
                }
                guard let request = ProxyRequest(header, remainder: body) else {
                    reply("400 Bad Request", "Anchor needs a valid HTTP proxy request."); return
                }
                Task { [self] in
                    let allowed = await self.gate.allows(request.host)
                    self.queue.async { [weak self] in
                        guard let self, !self.closed else { return }
                        if allowed { self.connect(request) }
                        else if head.isPage { self.reply("303 See Other", data: Data(), type: "text/plain", extra: "Location: \(self.local.blockURL)\r\n") }
                        else {
                            if request.tunnel { self.local.noteDenied(request.host) }
                            self.reply("403 Forbidden", "Anchor blocked this destination during your focus session.")
                        }
                    }
                }
            } else if buffer.count > 32_768 { reply("431 Request Header Fields Too Large", "Request headers are too large.") }
            else if eof || error != nil { close() }
            else { readHeader() }
        }
    }
    func connect(_ request: ProxyRequest) {
        let parameters = NWParameters.tcp
        parameters.preferNoProxies = true
        let peer = NWConnection(host: .init(request.host), port: NWEndpoint.Port(rawValue: request.port)!, using: parameters)
        remote = peer
        peer.stateUpdateHandler = { [weak self, weak peer] state in
            guard let self, let peer, !closed else { return }
            switch state {
            case .ready:
                peer.stateUpdateHandler = { [weak self] state in if case .failed = state { self?.close() } }
                if request.tunnel {
                    client.send(content: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8),
                                completion: .contentProcessed { [weak self] err in if err != nil { self?.close() } })
                }
                if !request.initial.isEmpty {
                    peer.send(content: request.initial, completion: .contentProcessed { [weak self] err in if err != nil { self?.close() } })
                }
                pump(from: client, to: peer); pump(from: peer, to: client)
            case .failed, .waiting: reply("502 Bad Gateway", "The destination couldn’t be reached.")
            default: break
            }
        }
        peer.start(queue: queue)
    }
    func pump(from: NWConnection, to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, eof, error in
            guard let self, !closed else { return }
            guard error == nil else { close(); return }
            to.send(content: data, contentContext: eof ? .finalMessage : .defaultMessage, isComplete: true,
                    completion: .contentProcessed { [weak self] err in
                guard let self, !closed else { return }
                if err != nil { close() }
                else if eof { finishedDirections += 1; if finishedDirections == 2 { close() } }
                else { pump(from: from, to: to) }
            })
        }
    }
}

// Only loopback clients can reach the gateway. TLS remains end to end inside approved CONNECT tunnels.
public final class WebProxy {
    private let queue = DispatchQueue(label: "app.anchor.focus.proxy")
    private let listener: NWListener
    private var clients: [UUID: ProxyTunnel] = [:]
    public private(set) var port: UInt16 = 0
    public init(gate: DomainGate, port: UInt16 = 0, ends: Date? = nil, moderator: TaskModerator? = nil) throws {
        let local = FocusGateway(ends, moderator)
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .init(rawValue: port)!)
        listener = try NWListener(using: params)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { [weak listener] state in
            switch state { case .ready: local.port = listener?.port?.rawValue ?? 0; ready.signal(); case .failed: ready.signal(); default: break }
        }
        listener.newConnectionHandler = { [weak self] client in
            guard let self else { client.cancel(); return }
            let tunnel = ProxyTunnel(client, queue, gate, local) { [weak self] id in self?.clients.removeValue(forKey: id) }
            clients[tunnel.id] = tunnel; tunnel.start()
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, case .ready = listener.state, let bound = listener.port else {
            listener.cancel(); throw AnchorError("The local filtering gateway couldn’t start. Its port may already be in use.")
        }
        self.port = bound.rawValue
    }
    public func stop() {
        queue.sync { listener.cancel(); for tunnel in Array(clients.values) { tunnel.close() } }
    }
}
