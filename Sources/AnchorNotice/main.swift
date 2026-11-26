import AppKit
import Darwin

guard CommandLine.arguments.count == 3, let id = UUID(uuidString: CommandLine.arguments[1]), geteuid() != 0 else { exit(1) }
MainActor.assumeIsolated {
    let application = NSApplication.shared, observer = PauseObserver(id, URL(fileURLWithPath: CommandLine.arguments[2]))
    application.setActivationPolicy(.accessory); application.delegate = observer
    withExtendedLifetime(observer) { application.run() }
}
