import AppKit
import Carbon

/// The keyboard language indicator (like "ENG" on Windows) with the macOS input menu.
@MainActor
final class InputSourceMonitor: ObservableObject {
    struct Source: Identifiable {
        let id: String
        let name: String
        let language: String
        let ref: TISInputSource
    }

    @Published private(set) var current: Source?
    @Published private(set) var sources: [Source] = []

    private var observer: NSObjectProtocol?

    init() {
        reload()
        observer = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
    }

    func reload() {
        let filter = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as Any,
                      kTISPropertyInputSourceIsSelectCapable as String: true] as CFDictionary
        let list = (TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource]) ?? []
        sources = list.compactMap(Self.make).filter { !$0.id.contains("CharacterPalette") && !$0.id.contains("Emoji") }
        if let cur = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() {
            current = Self.make(cur)
        }
    }

    func select(_ source: Source) {
        TISSelectInputSource(source.ref)
        reload()
    }

    /// Switch to the next language (like Win + Space).
    func selectNext() {
        guard !sources.isEmpty else { return }
        let i = sources.firstIndex { $0.id == current?.id } ?? -1
        select(sources[(i + 1) % sources.count])
    }

    // MARK: Labels

    /// Short label: a letter ("A", "ع") or a code ("ENG", "ARA").
    static func label(for source: Source?, code: Bool) -> String {
        guard let source else { return code ? "—" : "?" }
        let lang = String(source.language.prefix(2)).lowercased()
        if code {
            let codes = ["en": "ENG", "ar": "ARA", "fr": "FRA", "de": "DEU", "es": "ESP", "it": "ITA",
                         "ru": "RUS", "he": "HEB", "fa": "FAS", "ur": "URD", "tr": "TUR", "ja": "JPN",
                         "zh": "CHN", "ko": "KOR", "pt": "POR", "nl": "NLD", "hi": "HIN", "el": "ELL",
                         "uk": "UKR", "th": "THA", "vi": "VIE", "id": "IND", "pl": "POL", "sv": "SWE"]
            return codes[lang] ?? lang.uppercased()
        }
        let letters = ["ar": "ع", "fa": "ف", "ur": "ا", "he": "א", "ru": "Р", "uk": "У", "el": "Α",
                       "ja": "あ", "zh": "中", "ko": "한", "th": "ก", "hi": "अ", "en": "A"]
        if let l = letters[lang] { return l }
        return String(source.name.prefix(1)).uppercased()
    }

    private static func make(_ ref: TISInputSource) -> Source? {
        guard let id: String = property(ref, kTISPropertyInputSourceID) else { return nil }
        let type: String? = property(ref, kTISPropertyInputSourceType)
        guard type == (kTISTypeKeyboardLayout as String) || type == (kTISTypeKeyboardInputMode as String) else { return nil }
        let name: String = property(ref, kTISPropertyLocalizedName) ?? id
        let langs: [String] = property(ref, kTISPropertyInputSourceLanguages) ?? []
        return Source(id: id, name: name, language: langs.first ?? "en", ref: ref)
    }

    private static func property<T>(_ source: TISInputSource, _ key: CFString) -> T? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue() as? T
    }

    // MARK: Menu (same as the macOS input menu)

    func showMenu(code: Bool) { PopMenu.shared.show(menu) }

    var menu: [MenuEntry] {
        sources.map { source in
            MenuEntry(source.name, image: Self.badge(Self.label(for: source, code: false)), on: source.id == current?.id) { [weak self] in self?.select(source) }
        } + [
            .separator,
            MenuEntry("Show Emoji & Symbols", symbol: "face.smiling") { NSApp.orderFrontCharacterPalette(nil) },
            MenuEntry("Open Keyboard Settings…", symbol: "keyboard") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            },
        ]
    }

    /// Little rounded square with a letter, like the macOS menu.
    static func badge(_ text: String) -> NSImage {
        let size = NSSize(width: 18, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 3.5, yRadius: 3.5).fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .bold),
                .foregroundColor: NSColor.windowBackgroundColor,
            ]
            let str = NSAttributedString(string: text, attributes: attrs)
            let s = str.size()
            str.draw(at: NSPoint(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2))
            return true
        }
        return image
    }
}

/// NSMenuItem that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { handler() }
}
