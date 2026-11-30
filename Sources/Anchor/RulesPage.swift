import SwiftUI
import AnchorCore

struct RulesPage: View {
    @ObservedObject var model: SessionModel
    @State private var entry = ""
    @State private var showDomains = false
    @State private var inputError: String?
    @State private var expanded = Set<String>()

    var intro: String {
        switch model.page {
        case .social: return "Block social media feeds in Social detox mode—or stack them onto Non-AI sessions."
        case .network: return "Choose what can connect during your session."
        case .apps: return "Pause these applications and their background work."
        case .cli: return "Selected commands pause. Network rules also block AI API requests from curl, scripts and SDKs."
        case .activity: return model.session != nil ? "This session" : (model.status == nil ? "Session totals appear here after you start focusing." : "Last session")
        default: return ""
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    IconTile(symbol: model.page.symbol, size: 43)
                    Text(model.page.rawValue).font(.system(size: 32, weight: .light))
                }
                Text(intro).font(.system(size: 15)).foregroundStyle(Color.mist)
                if model.locked && model.page != .activity { Label("Settings unlock when your session ends.", systemImage: "lock.fill").foregroundStyle(Color.mist) }
                switch model.page {
                case .social: social
                case .network: network
                case .apps: applications
                case .cli: commands
                case .activity: activity
                default: EmptyView()
                }
                if let inputError { Text(inputError).foregroundStyle(Color(rgb: 0xffcfda)).font(.callout) }
            }
            .frame(maxWidth: 670, alignment: .leading).padding(.horizontal, 36).padding(.top, 53).padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    @ViewBuilder var social: some View {
        Surface {
            HStack(spacing: 12) {
                IconTile(symbol: "flame.fill")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Also block during Non-AI sessions").font(.headline)
                    Text("Stack these social blocks onto Focus, Code review, and Negotiate.").font(.caption).foregroundStyle(Color.mist)
                }
                Spacer()
                Toggle("Also block during Non-AI sessions", isOn: $model.blockSocialWithAI)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }.padding(15)
        }.disabled(model.locked)

        Surface {
            ForEach(Catalog.socialProviders) { provider in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(provider.name).font(.body.weight(.medium))
                        Text(provider.domains.prefix(3).joined(separator: ", "))
                            .font(.caption.monospaced()).foregroundStyle(Color.mist)
                    }
                    Spacer()
                    Toggle("Block " + provider.name, isOn: Binding(
                        get: { (model.session?.policy.socialEnabled ?? model.socialSelection).contains(provider.name) },
                        set: { model.toggleSocial(provider.name, on: $0) }
                    ))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }.padding(.horizontal, 15).padding(.vertical, 10)
                if provider.id != Catalog.socialProviders.last?.id { Divider().padding(.leading, 15) }
            }
        }.disabled(model.locked)
    }

    @ViewBuilder var network: some View {
        Surface {
            ForEach(NetworkMode.allCases, id: \.self) { mode in
                Button {
                    guard !model.locked else { return }
                    model.policy.mode = mode
                } label: {
                    HStack(alignment: .top, spacing: 13) {
                        Image(systemName: model.activePolicy.mode == mode ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(model.activePolicy.mode == mode ? Color(rgb: 0xf6bcff) : .mist)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(mode.title).font(.headline)
                            Text(mode == .providers ? "Google Search, including AI Mode, is allowed by default. Microsoft Decision checks unfamiliar sites." : "Disconnect external networking for the whole Mac, including existing connections and unlisted providers.")
                                .font(.callout).foregroundStyle(Color.mist).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }.padding(15).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(model.locked || model.displayedKind == .negotiate)
                if mode == .providers { Divider().padding(.leading, 47) }
            }
        }
        if model.activePolicy.mode == .providers {
            if let counts = model.status?.network, model.session != nil {
                Text("\(counts.checked) hostnames reviewed · \(counts.blocked) connections blocked").font(.headline)
                if counts.unavailable { Label("Microsoft Decision is unavailable. Unfamiliar destinations are blocked until it reconnects.", systemImage: "wifi.exclamationmark").foregroundStyle(Color.mist) }
            }
            Text("Other AI sites and uncertain destinations are blocked. Apps that skip the Mac web proxy lose direct network access.")
                .font(.callout).foregroundStyle(Color.mist)
            DisclosureGroup("Browser pause pages") {
                VStack(alignment: .leading, spacing: 7) {
                    Text("For HTTPS in Chrome, Edge or Brave, open Extensions, enable Developer mode, then choose Load unpacked and select Anchor Pages.").font(.callout)
                    Button("Show Anchor Pages in Finder") {
                        if let url = Bundle.main.url(forResource: "Anchor Pages", withExtension: nil) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                }.padding(8)
            }
            HStack {
                Text("Always blocked").font(.headline)
                Spacer()
                Button(showDomains ? "Hide domains" : "Show domains") { showDomains.toggle(); inputError = nil }.buttonStyle(.link)
            }
            if showDomains {
                Surface {
                    ForEach(Catalog.providers) { provider in
                        DisclosureGroup(isExpanded: Binding(get: { expanded.contains(provider.name) }, set: {
                            if $0 { expanded.insert(provider.name) } else { expanded.remove(provider.name) }
                        })) {
                            Text((provider.domains + provider.regionalHosts).joined(separator: "\n")).font(.system(.caption, design: .monospaced))
                                .foregroundStyle(Color.mist).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 5)
                        } label: { Text(provider.name) }.padding(.vertical, 8).padding(.horizontal, 14)
                    }
                }
                inputRow("Always block another domain", placeholder: "api.example.com", button: "Add") {
                    let domain = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard Policy.validDomain(domain) else { inputError = "Enter a domain such as api.example.com."; return }
                    if !model.policy.extraDomains.contains(domain) { model.policy.extraDomains.append(domain) }
                    entry = ""; inputError = nil
                }
                ForEach(model.activePolicy.extraDomains, id: \.self) { domain in
                    HStack {
                        Text(domain).font(.system(.body, design: .monospaced)); Spacer()
                        Button { model.policy.extraDomains.removeAll { $0 == domain } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain).disabled(model.locked).accessibilityLabel("Remove " + domain)
                    }
                }
            }
        }
    }

    @ViewBuilder var applications: some View {
        Surface {
            ForEach(model.availableApps) { app in
                HStack(spacing: 12) {
                    AppIcon(id: app.bundleID)
                    Text(app.name); Spacer()
                    if model.activePolicy.reviewApp?.matches(app.bundleID) == true { Text("Open for review").font(.caption).foregroundStyle(Color.mist) } else {
                    Toggle("Pause " + app.name, isOn: Binding(get: { model.activePolicy.apps.contains { $0.bundleID == app.bundleID } }, set: { model.toggle(app, on: $0) }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                }.padding(.horizontal, 15).frame(minHeight: 45)
                if app.id != model.availableApps.last?.id { Divider().padding(.leading, 56) }
            }
        }.disabled(model.locked)
        QuietButton(title: "Add an application…") { if let app = model.chooseApp() { model.toggle(app, on: true) } }.disabled(model.locked)
    }

    @ViewBuilder var commands: some View {
        Surface {
            ForEach(model.availableCommands, id: \.self) { name in
                HStack {
                    Image(systemName: "terminal").foregroundStyle(Color.mist)
                    Text(name).font(.system(.body, design: .monospaced)); Spacer()
                    Toggle("Pause " + name, isOn: Binding(get: { model.activePolicy.commands.contains(name) }, set: { model.toggle(name, on: $0) }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }.padding(.horizontal, 15).frame(minHeight: 38)
                if name != model.availableCommands.last { Divider().padding(.leading, 43) }
            }
        }.disabled(model.locked)
        inputRow("Add a command", placeholder: "Command name", button: "Add") {
            let name = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Policy.validCommand(name) else { inputError = "Enter an executable name without spaces, paths or arguments."; return }
            model.toggle(name, on: true); entry = ""; inputError = nil
        }
    }

    @ViewBuilder var activity: some View {
        if let status = model.status {
            Surface {
                countRow("pause.fill", "Processes paused", status.count)
                if let network = status.network {
                    Divider().padding(.leading, 50)
                    countRow("globe", "Hostnames reviewed automatically", network.checked)
                    Divider().padding(.leading, 50)
                    countRow("hand.raised.fill", "Connections blocked", network.blocked)
                }
            }
            if status.phase == .failed { Text(status.message ?? "The session couldn’t start.").foregroundStyle(Color.mist) }
        }
    }
    private func countRow(_ icon: String, _ label: String, _ count: Int) -> some View {
        HStack(spacing: 12) {
            IconTile(symbol: icon); Text(label); Spacer()
            Text(count.formatted()).font(.title3.monospacedDigit())
        }.padding(14)
    }
    func inputRow(_ title: String, placeholder: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.headline)
            HStack {
                TextField(placeholder, text: $entry).textFieldStyle(.roundedBorder).onSubmit { if !entry.isEmpty { action() } }
                    .onChange(of: entry) { _, _ in inputError = nil }
                Button(button, action: action).disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.disabled(model.locked)
    }
}

private struct AppIcon: View {
    let id: String
    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 26, height: 26).accessibilityHidden(true)
        } else { IconTile(symbol: "app.fill", size: 25) }
    }
}
