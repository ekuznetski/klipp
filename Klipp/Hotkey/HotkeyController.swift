import AppKit
import ApplicationServices
import KlippCore
import Observation
import OSLog

/// Owns the capture hotkey: the event tap when Accessibility is granted, the Carbon registration until then.
@MainActor @Observable
final class HotkeyController {
    static let shared = HotkeyController()

    enum Mode { case stopped, carbon, eventTap }

    private(set) var hotkey: Hotkey
    private(set) var mode: Mode = .stopped
    private(set) var isRecording = false

    @ObservationIgnored private let store = HotkeyStore()
    @ObservationIgnored private let tap: HotkeyEventTap
    @ObservationIgnored private var carbon: CarbonHotkey!
    @ObservationIgnored private var onCapture: (@MainActor () -> Void)?
    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var tapFailedWhileTrusted = false
    @ObservationIgnored private var recordCallback: (@MainActor (HotkeyRecorder.Outcome) -> Void)?
    @ObservationIgnored private var recordMonitor: Any?
    @ObservationIgnored private let log = Log.hotkey

    private static let explainedKey = "accessibilityExplained"

    private init() {
        hotkey = store.load()
        tap = HotkeyEventTap { Task { @MainActor in HotkeyController.shared.fire() } }
        carbon = CarbonHotkey { HotkeyController.shared.fire() }
    }

    /// Call once at launch. Safe to call again: the handler is replaced and the mode re-evaluated.
    func start(onCapture: @escaping @MainActor () -> Void) {
        self.onCapture = onCapture
        applyMode()
    }

    func setHotkey(_ new: Hotkey) {
        guard new.isValid else { return }
        hotkey = new
        store.save(new)
        switch mode {
        case .eventTap: tap.setHotkey(new)
        case .carbon: if !isRecording { carbon.register(new) }
        case .stopped: break
        }
    }

    // MARK: Mode

    private func fire() {
        log.notice("hotkey fired mode=\(String(describing: self.mode), privacy: .public)")
        onCapture?()
    }

    private func applyMode() {
        let trusted = AXIsProcessTrusted()
        if !trusted { tapFailedWhileTrusted = false }
        if trusted, !tapFailedWhileTrusted, tap.start(hotkey: hotkey) {
            carbon.unregister()
            mode = .eventTap
            log.notice("event tap active hotkey=\(self.hotkey.displayString, privacy: .public)")
            AccessibilityExplanationWindow.shared.close()
            if isRecording { attachRecorder() }
            startPolling()
            return
        }
        // A stale grant (trusted, but the tap cannot be created) is not retried every tick; it is
        // retried once the trust state changes.
        if trusted { tapFailedWhileTrusted = true }
        if mode == .eventTap { tap.stop() }
        mode = .carbon
        log.notice("carbon hotkey trusted=\(trusted, privacy: .public) tapFailed=\(self.tapFailedWhileTrusted, privacy: .public)")
        if !isRecording { carbon.register(hotkey) }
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

    /// Reports `.recorded` and `.cancelled` once, then stops. `.unsupported` is reported and recording continues.
    /// The hotkey is paused meanwhile, so pressing the current combo records it instead of capturing.
    func beginRecording(_ callback: @escaping @MainActor (HotkeyRecorder.Outcome) -> Void) {
        if isRecording { cancelRecording() }
        isRecording = true
        recordCallback = callback
        carbon.unregister()
        attachRecorder()
    }

    func cancelRecording() {
        guard isRecording else { return }
        detachRecorder()
        isRecording = false
        recordCallback = nil
        if mode == .carbon { carbon.register(hotkey) }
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
        guard isRecording, let callback = recordCallback else { return }
        if outcome != .unsupported {
            cancelRecording()
            if case .recorded(let hotkey) = outcome { setHotkey(hotkey) }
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
