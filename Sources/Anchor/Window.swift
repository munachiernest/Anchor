import SwiftUI
import AnchorCore

struct AnchorWindow: View {
    @ObservedObject var model: SessionModel
    @State private var confirm = false
    var body: some View {
        ZStack {
            Aurora()
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach([Page.focus, .social, .network, .apps, .cli]) { nav($0) }
                    Spacer()
                    nav(.activity)
                }
                .padding(.horizontal, 13).padding(.top, 59).padding(.bottom, 22)
                .frame(width: 204).background(.white.opacity(0.029))
                ZStack {
                    if model.page == .focus { FocusPage(model: model, confirm: $confirm) }
                    else { RulesPage(model: model).id(model.page) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }.ignoresSafeArea()
        }
        .frame(minWidth: 850, minHeight: 535).foregroundStyle(.white).preferredColorScheme(.dark)
        .tint(Color(rgb: 0xbd76ed))
        .sheet(isPresented: $confirm) { ConfirmSession(model: model) { confirm = false } }
        .alert("Anchor needs your attention", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
        .onOpenURL { url in
            guard url.scheme == "anchor", ["session", "negotiate"].contains(url.host) else { return }
            model.refresh(); model.page = .focus; NSApp.activate(ignoringOtherApps: true)
            if url.host == "negotiate", model.setup != nil, model.status?.phase == .active { model.discussing = true }
        }
    }
    private func nav(_ page: Page) -> some View {
        let selected = model.page == page
        return Button { model.page = page } label: {
            HStack(spacing: 13) {
                Image(systemName: page.symbol).symbolRenderingMode(.hierarchical)
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(selected ? Color(rgb: 0xf9bee8) : Color(rgb: 0xd1ade8))
                    .frame(width: 22).accessibilityHidden(true)
                Text(page.rawValue).font(.system(size: 13, weight: selected ? .semibold : .medium))
                Spacer()
            }
            .padding(.horizontal, 14).frame(height: 41)
            .background(selected ? AnyShapeStyle(LinearGradient(colors: [.white.opacity(0.19), .white.opacity(0.075)], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(Color.clear), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct FocusPage: View {
    @ObservedObject var model: SessionModel
    @Binding var confirm: Bool
    @State private var duration = false
    @State private var overriding = false
    var phase: GuardStatus.Phase? { model.session != nil ? model.status?.phase ?? .preparing : nil }
    var title: String {
        switch phase {
        case .active: return model.remaining
        case .preparing: return "Getting ready"
        case .restoring: return "Restoring access"
        default:
            switch model.displayedKind {
            case .focus: return "Non-AI focus"
            case .social: return "Social detox"
            default: return model.displayedKind.rawValue
            }
        }
    }
    var subtitle: String {
        switch phase {
        case .active: return model.setup?.goal ?? (model.status?.network?.unavailable == true ? "Microsoft Decision is unavailable. Unfamiliar sites are blocked." : "Time left in your focus session.")
        case .preparing: return "Applying your network and tool settings."
        case .restoring: return "Resuming your tools and reconnecting your Mac."
        default:
            switch model.kind {
            case .focus: return "Pause AI tools for a while. Pick up where you left off when the timer ends."
            case .social: return "Block X, Instagram, TikTok and feeds. Unblocking early is an unskippable roast."
            case .review: return "Keep your editor open for the diff. Give the AI tools a break."
            case .negotiate: return "Set one task. Ask for help that moves it forward."
            }
        }
    }
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                HStack(spacing: geo.size.width * 0.052) {
                    Monitor().frame(width: geo.size.width * 0.36)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.system(size: phase == .active ? 50 : 36, weight: .light))
                            .monospacedDigit().lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Text(subtitle).font(.system(size: 15)).foregroundStyle(Color.mist).lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 8).padding(.bottom, 24)
                        VStack(alignment: .leading, spacing: 14) {
                            if let session = model.session {
                                item("clock.fill", "Until " + session.ends.formatted(date: .omitted, time: .shortened)) {}
                                    .disabled(true)
                            } else {
                                item("timer", "\(model.minutes) minutes", editable: true) { duration = true }
                                    .popover(isPresented: $duration) { DurationPicker(model: model) { duration = false } }
                            }
                            if model.displayedKind == .social {
                                let count = model.activePolicy.socialEnabled.count
                                item("hand.raised.fill", "\(count) social platform\(count == 1 ? "" : "s") blocked", editable: true) { model.page = .social }
                                item("flame.fill", "Unskippable roast on early exit", editable: false) {}
                                    .disabled(true)
                            } else {
                                item("network", model.activePolicy.mode.title, editable: true) { model.page = .network }
                                if phase == .active, model.setup != nil {
                                    item("bubble.left.and.bubble.right", "Open Negotiate", editable: true) { model.discussing = true }
                                } else if model.displayedKind != .focus && model.session == nil {
                                    item("macwindow", model.workspace?.name ?? (model.kind == .review ? "Choose review app…" : "Keep an app open…"), editable: true) { if let app = model.chooseApp() { model.workspace = app } }
                                } else {
                                    let counts = "\(model.activePolicy.apps.count) apps · \(model.activePolicy.commands.count) commands"
                                    item("pause.fill", phase == .active ? "\(model.status?.count ?? 0) processes paused" : counts, editable: true) { model.page = .apps }
                                }
                            }
                        }
                    }.frame(width: geo.size.width * 0.43, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 40)
                if !model.locked {
                    Picker("Session type", selection: $model.kind) {
                        ForEach(SessionKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 360)
                    .padding(.top, 48).frame(maxHeight: .infinity, alignment: .top)
                }
                Group {
                    if let session = model.session, phase == .preparing || phase == .active {
                        Button("End session early…") { overriding = true }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                            .sheet(isPresented: $overriding) {
                                UnblockGauntletView(session: session, remaining: model.remaining) { overriding = false }
                            }
                    } else if model.launching || phase == .restoring {
                        ProgressView().controlSize(.large).frame(width: 83, height: 83)

                    } else {
                        Orb(label: "Start") { confirm = true }
                    }
                }.padding(.bottom, 18)
            }
        }
        .sheet(isPresented: $model.discussing) { if let setup = model.setup { NegotiateDesk(setup: setup) } }
    }
    func item(_ icon: String, _ label: String, editable: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconTile(symbol: icon)
                Text(label).font(.system(size: 14, weight: .medium))
                if editable { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.48)) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct DurationPicker: View {
    @ObservedObject var model: SessionModel
    let close: () -> Void
    @State private var value = ""
    var valid: Int? { Int(value).flatMap { (1...1440).contains($0) ? $0 : nil } }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Session length").font(.headline)
            HStack {
                ForEach([15,25,50,90], id: \.self) { n in
                    Button("\(n)m") { model.minutes = n; close() }
                }
            }
            HStack {
                TextField("Minutes", text: $value).frame(width: 67).onSubmit { apply() }
                Text("minutes").foregroundStyle(.secondary)
                Spacer(); Button("Set") { apply() }.disabled(valid == nil)
            }
            if valid == nil { Text("Enter 1–1,440 minutes.").font(.caption) }
        }.padding(19).frame(width: 264).onAppear { value = String(model.minutes) }
    }
    func apply() { if let valid { model.minutes = valid; close() } }
}

struct ConfirmSession: View {
    @ObservedObject var model: SessionModel
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            IconTile(symbol: "timer", size: 39)
            Text(model.kind == .negotiate ? "Negotiate for \(model.minutes) minutes" : "Start a \(model.minutes)-minute session?").font(.title2.weight(.medium))
            if model.kind == .negotiate {
                Text("What do you want to finish?").font(.headline)
                TextField("Test how my app tags support tickets", text: $model.goal, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...4)
                Text("Microsoft Decision reviews your task, messages and explanations. Requests it approves can go to OpenAI.").foregroundStyle(Color.mist)
            }
            if model.kind == .review || model.kind == .negotiate {
                HStack { Text(model.workspace?.name ?? "Workspace app"); Spacer(); Button("Choose…") { if let app = model.chooseApp() { model.workspace = app } }; if model.kind == .negotiate && model.workspace != nil { Button("Clear") { model.workspace = nil } } }
            }
            if model.kind == .social {
                Text("Selected social media sites (\(model.activePolicy.socialEnabled.count)) will be blocked deterministically until the timer ends. Your AI and dev tools stay available.")
                Text("Trying to end early triggers the unskippable 5-stage roast gauntlet.")
                    .foregroundStyle(Color.mist)
            } else {
                Text(model.activePolicy.mode == .offline
                     ? "Offline will disconnect this Mac from the network, including ongoing calls and transfers."
                      : "Microsoft Decision checks unfamiliar website names. Apps that skip the web proxy lose direct network access.")
                Text(model.activePolicy.reviewApp.map { "\($0.name) stays open. Other selected tools pause until the timer ends." } ?? "Selected apps and commands pause until the timer ends, even if you quit Anchor.")
            }
            HStack { Spacer(); Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Start session") { close(); model.start() }.keyboardShortcut(.defaultAction)
                    .disabled((model.kind == .review && model.workspace == nil) || (model.kind == .negotiate && !ModerationSetup.validGoal(model.goal)) || (model.kind == .social && model.activePolicy.socialEnabled.isEmpty))
            }.padding(.top, 6)
        }.padding(28).frame(width: 430).fixedSize(horizontal: false, vertical: true).foregroundStyle(.white).background(Aurora()).preferredColorScheme(.dark)
    }
}
