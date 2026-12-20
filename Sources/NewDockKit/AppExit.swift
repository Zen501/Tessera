import AppKit

/// Quits an app and notices when it doesn't, usually because it's asking whether to save something.
@MainActor
public enum AppExit {
    public static var onStuck: (NSRunningApplication) -> Void = { _ in }

    public static func quit(_ app: NSRunningApplication?) {
        guard let app else { return }
        _ = app.terminate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { if !app.isTerminated { onStuck(app) } }
    }
}
