import AppKit
import ApplicationServices
import KlippCore
import Observation
import OSLog

/// Owns the global shortcuts (area capture, full-screen capture): Carbon registrations always, and the
/// event tap on top when Accessibility is granted. The tap sees a press first and swallows it; while
/// another app holds Secure Input macOS hands the tap no keys at all, and the Carbon registration fires.
@MainActor @Observable
final class HotkeyController {
    static let shared = HotkeyController()

    enum Mode { case stopped, carbon, eventTap }

    private(set) var hotkeys: [HotkeyAction: Hotkey]
    private(set) var mode: Mode = .stopped
    /// The action whose shortcut is being recorded; every shortcut is paused meanwhile.
    private(set) var recording: HotkeyAction?
    var isRecording: Bool { recording != nil }

    @ObservationIgnored private let store = HotkeyStore()
    @ObservationIgnored private let tap: HotkeyEventTap
    @ObservationIgnored private var carbon: [HotkeyAction: CarbonHotkey] = [:]
    @ObservationIgnored private var onFire: (@MainActor (HotkeyAction) -> Void)?
    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var tapFailedWhileTrusted = false
    @ObservationIgnored private var recordCallback: (@MainActor (HotkeyRecorder.Outcome) -> Void)?
    @ObservationIgnored private var recordMonitor: Any?
    @ObservationIgnored private let log = Log.hotkey

    private static let explainedKey = "accessibilityExplained"

    private init() {
        hotkeys = store.loadAll()
        tap = HotkeyEventTap { action, pressedAt, tappedAt in
            Task { @MainActor in HotkeyController.shared.fire(action, pressedAt: pressedAt, tappedAt: tappedAt) }
        }
        // Carbon ids: 1 area capture, 2 the preview's Esc, 3 full screen, 4 open the editor.
        for (action, id) in [(HotkeyAction.capture, UInt32(1)), (.captureFullScreen, 3), (.openEditor, 4)] {
            carbon[action] = CarbonHotkey(id: id) { HotkeyController.shared.fire(action) }
        }
    }

    /// Call once at launch. Safe to call again: the handler is replaced and the mode re-evaluated.
    func start(onFire: @escaping @MainActor (HotkeyAction) -> Void) {
        self.onFire = onFire
        applyMode()
    }

    /// The action that already uses `hotkey`, other than `action`.
    func owner(of hotkey: Hotkey, besides action: HotkeyAction) -> HotkeyAction? {
        hotkeys.first { $0.key != action && $0.value == hotkey }?.key
    }

    /// Sets (or with nil clears) one action's shortcut. Refused when another action already has it.
    @discardableResult
    func setHotkey(_ new: Hotkey?, for action: HotkeyAction) -> Bool {
        if let new, !new.isValid || owner(of: new, besides: action) != nil { return false }
        hotkeys[action] = new
        store.save(new, for: action)
        switch mode {
        case .eventTap:
            tap.setHotkeys(hotkeys)
            if !isRecording { registerCarbon() }
        case .carbon: if !isRecording { registerCarbon() }
        case .stopped: break
        }
        return true
    }

    private func registerCarbon() {
        for action in HotkeyAction.allCases {
            if let h = hotkeys[action] { carbon[action]?.register(h) } else { carbon[action]?.unregister() }
        }
    }

    private func unregisterCarbon() { carbon.values.forEach { $0.unregister() } }

    // MARK: Mode

    /// `pressedAt` and `tappedAt` (`machSeconds`) come from the event tap; Carbon has neither.
    private func fire(_ action: HotkeyAction, pressedAt: TimeInterval? = nil, tappedAt: TimeInterval? = nil) {
        // A press that slipped in while recording started belongs to the recorder, not to a capture.
        guard !isRecording else { return }
        var timing = ""
        if let pressedAt, let tappedAt {
            let ms = { (t: TimeInterval) in Int((t * 1000).rounded()) }
            timing = " keyToTap=\(ms(tappedAt - pressedAt))ms tapToMain=\(ms(machSeconds(mach_absolute_time()) - tappedAt))ms"
        }
        let via = pressedAt == nil ? "carbon" : "tap"
        log.notice("hotkey fired action=\(action.rawValue, privacy: .public) via=\(via, privacy: .public) mode=\(String(describing: self.mode), privacy: .public)\(timing, privacy: .public)")
        onFire?(action)
    }

    private func applyMode() {
        let trusted = AXIsProcessTrusted()
        if !trusted { tapFailedWhileTrusted = false }
        if trusted, !tapFailedWhileTrusted, tap.start(hotkeys: hotkeys) {
            mode = .eventTap
            log.notice("event tap active hotkeys=\(self.hotkeys.map { "\($0.key.rawValue)=\($0.value.displayString)" }.sorted().joined(separator: ","), privacy: .public)")
            AccessibilityExplanationWindow.shared.close()
            if isRecording { attachRecorder() } else { registerCarbon() }
            startPolling()
            return
        }
        // A stale grant (trusted, but the tap cannot be created) is not retried every tick; it is
        // retried once the trust state changes.
        if trusted { tapFailedWhileTrusted = true }
        if mode == .eventTap { tap.stop() }
        mode = .carbon
        log.notice("carbon hotkey trusted=\(trusted, privacy: .public) tapFailed=\(self.tapFailedWhileTrusted, privacy: .public)")
        // Recording moves with the mode: from the tap's handler to a local monitor.
        if isRecording { attachRecorder() } else { registerCarbon() }
        startPolling()
        if !AXIsProcessTrusted(), !UserDefaults.standard.bool(forKey: Self.explainedKey) {
            UserDefaults.standard.set(true, forKey: Self.explainedKey)
            AccessibilityExplanationWindow.shared.show()
        }
    }

    private func startPolling() {
        guard pollTimer == nil else { return }
        // Runs for the app's lifetime: picks up a new Accessibility grant and also a revoked one,
        // which would otherwise leave a dead tap and no fallback. One trust check every 2 s.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated {
                let controller = HotkeyController.shared
                let trusted = AXIsProcessTrusted()
                switch controller.mode {
                case .eventTap where !trusted:
                    controller.log.info("Accessibility revoked, falling back to Carbon")
                    controller.applyMode()
                case .carbon where trusted && !controller.tapFailedWhileTrusted:
                    controller.log.info("Accessibility granted, switching to the event tap")
                    controller.applyMode()
                case .carbon where !trusted && controller.tapFailedWhileTrusted:
                    controller.tapFailedWhileTrusted = false
                default: break
                }
            }
        }
        pollTimer?.tolerance = 1
    }

    // MARK: Recording

    /// Reports `.recorded` and `.cancelled` once, then stops. `.unsupported` and `.inUse` are reported
    /// and recording continues. Every shortcut is paused meanwhile, so pressing a current combo records
    /// it instead of capturing.
    func beginRecording(for action: HotkeyAction, _ callback: @escaping @MainActor (HotkeyRecorder.Outcome) -> Void) {
        if isRecording { cancelRecording() }
        recording = action
        recordCallback = callback
        unregisterCarbon()
        attachRecorder()
    }

    func cancelRecording() {
        guard isRecording else { return }
        detachRecorder()
        recording = nil
        recordCallback = nil
        if mode != .stopped { registerCarbon() }
    }

    /// With the tap running, key presses are taken from it so even combos the system reserves can be recorded.
    /// Without it, a local monitor sees what reaches this app.
    private func attachRecorder() {
        detachRecorder()
        if mode == .eventTap {
            tap.setRecordHandler { keyCode, modifiers in
                let outcome = HotkeyRecorder.evaluate(keyCode: keyCode, modifiers: modifiers)
                Task { @MainActor in HotkeyController.shared.recorded(outcome) }
            }
        } else {
            recordMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                let outcome = HotkeyRecorder.evaluate(keyCode: event.keyCode,
                                                      modifiers: HotkeyModifiers(event.modifierFlags))
                MainActor.assumeIsolated { HotkeyController.shared.recorded(outcome) }
                return nil
            }
        }
    }

    private func detachRecorder() {
        tap.setRecordHandler(nil)
        if let recordMonitor { NSEvent.removeMonitor(recordMonitor) }
        recordMonitor = nil
    }

    private func recorded(_ outcome: HotkeyRecorder.Outcome) {
        guard let action = recording, let callback = recordCallback else { return }
        var outcome = outcome
        if case .recorded(let hotkey) = outcome, let other = owner(of: hotkey, besides: action) { outcome = .inUse(other) }
        switch outcome {
        case .unsupported, .inUse: break
        case .recorded(let hotkey):
            cancelRecording()
            setHotkey(hotkey, for: action)
        case .cancelled: cancelRecording()
        }
        callback(outcome)
    }
}

extension HotkeyModifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        var m: HotkeyModifiers = []
        if flags.contains(.command) { m.insert(.command) }
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.control) { m.insert(.control) }
        self = m
    }
}
