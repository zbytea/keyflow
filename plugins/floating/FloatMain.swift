import AppKit

@main
struct FloatMain {
    @MainActor static func main() {
        guard CommandLine.arguments.count == 2, let pid = pid_t(CommandLine.arguments[1]),
              let desktop = NSRunningApplication(processIdentifier:pid),
              desktop.bundleIdentifier == FloatBridge.bundle else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controller = FloatController(desktop)
        guard controller.register() else { return }
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}
