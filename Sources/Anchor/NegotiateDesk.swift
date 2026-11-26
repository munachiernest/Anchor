import SwiftUI
import AppKit
import AnchorCore

struct NegotiateDesk: View {
    let setup: ModerationSetup
    @Environment(\.dismiss) private var dismiss
    @State private var connect = false
    @State private var sending = false
    @State private var provider = false
    @State private var copied = false
    @State private var key = ""
    @State private var model = "gpt-4.1-mini"
    @State private var input = ""
    @State private var pending: String?
    @State private var problem: String?
    @State private var job: Task<Void, Never>?
    @State private var history: [ChatMessage] = []
    private struct Line: Identifiable { let id = UUID(); let speaker: String, text: String }
    @State private var lines: [Line] = []
    private let base = "http://127.0.0.1:48231/v1"
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { IconTile(symbol: "bubble.left.and.bubble.right.fill", size: 32); Text("Negotiate").font(.title2.weight(.medium)); Spacer(); Button("Done") { dismiss() } }
            Text(setup.goal).font(.headline).textSelection(.enabled).lineLimit(3)
            Picker("View", selection: $connect) { Text("Conversation").tag(false); Text("Connect an app").tag(true) }.pickerStyle(.segmented).labelsHidden()
            if connect {
                Text("Use OpenAI Chat Completions with this base URL and session header.")
                Text(base).font(.body.monospaced()).textSelection(.enabled)
                Button(copied ? "Session header copied" : "Copy session header") {
                    let p = NSPasteboard.general; p.clearContents(); p.setString("X-Anchor-Token: " + setup.token, forType: .string); copied = true
                }
                Text("Keep your normal OpenAI API key. Send text messages with streaming turned off. Each request gets its own decision.").font(.callout).foregroundStyle(Color.mist)
                Spacer()
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if lines.isEmpty { Text("What would you like help with?").font(.title3.weight(.medium)) }
                            ForEach(lines) { line in
                                VStack(alignment: .leading, spacing: 4) { Text(line.speaker).font(.caption.weight(.semibold)).foregroundStyle(Color.mist); Text(line.text).textSelection(.enabled) }.id(line.id)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    }.background(.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .onChange(of: lines.count) { _, _ in if let last = lines.last { scroll.scrollTo(last.id, anchor: .bottom) } }
                }
                if let problem { Text(problem).font(.callout).foregroundStyle(.white) }
                if pending != nil { Button("Start a different request") { pending = nil; input = ""; problem = nil }.buttonStyle(.link).disabled(sending) }
                TextField(pending == nil ? "Your request" : "How does it help your task?", text: $input, axis: .vertical).lineLimit(2...4).textFieldStyle(.roundedBorder).disabled(sending)
                HStack {
                    Toggle("Get a reply from OpenAI", isOn: $provider).toggleStyle(.checkbox).disabled(sending)
                    Spacer(); if sending { ProgressView().controlSize(.small) }
                    Button(provider ? "Send" : "Check request") { submit() }.keyboardShortcut(.return, modifiers: .command)
                        .disabled(sending || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (provider && (key.isEmpty || model.isEmpty)))
                }
                if provider { HStack { SecureField("OpenAI API key", text: $key); TextField("Model", text: $model).frame(width: 135) }.disabled(sending) }
            }
        }.padding(24).frame(width: 510, height: 510).foregroundStyle(.white).background(Aurora()).preferredColorScheme(.dark)
        .onDisappear { job?.cancel(); key = "" }
    }
    private func submit() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines), question = pending ?? text
        let messages = (provider ? history : []) + [ChatMessage("user", question)]
        var json: [String: Any] = ["model": model, "messages": messages.map { ["role": $0.role, "content": $0.content] }]
        if pending != nil { json["anchor_context"] = text }
        var request = URLRequest(url: URL(string: base + (provider ? "/chat/completions" : "/review"))!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 115)
        request.httpMethod = "POST"; request.httpBody = try? JSONSerialization.data(withJSONObject: json)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type"); request.setValue(setup.token, forHTTPHeaderField: "X-Anchor-Token")
        if provider { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        sending = true; problem = nil; lines.append(Line(speaker: "You", text: text)); input = ""
        job = Task { @MainActor in
            defer { sending = false }
            do {
                let config = URLSessionConfiguration.ephemeral; config.connectionProxyDictionary = ["HTTPEnable": 0, "HTTPSEnable": 0]; config.httpShouldSetCookies = false
                let client = URLSession(configuration: config); defer { client.invalidateAndCancel() }
                let (data, response) = try await client.data(for: request); try Task.checkCancellation()
                let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let failure = payload?["error"] as? [String: Any]
                let verdict = (payload?["verdict"] as? String ?? failure?["code"] as? String).flatMap(TaskVerdict.init(rawValue:))
                switch verdict {
                case .clarify: pending = question; lines.append(Line(speaker: "Anchor", text: "How does that help you finish this task?"))
                case .offTask: pending = question; lines.append(Line(speaker: "Anchor", text: "That looks outside your task. Is there a connection I’m missing?"))
                case .onTask: pending = nil; lines.append(Line(speaker: "Anchor", text: "That fits your task."))
                case nil:
                    guard (response as? HTTPURLResponse)?.statusCode == 200, let choices = payload?["choices"] as? [[String: Any]],
                          let message = choices.first?["message"] as? [String: Any], let content = message["content"] as? String else {
                        throw AnchorError(failure?["message"] as? String ?? "The request couldn’t be completed. Check your session and try again.")
                    }
                    history = messages + [ChatMessage("assistant", content)]; pending = nil; lines.append(Line(speaker: "OpenAI", text: content))
                }
            } catch { if !Task.isCancelled { problem = error.localizedDescription; input = text } }
        }
    }
}
