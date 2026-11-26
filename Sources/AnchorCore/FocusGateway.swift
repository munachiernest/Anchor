import Foundation

struct RequestHead {
    let method: String, target: String, headers: [String: String]
    init?(_ data: Data) {
        let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ")
        guard parts.count == 3 else { return nil }
        method = String(parts[0]); target = String(parts[1]); var values: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), line.first?.isWhitespace == false else { return nil }
            let key = line[..<colon].lowercased()
            if values[key] != nil && ["host", "content-length", "transfer-encoding", "authorization", "x-anchor-token"].contains(key) { return nil }
            values[key] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        headers = values
    }
    var isPage: Bool {
        guard method == "GET" else { return false }
        if let dest = headers["sec-fetch-dest"] { return dest == "document" }
        return headers["accept"]?.contains("text/html") == true
    }
}

// Shared only on the proxy's serial network queue. No paths, queries or activity log.
final class FocusGateway {
    let moderator: TaskModerator?, page: Data
    var port: UInt16 = 0
    var authority: String { "127.0.0.1:\(port)" }
    var blockURL: String { "http://\(authority)/blocked" }
    private var denied: [String: TimeInterval] = [:]
    func noteDenied(_ host: String) {
        let now = ProcessInfo.processInfo.systemUptime
        denied = denied.filter { $0.value > now }
        if denied.count >= 256, let oldest = denied.min(by: { $0.value < $1.value }) { denied.removeValue(forKey: oldest.key) }
        denied[host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))] = now + 12
    }
    func recentlyDenied(_ host: String) -> Bool { (denied[host] ?? 0) > ProcessInfo.processInfo.systemUptime }
    init(_ ends: Date?, _ moderator: TaskModerator?) {
        self.moderator = moderator
        func hex(_ color: Int) -> String { String(format: "#%06x", color) }
        let deadline = ends.map { "Your focus session ends at \($0.formatted(date: .omitted, time: .shortened))." } ?? "This site is paused during your focus session."
        let action = moderator == nil ? "<a href=\"anchor://session\">Open Anchor ↗</a>" : "<a href=\"anchor://negotiate\">Ask in Negotiate ↗</a>"
        page = Data("""
        <!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Site paused · Anchor</title>
        <style>*{box-sizing:border-box}body{margin:0;color:#fff;font:16px/1.5 system-ui,sans-serif;background:radial-gradient(circle at 34% 27%,\(hex(AnchorPalette.orchid))db,transparent 420px),linear-gradient(135deg,\(hex(AnchorPalette.plum)),\(hex(AnchorPalette.indigo)) 50%,\(hex(AnchorPalette.midnight)));min-height:100svh;display:grid;place-items:center}main{width:min(84vw,34rem);padding:3rem 0}svg{width:3.2rem;height:3.2rem;margin-bottom:2.5rem;color:\(hex(AnchorPalette.lilac))}h1{font-size:clamp(2.5rem,7vw,4.6rem);line-height:1.02;letter-spacing:-.055em;font-weight:510;margin:0}p{margin:1.2rem 0 2.3rem;color:#ffffffe6}a{color:#fff;text-underline-offset:.3em}footer{position:fixed;bottom:1.6rem;left:2rem;font-weight:600;letter-spacing:-.02em}</style>
        <main><svg viewBox="0 0 48 48" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="24" cy="8" r="4"/><path d="M24 12v29m-8-23h16M6 27c1 8 9 12 18 15 9-3 17-7 18-15M5 32l1-6 6 3m24 0 6-3 1 6"/></svg>
        <h1>Site paused.</h1><p>\(deadline)</p>\(action)</main><footer>Anchor</footer></html>
        """.utf8)
    }
}
