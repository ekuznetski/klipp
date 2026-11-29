import Carbon.HIToolbox
import KlippCore
import OSLog

private func carbonHotkeyHandler(_ callRef: EventHandlerCallRef?, _ event: EventRef?,
                                 _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let userData else { return OSStatus(eventNotHandledErr) }
    var pressed = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                   nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
    // Every instance's handler sees every hot key of the app: leave the others' keys to them.
    let hotkey = Unmanaged<CarbonHotkey>.fromOpaque(userData).takeUnretainedValue()
    guard status == noErr, pressed.id == hotkey.id else { return OSStatus(eventNotHandledErr) }
    // Carbon delivers hot key events on the main thread.
    MainActor.assumeIsolated { hotkey.onFire() }
    return noErr
}

/// RegisterEventHotKey path: needs no permission, but the system shortcut wins if it is still enabled.
/// Used until Accessibility is granted.
@MainActor
final class CarbonHotkey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let onFireAction: @MainActor () -> Void
    fileprivate nonisolated let id: UInt32

    /// `id` tells this registration apart from the app's other Carbon hot keys.
    init(id: UInt32 = 1, onFire: @escaping @MainActor () -> Void) {
        self.id = id
        onFireAction = onFire
    }

    fileprivate func onFire() { onFireAction() }

    func register(_ hotkey: Hotkey) {
        unregister()
        installHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let signature = "KLPP".utf8.reduce(OSType(0)) { ($0 << 8) | OSType($1) }
        let status = RegisterEventHotKey(UInt32(hotkey.keyCode), carbonModifiers(hotkey.modifiers),
                                         EventHotKeyID(signature: signature, id: id),
                                         GetEventDispatcherTarget(), 0, &ref)
        if status == noErr { hotKeyRef = ref } else {
            Logger(subsystem: "com.ekuznetski.klipp", category: "hotkey")
                .error("RegisterEventHotKey failed with OSStatus \(status)")
        }
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    /// The handler must go on the dispatcher target: on the application target it installs fine and then
    /// never fires.
    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), carbonHotkeyHandler, 1, &spec,
                            Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
    }

    private func carbonModifiers(_ modifiers: HotkeyModifiers) -> UInt32 {
        var mask: UInt32 = 0
        if modifiers.contains(.command) { mask |= UInt32(cmdKey) }
        if modifiers.contains(.shift) { mask |= UInt32(shiftKey) }
        if modifiers.contains(.option) { mask |= UInt32(optionKey) }
        if modifiers.contains(.control) { mask |= UInt32(controlKey) }
        return mask
    }
}
