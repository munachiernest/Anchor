import XCTest
@testable import AnchorCore

final class GatewayTests: XCTestCase {
    func testGeminiIsDeniedToGenericClientsEvenWithoutCommandRules() async throws {
        var policy = Policy(); policy.commands = []; policy.apps = []
        let stats = GateStats()
        let gate = DomainGate(policy: policy, stats: stats) { _ in ReviewResult(choice: "ordinary", confidence: 1) }
        let proxy = try WebProxy(gate: gate); defer { proxy.stop() }
        let args = ["-q", "--noproxy", "", "--proxy", "http://127.0.0.1:\(proxy.port)", "--max-time", "3", "-s", "-o", "/dev/null"]
        for host in ["generativelanguage.googleapis.com", "us-central1-aiplatform.googleapis.com", "aiplatform.eu.rep.googleapis.com", "firebasevertexai.googleapis.com", "generativelanguage.mtls.googleapis.com"] {
            XCTAssertThrowsError(try command("/usr/bin/curl", args + ["--head", "-w", "%{http_connect}", "https://\(host)/"])) { XCTAssertEqual($0.localizedDescription, "403", host) }
        }
        XCTAssertEqual(try command("/usr/bin/curl", args + ["-w", "%{http_code}", "http://cloudcode-pa.googleapis.com/"]), "403")
        let search = await gate.allows("www.google.com"); XCTAssertTrue(search)
        XCTAssertEqual(stats.snapshot().checked, 0, "Known inference APIs must never depend on a model verdict")
        let otherAPI = await gate.allows("storage.googleapis.com"); XCTAssertTrue(otherAPI)
        XCTAssertEqual(stats.snapshot().checked, 1)
    }
    func testBlockedNavigationRedirectsWithoutLeakingTheOriginalURL() throws {
        let proxy = try WebProxy(gate: DomainGate(policy: Policy()) { _ in throw AnchorError("unavailable") }); defer { proxy.stop() }
        let local = "http://127.0.0.1:\(proxy.port)"
        let redirect = try command("/usr/bin/curl", ["-q", "--noproxy", "", "--proxy", local, "-sS", "-H", "Sec-Fetch-Dest: document", "-o", "/dev/null", "-w", "%{http_code} %{redirect_url}", "http://chatgpt.com/private?q=private"])
        XCTAssertEqual(redirect, "303 " + local + "/blocked")
        let html = try command("/usr/bin/curl", ["-q", "--noproxy", "*", "-sS", local + "/blocked"])
        XCTAssertTrue(html.contains("Site paused.")); XCTAssertFalse(html.contains("chatgpt"))
    }
    func testSearchExceptionDuringOutageAndBlockPrecedence() async {
        var policy = Policy(); policy.extraDomains = ["gstatic.com"]
        let stats = GateStats()
        let gate = DomainGate(policy: policy, stats: stats) { host in
            XCTAssertEqual(host, "unlisted.google.com", "Only the unfamiliar host should need a decision")
            throw AnchorError("Test outage")
        }
        for (host, expected) in [("gemini.google.com", false), ("www.gstatic.com", false),
                                 ("unlisted.google.com", false), ("GOOGLE.COM.", true), ("www.google.com", true)] {
            let allowed = await gate.allows(host)
            XCTAssertEqual(allowed, expected, host)
        }
        XCTAssertEqual(stats.snapshot().checked, 1)
        XCTAssertTrue(stats.snapshot().unavailable)
    }

    func testLiveGoogleSearchAndAIModeWhenRequested() throws {
        guard ProcessInfo.processInfo.environment["ANCHOR_VERIFY_GOOGLE_SEARCH"] == "1" else { throw XCTSkip("Live Google HTTPS check") }
        let gate = DomainGate(policy: Policy()) { host in throw AnchorError("No classifier available for \(host)") }
        let proxy = try WebProxy(gate: gate)
        defer { proxy.stop() }
        // Google sends command-line clients visiting /ai to its basic home page.
        let desktopBrowser = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"
        for url in ["https://www.google.com/search?q=tide+pools", "https://google.com/ai"] {
            let result = try command("/usr/bin/curl", ["-q", "--noproxy", "", "--proxy", "http://127.0.0.1:\(proxy.port)",
                "--user-agent", desktopBrowser, "--location", "--max-time", "20", "-sS", "-o", "/dev/null", "-w", "%{http_connect} %{http_code} %{url_effective}", url])
            let fields = result.split(separator: " ", maxSplits: 2)
            XCTAssertEqual(Array(fields.prefix(2)), ["200", "200"], result)
            let final = try XCTUnwrap(fields.last.flatMap { URLComponents(string: String($0)) })
            XCTAssertEqual(final.host, "www.google.com", result)
            XCTAssertEqual(final.path, "/search", result)
            if url.hasSuffix("/ai") { XCTAssertTrue(final.queryItems?.contains(URLQueryItem(name: "udm", value: "50")) == true, result) }
        }
    }

    func testUnknownHostIsCheckedOnceBeforeConnecting() async {
        let stats = GateStats()
        let gate = DomainGate(policy: Policy(), stats: stats) { host in
            try await Task.sleep(nanoseconds: 20_000_000)
            return ReviewResult(choice: host == "docs.example.org" ? "ordinary" : "unknown", confidence: 0.98)
        }
        async let first = gate.allows("DOCS.EXAMPLE.ORG.")
        async let second = gate.allows("docs.example.org")
        let results = await [first, second]
        XCTAssertEqual(results, [true,true])
        let unsure = await gate.allows("unknown.example")
        let known = await gate.allows("api.anthropic.com")
        let literal = await gate.allows("203.0.113.20")
        XCTAssertFalse(unsure); XCTAssertFalse(known); XCTAssertFalse(literal)
        XCTAssertEqual(stats.snapshot().checked, 2)
        XCTAssertEqual(stats.snapshot().blocked, 3)
    }
    func testServiceFailureDeniesProxyRequestWithoutContactingOrigin() throws {
        let stats = GateStats()
        let gate = DomainGate(policy: Policy(), stats: stats) { _ in throw AnchorError("Test outage") }
        let proxy = try WebProxy(gate: gate)
        defer { proxy.stop() }
        let result = try command("/usr/bin/curl", ["-q", "--noproxy", "", "--proxy", "http://127.0.0.1:\(proxy.port)", "--max-time", "5", "-s", "-o", "/dev/null", "-w", "%{http_code}", "http://unlisted.invalid/"])
        XCTAssertEqual(result, "403"); XCTAssertTrue(stats.snapshot().unavailable)
    }
    func testPlainHTTPRequestForwardsToApprovedOriginOnly() throws {
        let request = try XCTUnwrap(ProxyRequest(Data("GET http://ordinary.example/path?q=1 HTTP/1.1\r\nHost: unwanted.example\r\nProxy-Authorization: fake\r\n".utf8), remainder: Data()))
        let outgoing = String(decoding: request.initial, as: UTF8.self)
        XCTAssertEqual(request.host, "ordinary.example")
        XCTAssertTrue(outgoing.contains("GET /path?q=1 HTTP/1.1\r\nHost: ordinary.example"))
        XCTAssertFalse(outgoing.contains("unwanted")); XCTAssertFalse(outgoing.contains("fake"))
    }
    func testLiveAutomaticFilteringWhenRequested() throws {
        guard ProcessInfo.processInfo.environment["ANCHOR_VERIFY_DECISION"] == "1" else { throw XCTSkip("Live Foundry and HTTPS check") }
        let stats = GateStats(), foundry = Foundry()
        let gate = DomainGate(policy: Policy(), stats: stats) { host in
            let answer = try await foundry.classify(host: host)
            print("Automatic review: \(host) → \(answer.choice) (\(answer.confidence))")
            return answer
        }
        let proxy = try WebProxy(gate: gate)
        defer { proxy.stop() }
        let curl = ["-q", "--noproxy", "", "--proxy", "http://127.0.0.1:\(proxy.port)", "--max-time", "35", "-sS", "-o", "/dev/null", "-w", "%{http_code}"]
        XCTAssertEqual(try command("/usr/bin/curl", curl + ["http://api.openai.com/"]), "403")
        XCTAssertEqual(try command("/usr/bin/curl", curl + ["http://api.cerebras.ai/"]), "403")
        let ordinary = try command("/usr/bin/curl", curl + ["https://www.iana.org/"])
        XCTAssertEqual(ordinary, "200")
        XCTAssertEqual(stats.snapshot().checked, 2)
        XCTAssertEqual(stats.snapshot().blocked, 2)
        XCTAssertFalse(stats.snapshot().unavailable)
    }

    func testSocialOnlyModeBlocksSocialDeterministicallyWithoutClassifier() async {
        var policy = Policy()
        policy.blockAI = false
        policy.blockedSocial = ["X / Twitter", "Instagram", "TikTok", "Reddit"]
        policy.apps = []
        policy.commands = []
        let stats = GateStats()
        let gate = DomainGate(policy: policy, stats: stats) { host in
            XCTFail("Social-only mode must not call the cloud classifier for \(host)")
            throw AnchorError("unexpected")
        }
        for blocked in ["x.com", "api.x.com", "twitter.com", "www.instagram.com", "tiktok.com", "old.reddit.com"] {
            let allowed = await gate.allows(blocked)
            XCTAssertFalse(allowed, blocked)
        }
        for permitted in ["api.openai.com", "claude.ai", "developer.apple.com"] {
            let allowed = await gate.allows(permitted)
            XCTAssertTrue(allowed, permitted)
        }
        XCTAssertEqual(stats.snapshot().checked, 0)
        XCTAssertEqual(stats.snapshot().blocked, 6)
    }
}
