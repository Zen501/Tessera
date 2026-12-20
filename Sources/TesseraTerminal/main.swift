import AppKit
import Foundation

// The same program under another name: the installer links `tesserafetch` to it.
let words = Array(CommandLine.arguments.dropFirst())
if (CommandLine.arguments.first.map { ($0 as NSString).lastPathComponent }) == Fetch.command { exit(Fetch.run(words)) }
if words.first == "fetch" { exit(Fetch.run(Array(words.dropFirst()))) }

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = TerminalApp()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    // The app only holds its delegate weakly.
    withExtendedLifetime(delegate) { app.run() }
}
