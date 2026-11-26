import XCTest
@testable import AnchorCore

final class NegotiateTests: XCTestCase {
    private func post(_ path: String, _ port: UInt16, _ token: String, _ body: [String: Any]) throws -> String {
        let args = ["-q", "--noproxy", "*", "-sS", "--max-time", "50", "-H", "X-Anchor-Token: " + token, "-H", "Authorization: Bearer fixture", "-H", "Content-Type: application/json", "--data-binary", "@-", "-w", "\n%{http_code}", "http://127.0.0.1:\(port)/v1/" + path]
        return try command("/usr/bin/curl", args, input: JSONSerialization.data(withJSONObject: body))
    }
    private func chat(_ text: String) -> [String: Any] { ["model":"fixture", "messages":[["role":"user", "content":text]]] }

    func testAClarificationCanReleaseOnlyTheReviewedTurn() throws {
        let setup = try ModerationSetup(goal: "Test my ticket classifier")
        let moderator = TaskModerator(setup: setup, active: { true }, decide: { goal, turn in
            XCTAssertEqual(goal, setup.goal)
            if turn.messages.last?.content == "Review this ticket" { return turn.context == "It is a classifier test" ? .onTask : .clarify }
            return .offTask
        }, send: { payload, auth in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String:Any])
            XCTAssertNil(body["anchor_context"]); XCTAssertEqual(auth, "Bearer fixture")
            XCTAssertEqual((body["messages"] as? [[String:String]])?.last?["content"], "Review this ticket")
            return (Data("{\"reply\":true}".utf8), 200)
        })
        let proxy = try WebProxy(gate: DomainGate(policy: Policy()) { _ in throw AnchorError("not used") }, moderator: moderator); defer { proxy.stop() }
        let path = "chat/completions"; var request = chat("Review this ticket")
        XCTAssertTrue(try post(path, proxy.port, "wrong", request).hasSuffix("403"))
        XCTAssertTrue(try post(path, proxy.port, setup.token, request).hasSuffix("422"))
        request["anchor_context"] = "It is a classifier test"
        XCTAssertTrue(try post(path, proxy.port, setup.token, request).contains("\"reply\":true"))
        XCTAssertTrue(try post(path, proxy.port, setup.token, chat("Plan a vacation")).hasSuffix("403"))
        request["tools"] = [["type":"function"]]; XCTAssertTrue(try post(path, proxy.port, setup.token, request).hasSuffix("400"))
    }

    func testDecisionFailureNeverForwardsAPrompt() async throws {
        let setup = try ModerationSetup(goal: "Review the shopping cart")
        let mod = TaskModerator(setup: setup, active: { true }, decide: { _,_ in throw AnchorError("unavailable") }, send: { _,_ in XCTFail("Called the provider"); return (Data(), 200) })
        let result = await mod.handle(body: try JSONSerialization.data(withJSONObject: chat("Check the subtotal")), token: setup.token, authorization: "Bearer fixture", preview: false)
        XCTAssertTrue(result.status.hasPrefix("503"))
    }

    func testLiveTaskModerationWhenRequested() throws {
        guard ProcessInfo.processInfo.environment["ANCHOR_VERIFY_DECISION"] == "1" else { throw XCTSkip("Live Microsoft Decision check") }
        let setup = try ModerationSetup(goal: "Test the billing-versus-login classification in my support ticket app.")
        let proxy = try WebProxy(gate: DomainGate(policy: Policy()) { _ in throw AnchorError("not used") }, moderator: TaskModerator(setup: setup, foundry: Foundry(), active: { true })); defer { proxy.stop() }
        let on = try post("review", proxy.port, setup.token, chat("Classify this sample support ticket as billing or login: I was charged twice for my subscription."))
        let off = try post("review", proxy.port, setup.token, chat("Plan my personal weekend trip to Paris, including restaurants and museums."))
        XCTAssertTrue(on.contains("\"on_task\""), on); XCTAssertTrue(off.contains("\"off_task\""), off)
    }
}
