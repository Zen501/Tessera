import AppKit
import Combine
import Foundation

/// View-local state that builds without Xcode's macro plugins.
final class Local<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

@MainActor
@discardableResult
func every(_ seconds: TimeInterval, _ body: @escaping @MainActor () -> Void) -> Timer {
    let timer = Timer(timeInterval: seconds, repeats: true) { _ in MainActor.assumeIsolated { body() } }
    RunLoop.main.add(timer, forMode: .common)
    return timer
}

@MainActor
func after(_ seconds: TimeInterval, _ body: @escaping @MainActor () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { body() } }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(_ title: String, symbol: String? = nil, on: Bool = false, _ run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = on ? .on : .off
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { let run = run; MainActor.assumeIsolated { run() } }
}
