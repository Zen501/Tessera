import Foundation

public struct Modifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let shift = Modifiers(rawValue: 1)
    public static let control = Modifiers(rawValue: 2)
    public static let option = Modifiers(rawValue: 4)
    public static let command = Modifiers(rawValue: 8)

    /// Accepts Hyprland and Mac names: "ALT SHIFT", "SUPER+CTRL", "Option_Shift".
    /// Returns nil when a word isn't a modifier.
    public init?(parsing text: String) {
        var result: Modifiers = []
        for word in text.uppercased().split(whereSeparator: { " +_&".contains($0) }) {
            switch word {
            case "SHIFT": result.insert(.shift)
            case "CTRL", "CONTROL": result.insert(.control)
            case "ALT", "OPT", "OPTION", "MOD1": result.insert(.option)
            case "SUPER", "CMD", "COMMAND", "WIN", "MOD4": result.insert(.command)
            default: return nil
            }
        }
        self = result
    }

    public var symbols: String {
        (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "")
            + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
    }
}

/// Virtual key codes are physical positions, so binds keep working on any keyboard layout,
/// Arabic included.
public enum KeyCodes {
    public static let table: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11,
        "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35,
        "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
        "equal": 24, "minus": 27, "bracketright": 30, "bracketleft": 33, "apostrophe": 39,
        "semicolon": 41, "backslash": 42, "comma": 43, "slash": 44, "period": 47, "grave": 50,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "backspace": 51, "escape": 53, "delete": 117,
        "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
        "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]
    public static func code(for name: String) -> UInt16? { table[name.lowercased()] }
}
