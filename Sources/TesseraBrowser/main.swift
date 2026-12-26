import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = BrowserApp()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    // The app only holds its delegate weakly.
    withExtendedLifetime(delegate) { app.run() }
}
