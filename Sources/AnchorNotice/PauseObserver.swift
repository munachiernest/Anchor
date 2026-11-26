import AnchorCore
import AppKit
import SwiftUI
import Darwin

// A separate, unprivileged accessory process: a stopped app cannot paint its own notice.
private struct Notice: View {
    let app: NSRunningApplication, session: Session, openAnchor: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 36, height: 36) }; Spacer(); Label("Anchor", systemImage: "pause.circle").font(.callout.weight(.medium)) }
            Text("\(app.localizedName ?? "App") is paused.").font(.system(size: 29, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            Text("You can pick up here at \(session.ends.formatted(date: .omitted, time: .shortened)).").foregroundStyle(.white.opacity(0.88))
            Button("Open Anchor", action: openAnchor).controlSize(.large).padding(.top, 7)
        }.padding(25).frame(maxWidth: 355, alignment: .leading).foregroundStyle(.white).preferredColorScheme(.dark)
        .background(LinearGradient(colors: [color(AnchorPalette.plum), color(AnchorPalette.indigo), color(AnchorPalette.midnight)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 20))
    }
    private func color(_ rgb: Int) -> Color { Color(red: Double(rgb >> 16)/255, green: Double((rgb >> 8) & 255)/255, blue: Double(rgb & 255)/255) }
}

@MainActor final class PauseObserver: NSObject, NSApplicationDelegate {
    let sessionID: UUID, anchor: URL, folder: URL
    private var lease: FileHandle?, timer: Timer?
    private var panels: [Int: NSPanel] = [:]
    init(_ sessionID: UUID, _ anchor: URL, folder: URL = Files.folder) { self.sessionID = sessionID; self.anchor = anchor; self.folder = folder }
    func applicationDidFinishLaunching(_ note: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        let tick = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        timer = tick; RunLoop.main.add(tick, forMode: .common)
        refresh()
    }
    @objc func refresh() {
        guard let session = try? Files.read(Session.self, folder.appendingPathComponent("session.json")), session.id == sessionID, session.uid == getuid(), session.ends > Date() else { NSApp.terminate(nil); return }
        if session.requiresNotice == true, lease == nil {
            lease = NoticeLease(session, folder: folder).claim()
            guard lease != nil else { NSApp.terminate(nil); return }
        }
        var keep = Set<Int>()
        defer { for key in Set(panels.keys).subtracting(keep) { panels.removeValue(forKey: key)?.orderOut(nil) } }
        guard let state = try? Files.read(GuardStatus.self, folder.appendingPathComponent("status.json")), state.id == sessionID,
              state.phase == .active, let stopped = state.pausedProcesses, !stopped.isEmpty else { return }
        let pids = Set(stopped.map(\.pid))
        func pausedApp(_ pid: pid_t) -> NSRunningApplication? {
            guard pids.contains(pid), let identity = ProcessIdentity.stopped(pid), stopped.contains(identity) else { return nil }
            return NSRunningApplication(processIdentifier: pid)
        }
        // A suspended Electron app may never finish activation. Use WindowServer's visible
        // window IDs and bounds, not its window titles, pixels, or Accessibility events.
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var previous: Int?, covered = Set<pid_t>()
        for row in windows where row[kCGWindowLayer as String] as? Int == 0 {
            guard let number = row[kCGWindowNumber as String] as? Int else { continue }; defer { previous = number }
            guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, let app = pausedApp(pid),
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary, var frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width >= 160, frame.height >= 90, let top = NSScreen.screens.first?.frame.maxY else { continue }
            frame.origin.y = top - frame.maxY
            keep.insert(number); covered.insert(pid)
            let panel = panels[number] ?? makePanel(app, session, shield: true)
            panels[number] = panel
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            // Stay directly above this window, *below* other apps that cover it.
            if !panel.isVisible || previous != panel.windowNumber { panel.order(.above, relativeTo: number) }
        }
        if let front = NSWorkspace.shared.frontmostApplication, !covered.contains(front.processIdentifier), let app = pausedApp(front.processIdentifier), let screen = NSScreen.main {
            let key = -Int(app.processIdentifier); keep.insert(key)
            let panel = panels[key] ?? makePanel(app, session, shield: false); panels[key] = panel
            if !panel.isVisible {
                panel.setContentSize(.init(width: 355, height: 235)); panel.setFrameOrigin(.init(x: screen.visibleFrame.midX-177, y: screen.visibleFrame.midY-118)); panel.orderFrontRegardless()
            }
        }
    }
    private func makePanel(_ app: NSRunningApplication, _ session: Session, shield: Bool) -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hidesOnDeactivate = false; panel.hasShadow = !shield
        panel.level = shield ? .normal : .floating; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: ZStack {
            if shield { RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.48)) }
            ViewThatFits(in: .vertical) {
                Notice(app: app, session: session) { [anchor] in NSWorkspace.shared.openApplication(at: anchor, configuration: .init()) { _, _ in } }.fixedSize(horizontal: false, vertical: true)
                Label("App paused by Anchor", systemImage: "pause.circle.fill").padding(10).background(.regularMaterial, in: Capsule())
            }.padding(10)
        }.preferredColorScheme(.dark))
        return panel
    }
}
