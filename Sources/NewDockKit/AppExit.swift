import AppKit

/// Quits an app and notices when it doesn't, usually because it's asking whether to save something.
@MainActor
public enum AppExit {
    public static var onStuck: (NSRunningApplication) -> Void = { _ in }

    /// Says which app, so there's no doubt before it's gone.
    public static func title(_ app: NSRunningApplication?) -> String {
        guard let name = app?.localizedName, !name.isEmpty else { return "Quit" }
        return PopMenu.shared.translate("Quit %@").replacingOccurrences(of: "%@", with: name)
    }

    public static func quit(_ app: NSRunningApplication?) {
        guard let app else { return }
        _ = app.terminate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { if !app.isTerminated { onStuck(app) } }
    }
}
