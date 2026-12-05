import CoreGraphics

public struct HotkeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let command = HotkeyModifiers(rawValue: 1 << 0)
    public static let shift = HotkeyModifiers(rawValue: 1 << 1)
    public static let option = HotkeyModifiers(rawValue: 1 << 2)
    public static let control = HotkeyModifiers(rawValue: 1 << 3)

    /// Only the four real modifiers are read. Caps Lock, Fn and the numeric-pad flag that macOS adds to
    /// arrow and function keys must never affect matching.
    public init(flags: CGEventFlags) {
        var m: HotkeyModifiers = []
        if flags.contains(.maskCommand) { m.insert(.command) }
        if flags.contains(.maskShift) { m.insert(.shift) }
        if flags.contains(.maskAlternate) { m.insert(.option) }
        if flags.contains(.maskControl) { m.insert(.control) }
        self = m
    }
}

/// Physical US-ANSI key positions. A binding is stored by keycode, so a combo recorded on the "5" key
/// fires on that physical key whatever the active keyboard layout is.
public enum HotkeyKeyMap {
    public static let escapeKeyCode: UInt16 = 53

    static let nameToCode: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
        "o": 31, "u": 32, "i": 34, "p": 35, "return": 36, "l": 37, "j": 38, "k": 40,
        "n": 45, "m": 46, "space": 49,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
        "f9": 101, "f10": 109, "f11": 103, "f12": 111,
        // Escape is deliberately absent: it cancels recording.
        "-": 27, "=": 24, "[": 33, "]": 30, "\\": 42, ";": 41, "'": 39,
        ",": 43, ".": 47, "/": 44, "`": 50,
        "tab": 48, "delete": 51, "forwarddelete": 117,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "home": 115, "end": 119, "pageup": 116, "pagedown": 121
    ]

    static let codeToName: [UInt16: String] = {
        var d: [UInt16: String] = [:]
        for (name, code) in nameToCode { d[code] = name }
        return d
    }()

    public static func code(for name: String) -> UInt16? { nameToCode[name.lowercased()] }
    public static func name(for code: UInt16) -> String? { codeToName[code] }
}

public struct Hotkey: Equatable, Hashable, Sendable {
    public var modifiers: HotkeyModifiers
    public var keyCode: UInt16

    public init(modifiers: HotkeyModifiers, keyCode: UInt16) {
        self.modifiers = modifiers
        self.keyCode = keyCode
    }

    public static let defaultCapture = Hotkey(modifiers: [.command, .shift], keyCode: 23)
    /// Cmd+Shift+6: next to the capture shortcut. macOS uses it only for a Touch Bar screenshot.
    public static let defaultOpenEditor = Hotkey(modifiers: [.command, .shift], keyCode: 22)

    static let functionKeyCodes: Set<UInt16> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]

    /// The tap swallows a bound key system-wide, so a bare letter or Space would stop working everywhere.
    /// Only function keys may be bound without a modifier. The key must also be one the map knows, so
    /// that the stored form always parses back.
    public var isValid: Bool {
        guard HotkeyKeyMap.name(for: keyCode) != nil else { return false }
        return !modifiers.isEmpty || Hotkey.functionKeyCodes.contains(keyCode)
    }

    private static let modifierLabels: [(HotkeyModifiers, String, String)] = [
        (.control, "Ctrl", "\u{2303}"), (.option, "Opt", "\u{2325}"),
        (.shift, "Shift", "\u{21E7}"), (.command, "Cmd", "\u{2318}")
    ]

    /// Stable stored form, for example "Cmd+Shift+5".
    public var serialized: String {
        var parts = Hotkey.modifierLabels.reversed().filter { modifiers.contains($0.0) }.map(\.1)
        parts.append(Hotkey.keyName(keyCode))
        return parts.joined(separator: "+")
    }

    /// Menu-style form in the standard macOS modifier order, for example the command-shift-5 glyphs.
    public var displayString: String {
        let mods = Hotkey.modifierLabels.filter { modifiers.contains($0.0) }.map(\.2).joined()
        return mods + Hotkey.keyName(keyCode)
    }

    private static func keyName(_ code: UInt16) -> String {
        guard let name = HotkeyKeyMap.name(for: code) else { return "Key \(code)" }
        switch name {
        case "forwarddelete": return "Forward Delete"
        case "pageup": return "Page Up"
        case "pagedown": return "Page Down"
        default: return name.count == 1 ? name.uppercased() : name.capitalized
        }
    }

    public static func parse(_ string: String) -> Hotkey? {
        var mods: HotkeyModifiers = []
        var keyCode: UInt16?
        let parts = string.split(separator: "+", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        guard !parts.isEmpty else { return nil }
        for token in parts {
            switch token {
            case "cmd", "command": mods.insert(.command)
            case "shift": mods.insert(.shift)
            case "opt", "option", "alt": mods.insert(.option)
            case "ctrl", "control": mods.insert(.control)
            default:
                guard keyCode == nil else { return nil }
                guard let code = HotkeyKeyMap.code(for: token.replacingOccurrences(of: " ", with: "")) else { return nil }
                keyCode = code
            }
        }
        guard let keyCode else { return nil }
        let hotkey = Hotkey(modifiers: mods, keyCode: keyCode)
        return hotkey.isValid ? hotkey : nil
    }
}
