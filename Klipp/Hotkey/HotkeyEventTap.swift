import CoreGraphics
import Foundation
import KlippCore

private func hotkeyTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                               userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<HotkeyEventTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}

/// CGEventTap on a dedicated thread. It sees the combo before the system shortcut handling and swallows it.
/// Needs Accessibility; `start()` reports failure so the caller can fall back to Carbon.
/// Seconds of the mach_absolute_time clock, for timing a key press from its event to the capture.
func machSeconds(_ ticks: UInt64) -> TimeInterval {
    Double(ticks) * machTimebase.numer / machTimebase.denom / 1_000_000_000
}

private let machTimebase: (numer: Double, denom: Double) = {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return (Double(info.numer), Double(info.denom))
}()

final class HotkeyEventTap: @unchecked Sendable {
    typealias RecordHandler = @Sendable (_ keyCode: UInt16, _ modifiers: HotkeyModifiers) -> Void

    private let lock = NSLock()
    /// One matcher per action; every key event goes through all of them.
    private var matchers: [HotkeyAction: HotkeyMatcher] = [:]
    private var recordHandler: RecordHandler?
    /// Fired with when the key went down and when the tap saw it, both in `machSeconds` seconds.
    typealias FireHandler = @Sendable (_ action: HotkeyAction, _ pressedAt: TimeInterval, _ tappedAt: TimeInterval) -> Void
    private let onFire: FireHandler

    private var running = false
    private var runLoop: CFRunLoop?
    private var tap: CFMachPort?

    init(onFire: @escaping FireHandler) { self.onFire = onFire }

    var isRunning: Bool { lock.withLock { running } }

    func setHotkeys(_ hotkeys: [HotkeyAction: Hotkey]) {
        lock.withLock {
            for action in HotkeyAction.allCases { matchers[action, default: HotkeyMatcher()].hotkey = hotkeys[action] }
        }
    }

    /// While set, every key press is swallowed and handed to the handler instead of matching the hotkey.
    /// The matchers never see the key-up of a combo held across the switch, so they start over.
    func setRecordHandler(_ handler: RecordHandler?) {
        lock.withLock {
            recordHandler = handler
            for action in matchers.keys { matchers[action]?.reset() }
        }
    }

    /// Returns false when macOS refuses the tap (Accessibility missing, or a stale grant).
    func start(hotkeys: [HotkeyAction: Hotkey]) -> Bool {
        setHotkeys(hotkeys)
        if isRunning { return true }

        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in run(ready: ready) }
        thread.name = "com.ekuznetski.klipp.hotkey-tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return isRunning
    }

    func stop() {
        let (loop, tap) = lock.withLock { () -> (CFRunLoop?, CFMachPort?) in
            defer { running = false; runLoop = nil; self.tap = nil }
            return (runLoop, self.tap)
        }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let loop { CFRunLoopStop(loop) }
    }

    private func run(ready: DispatchSemaphore) {
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        // The HID tap point is the earliest one, ahead of the session-level handling of system shortcuts.
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: hotkeyTapCallback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            ready.signal()
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        let loop = CFRunLoopGetCurrent()
        CFRunLoopAddSource(loop, source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        lock.withLock { self.tap = tap; runLoop = loop; running = true }
        ready.signal()
        CFRunLoopRun()
        CFRunLoopRemoveSource(loop, source, .commonModes)
        CFMachPortInvalidate(tap)
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            Log.hotkey.error("event tap disabled by \(type == .tapDisabledByTimeout ? "timeout" : "user input", privacy: .public), re-enabling")
            // Key-up events may have been lost while disabled: drop the held state so nothing stays swallowed.
            let tap = lock.withLock { () -> CFMachPort? in
                for action in matchers.keys { matchers[action]?.reset() }
                return self.tap
            }
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown || type == .keyUp else { return Unmanaged.passUnretained(event) }

        let keyCode = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let modifiers = HotkeyModifiers(flags: event.flags)
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        enum Action { case record(RecordHandler), verdict(consume: Bool, fire: HotkeyAction?) }
        let now = ProcessInfo.processInfo.systemUptime
        let action = lock.withLock { () -> Action in
            if let recordHandler { return .record(recordHandler) }
            let phase: HotkeyMatcher.Phase = type == .keyDown ? .keyDown(isRepeat: isRepeat) : .keyUp
            // Every matcher sees every event, so each one's held-key state stays right.
            var consume = false, fire: HotkeyAction?
            for a in HotkeyAction.allCases {
                guard let v = matchers[a]?.process(phase, keyCode: keyCode, modifiers: modifiers, now: now) else { continue }
                consume = consume || v.consume
                if v.fire { fire = a }
            }
            return .verdict(consume: consume, fire: fire)
        }

        switch action {
        case .record(let handler):
            if type == .keyDown { handler(keyCode, modifiers) }
            return nil
        case .verdict(let consume, let fire):
            // A tapped event's timestamp is in mach_absolute_time ticks (measured: read as nanoseconds,
            // as NSEvent(cgEvent:) does, it ran at 1/41.67 of real time), so both ends use that clock.
            if let fire { onFire(fire, machSeconds(event.timestamp), machSeconds(mach_absolute_time())) }
            return consume ? nil : Unmanaged.passUnretained(event)
        }
    }
}
