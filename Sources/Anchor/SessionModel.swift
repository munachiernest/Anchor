import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AnchorCore

enum Page: String, CaseIterable, Identifiable {
    case focus = "Focus session", social = "Social media", network = "Network", apps = "Applications", cli = "Command line", activity = "Activity"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .focus: return "desktopcomputer"
        case .social: return "hand.raised.fill"
        case .network: return "globe"
        case .apps: return "square.stack.3d.up.fill"
        case .cli: return "terminal.fill"
        case .activity: return "waveform.path.ecg"
        }
    }
}

enum SessionKind: String, CaseIterable { case focus = "Focus", social = "Social", review = "Code review", negotiate = "Negotiate" }

@MainActor final class SessionModel: ObservableObject {
    @Published var page = Page.focus
    @Published var kind = SessionKind.focus
    @Published var goal = ""
    @Published var discussing = false
    @Published var workspace: AppRule?
    @Published private(set) var setup: ModerationSetup?
    @Published var policy: Policy {
        didSet { if persist, let data = try? JSONEncoder().encode(policy) { UserDefaults.standard.set(data, forKey: "policy") } }
    }
    @Published var socialSelection: [String] {
        didSet { if persist { UserDefaults.standard.set(socialSelection, forKey: "socialSelection") } }
    }
    @Published var blockSocialWithAI: Bool {
        didSet { if persist { UserDefaults.standard.set(blockSocialWithAI, forKey: "blockSocialWithAI") } }
    }
    @Published var minutes: Int {
        didSet { if persist { UserDefaults.standard.set(minutes, forKey: "minutes") } }
    }
    @Published var session: Session?
    @Published var status: GuardStatus?
    @Published var launching = false
    @Published var error: String?
    @Published var now = Date()
    private let persist: Bool
    private var timer: Timer?
    private var seenFailure: String?
    private var noticeHelper: Process?
    private var nextNoticeLaunch = Date.distantPast
    init(live: Bool = true) {
        persist = live
        policy = (UserDefaults.standard.data(forKey: "policy").flatMap { try? JSONDecoder().decode(Policy.self, from: $0) }) ?? Policy()
        socialSelection = UserDefaults.standard.stringArray(forKey: "socialSelection") ?? Catalog.defaultSocialNames
        blockSocialWithAI = UserDefaults.standard.bool(forKey: "blockSocialWithAI")
        let saved = UserDefaults.standard.integer(forKey: "minutes")
        minutes = (1...1440).contains(saved) ? saved : 25
        if live {
            refresh()
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        }
    }
    var locked: Bool { session != nil || launching }
    var activePolicy: Policy {
        if let session { return session.policy }
        var result = policy
        if kind == .social {
            result.blockAI = false
            result.blockedSocial = socialSelection
            result.apps = []
            result.commands = []
            result.reviewApp = nil
            result.moderated = nil
            result.mode = .providers
            return result
        }
        result.blockAI = true
        result.blockedSocial = blockSocialWithAI ? socialSelection : []
        result.reviewApp = kind == .focus ? nil : workspace
        result.moderated = kind == .negotiate ? true : nil
        if kind == .negotiate { result.mode = .providers }
        return result
    }
    var displayedKind: SessionKind {
        session.map { s in
            if s.policy.moderated == true { return .negotiate }
            if !s.policy.aiEnabled { return .social }
            return s.policy.reviewApp == nil ? .focus : .review
        } ?? kind
    }
    var remaining: String {
        let seconds = max(0, Int(ceil((session?.ends ?? now).timeIntervalSince(now))))
        return seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds/3600, seconds/60%60, seconds%60) : String(format: "%02d:%02d", seconds/60, seconds%60)
    }
    func refresh() {
        let current = try? Files.read(Session.self, Files.session)
        if session != current {
            session = current; setup = nil; discussing = false
            if let current, current.uid == getuid(), current.policy.moderated == true { setup = try? ModerationSetup.readPrivate(ModerationSetup.ownerFile(current), owner: getuid()) }
            noticeHelper = nil; nextNoticeLaunch = .distantPast
            if current == nil { goal = "" }
        }
        let latest = try? Files.read(GuardStatus.self, Files.status)
        let matching = latest?.id == session?.id || session == nil ? latest : nil
        if status != matching { status = matching }
        if let current, current.uid == getuid(), current.ends > Date(), current.requiresNotice != false,
           matching?.phase == .active || matching?.phase == .preparing, noticeHelper?.isRunning != true,
           Date() >= nextNoticeLaunch, !NoticeLease(current).ready {
            let helper = Process()
            helper.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/AnchorNotice.app/Contents/MacOS/AnchorNotice")
            helper.arguments = [current.id.uuidString, Bundle.main.bundleURL.path]
            nextNoticeLaunch = Date().addingTimeInterval(current.requiresNotice == nil ? 30 : 1)
            do { try helper.run(); noticeHelper = helper } catch { self.error = "Couldn’t open app pause notices." }
        }
        if let status, status.phase == .failed, seenFailure != status.id.uuidString,
           UserDefaults.standard.string(forKey: "lastFailure") != status.id.uuidString {
            seenFailure = status.id.uuidString; UserDefaults.standard.set(seenFailure, forKey: "lastFailure")
            error = status.message
        }
        if session != nil { now = Date() }
    }
    func start() {
        guard !locked else { return }
        guard let helper = Bundle.main.url(forAuxiliaryExecutable: "AnchorGuard") else { error = "Open the built Anchor.app to start a session."; return }
        let args: [String]
        var handoff: URL?
        do {
            let effective = activePolicy
            try effective.validate()
            if kind == .review && workspace == nil { throw AnchorError("Choose an app to review in.") }
            var input = [helper.path, "start", String(getuid()), String(minutes), try JSONEncoder().encode(effective).base64EncodedString()]
            if effective.moderated == true {
                let details = try ModerationSetup(goal: goal), url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try details.write(to: url); handoff = url; input.append(url.path)
            }
            args = input
        } catch { self.error = error.localizedDescription; return }
        launching = true
        Task {
            defer { if let handoff { try? FileManager.default.removeItem(at: handoff) } }
            do {
                try await Task.detached {
                    let script = """
                    on run argv
                        set shellCommand to ""
                        repeat with part in argv
                            set shellCommand to shellCommand & " " & quoted form of (contents of part)
                        end repeat
                        do shell script shellCommand with administrator privileges
                    end run
                    """
                    _ = try command("/usr/bin/osascript", ["-e", script] + args)
                }.value
            } catch {
                if !error.localizedDescription.contains("(-128)") && !error.localizedDescription.localizedCaseInsensitiveContains("user canceled") {
                    self.error = error.localizedDescription
                }
            }
            self.refresh(); self.launching = false
        }
    }
    var availableApps: [AppRule] {
        var seen = Set<String>()
        return (Catalog.apps + activePolicy.apps + [activePolicy.reviewApp].compactMap { $0 }).filter { seen.insert($0.bundleID).inserted }.sorted { $0.name < $1.name }
    }
    var availableCommands: [String] { Array(Set(Catalog.commands + activePolicy.commands)).sorted() }
    func toggle(_ app: AppRule, on: Bool) {
        guard !locked else { return }
        policy.apps.removeAll { $0.bundleID == app.bundleID }
        if on { policy.apps.append(app) }
    }
    func toggle(_ command: String, on: Bool) {
        guard !locked else { return }
        policy.commands.removeAll { $0 == command }
        if on { policy.commands.append(command) }
    }
    func toggleSocial(_ name: String, on: Bool) {
        guard !locked else { return }
        socialSelection.removeAll { $0 == name }
        if on { socialSelection.append(name) }
    }
    func chooseApp() -> AppRule? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]; panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Choose"; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, id != "app.anchor.focus" else {
            error = "Choose another application with a bundle identifier."; return nil
        }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? url.deletingPathExtension().lastPathComponent
        return AppRule(name, id)
    }
}
