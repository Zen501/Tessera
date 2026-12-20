import AppKit

let words = Array(CommandLine.arguments.dropFirst())
if words.first == LockGuard.command { exit(LockGuard.run()) }
if let first = words.first, RemoteControl.commands.contains(first) {
    exit(RemoteControl.runClient(words))
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let controller = AppController()
    app.delegate = controller
    app.setActivationPolicy(.regular)
    // The app only holds its delegate weakly.
    withExtendedLifetime(controller) { app.run() }
}
