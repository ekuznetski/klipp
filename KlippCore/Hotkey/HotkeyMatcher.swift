import Foundation

/// Decides, event by event, whether the event tap should swallow a key event and whether the hotkey fires.
/// Pure state machine so the swallowing rules can be tested without a real tap.
public struct HotkeyMatcher: Sendable {
    public enum Phase: Equatable, Sendable {
        case keyDown(isRepeat: Bool)
        case keyUp
    }

    public struct Verdict: Equatable, Sendable {
        public var consume: Bool
        public var fire: Bool
        public static let pass = Verdict(consume: false, fire: false)
    }

    /// Last-resort net against a keyUp that never arrived: a stuck "pressed" flag would keep swallowing
    /// the bare key. A real capture press is far shorter than this. The hardware key state cannot be
    /// asked instead, because the swallowed keyDown never reaches the session.
    public static let maxHold: TimeInterval = 10

    public var hotkey: Hotkey? {
        didSet { if hotkey != oldValue { reset() } }
    }
    private var pressed = false
    private var pressedAt: TimeInterval = 0

    public init(hotkey: Hotkey? = nil) { self.hotkey = hotkey }

    /// Forget a held key, for example after macOS disabled the tap and key-up events may have been lost.
    public mutating func reset() { pressed = false }

    public mutating func process(_ phase: Phase, keyCode: UInt16, modifiers: HotkeyModifiers,
                                 now: TimeInterval) -> Verdict {
        if pressed, now - pressedAt > Self.maxHold { reset() }
        guard let hotkey, hotkey.isValid, keyCode == hotkey.keyCode else { return .pass }
        let modsMatch = modifiers == hotkey.modifiers

        switch phase {
        case .keyDown(let isRepeat):
            if modsMatch {
                // Auto-repeat is never a new press: after reset() the key may still be under the finger.
                if !pressed && !isRepeat {
                    pressed = true
                    pressedAt = now
                    return Verdict(consume: true, fire: true)
                }
                return Verdict(consume: true, fire: false)
            }
            // A modifier was released while the key is held: the system now repeats the bare character.
            // Keep swallowing it until the real keyUp so the digit does not leak into the focused app.
            return pressed ? Verdict(consume: true, fire: false) : .pass
        case .keyUp:
            guard pressed else { return .pass }
            pressed = false
            return Verdict(consume: true, fire: false)
        }
    }
}

public enum HotkeyRecorder {
    public enum Outcome: Equatable, Sendable {
        case cancelled
        case recorded(Hotkey)
        /// A key with no modifier, or one outside the key map. The UI says so instead of looking frozen.
        case unsupported
    }

    public static func evaluate(keyCode: UInt16, modifiers: HotkeyModifiers) -> Outcome {
        if keyCode == HotkeyKeyMap.escapeKeyCode, modifiers.isEmpty { return .cancelled }
        let hotkey = Hotkey(modifiers: modifiers, keyCode: keyCode)
        return hotkey.isValid ? .recorded(hotkey) : .unsupported
    }
}

public struct HotkeyStore {
    public static let key = "captureHotkey"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func load() -> Hotkey {
        defaults.string(forKey: Self.key).flatMap(Hotkey.parse) ?? .defaultCapture
    }

    public func save(_ hotkey: Hotkey) {
        defaults.set(hotkey.serialized, forKey: Self.key)
    }
}
