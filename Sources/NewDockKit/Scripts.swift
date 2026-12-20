import AppKit
import SwiftUI

/// A command you can run from the taskbar (e.g. fastfetch in your terminal).
struct ScriptShortcut: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var command: String
    var symbol: String = "terminal"
    var inTerminal = true      // false = run quietly in the background
    var pinned = false         // show as its own taskbar button

    static let defaults: [ScriptShortcut] = [
        ScriptShortcut(name: "fastfetch",
                       command: "command -v fastfetch >/dev/null 2>&1 || brew install fastfetch; fastfetch",
                       symbol: "terminal.fill", pinned: true),
        ScriptShortcut(name: "Activity (btop / top)",
                       command: "command -v btop >/dev/null 2>&1 && btop || top -o cpu",
                       symbol: "chart.bar.xaxis"),
        ScriptShortcut(name: "Update Homebrew",
                       command: "brew update && brew upgrade && brew cleanup",
                       symbol: "shippingbox.fill"),
        ScriptShortcut(name: "My IP address",
                       command: "echo \"Local:  $(ipconfig getifaddr en0)\"; echo \"Public: $(curl -s https://ifconfig.me)\"",
                       symbol: "network"),
        ScriptShortcut(name: "Open home in terminal",
                       command: "cd ~ && ls -la",
                       symbol: "house.fill"),
    ]
}

enum TerminalApp: String, CaseIterable, Identifiable {
    case terminal, iterm, kitty, ghostty
    var id: String { rawValue }
    var title: String {
        switch self {
        case .terminal: return "Terminal"
        case .iterm:    return "iTerm"
        case .kitty:    return "kitty"
        case .ghostty:  return "Ghostty"
        }
    }
    var bundleID: String {
        switch self {
        case .terminal: return "com.apple.Terminal"
        case .iterm:    return "com.googlecode.iterm2"
        case .kitty:    return "net.kovidgoyal.kitty"
        case .ghostty:  return "com.mitchellh.ghostty"
        }
    }
    var isInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil }
}

enum ScriptRunner {
    private static var shell: String { ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh" }

    @MainActor static func run(_ script: ScriptShortcut, terminal: TerminalApp) {
        let cmd = script.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        guard script.inTerminal else {
            // Quiet: run with your login shell so Homebrew etc. are on the PATH
            let p = Process()
            p.executableURL = URL(fileURLWithPath: shell)
            p.arguments = ["-l", "-c", cmd]
            try? p.run()
            return
        }
        let app = terminal.isInstalled ? terminal : .terminal
        switch app {
        case .terminal:
            appleScript("""
            tell application "Terminal"
                activate
                do script "\(escape(cmd))"
            end tell
            """)
        case .iterm:
            appleScript("""
            tell application "iTerm"
                activate
                set w to (create window with default profile)
                tell current session of w to write text "\(escape(cmd))"
            end tell
            """)
        case .kitty:
            open(["-na", "kitty", "--args", "--hold", shell, "-l", "-c", cmd])
        case .ghostty:
            open(["-na", "Ghostty", "--args", "-e", shell, "-l", "-c", "\(cmd); exec \(shell) -l"])
        }
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    @MainActor private static func appleScript(_ source: String) {
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error { NSLog("NewDock script error: \(error)") }
    }

    private static func open(_ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = args
        try? p.run()
    }

    /// Menu of all scripts, shown from the taskbar's terminal button.
    @MainActor static func showMenu(settings: TaskbarSettings, openSettings: @escaping () -> Void) {
        var menu: [MenuEntry] = [.header("Scripts · \(settings.terminalApp.title)")]
        for script in settings.scripts {
            menu.append(MenuEntry(script.name, symbol: script.symbol) { run(script, terminal: settings.terminalApp) })
        }
        menu.append(.separator)
        menu.append(MenuEntry("Open \(settings.terminalApp.title)", symbol: "terminal") {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: settings.terminalApp.bundleID) {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
        })
        menu.append(MenuEntry("Add or edit scripts…", symbol: "pencil") { openSettings() })
        PopMenu.shared.show(menu)
    }
}

/// Settings editor for scripts.
struct ScriptsEditor: View {
    @ObservedObject var settings: TaskbarSettings

    var body: some View {
        Toggle("Scripts button on the taskbar", isOn: $settings.showScriptsButton)
        Picker("Open scripts in", selection: $settings.terminalApp) {
            ForEach(TerminalApp.allCases) { app in
                Text(app.title + (app.isInstalled ? "" : " (not installed)")).tag(app)
            }
        }

        ForEach($settings.scripts) { $script in
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: NSImage(systemSymbolName: script.symbol, accessibilityDescription: nil) == nil
                          ? "questionmark.square" : script.symbol)
                        .frame(width: 22)
                        .foregroundStyle(settings.vividAccent)
                    TextField("Name", text: $script.name)
                        .textFieldStyle(.roundedBorder)
                    TextField("SF Symbol", text: $script.symbol)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)
                        .help("Any SF Symbol name, e.g. terminal, bolt.fill, gamecontroller")
                }
                TextField("Command, e.g. fastfetch", text: $script.command)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                HStack {
                    Toggle("Open in terminal", isOn: $script.inTerminal).toggleStyle(.checkbox)
                    Toggle("Pin to taskbar", isOn: $script.pinned).toggleStyle(.checkbox)
                    Spacer()
                    Button("Run") { ScriptRunner.run(script, terminal: settings.terminalApp) }
                    Button(role: .destructive) {
                        settings.scripts.removeAll { $0.id == script.id }
                    } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                }
                .font(.system(size: 11))
            }
            .padding(.vertical, 4)
        }

        HStack {
            Button {
                settings.scripts.append(ScriptShortcut(name: "New script", command: "echo Hello from NewDock"))
            } label: { Label("Add script", systemImage: "plus") }
            Spacer()
            Button("Restore examples") { settings.scripts = ScriptShortcut.defaults }
        }
    }
}
