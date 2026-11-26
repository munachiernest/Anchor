import SwiftUI
import AppKit

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        NSApplication.shared.windows.first?.isMovableByWindowBackground = true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main struct AnchorApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @StateObject private var model = SessionModel()
    var body: some Scene {
        Window("Anchor", id: "anchor") { AnchorWindow(model: model) }
            .windowStyle(.hiddenTitleBar).defaultSize(width: 1024, height: 625)
            .windowResizability(.contentMinSize)
    }
}
