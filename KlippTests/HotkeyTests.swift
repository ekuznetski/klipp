import CoreGraphics
import Foundation
import Testing
@testable import KlippCore

struct HotkeyTests {
    private let cmdShift5 = Hotkey.defaultCapture

    @Test func defaultIsCommandShiftFive() {
        #expect(cmdShift5.modifiers == [.command, .shift])
        #expect(cmdShift5.keyCode == 23)
        #expect(cmdShift5.serialized == "Cmd+Shift+5")
        #expect(cmdShift5.displayString == "\u{21E7}\u{2318}5")
    }

    @Test func serializeParseRoundTrip() {
        for hotkey in [cmdShift5,
                       Hotkey(modifiers: [.control, .option], keyCode: 49),
                       Hotkey(modifiers: [], keyCode: 122),
                       Hotkey(modifiers: [.command], keyCode: 116)] {
            #expect(Hotkey.parse(hotkey.serialized) == hotkey)
        }
    }

    @Test func parseToleratesCaseAndSpaces() {
        #expect(Hotkey.parse("command + SHIFT + 5") == cmdShift5)
        #expect(Hotkey.parse("alt+Page Up") == Hotkey(modifiers: [.option], keyCode: 116))
    }

    @Test func parseRejectsBadInput() {
        #expect(Hotkey.parse("") == nil)
        #expect(Hotkey.parse("Cmd+Shift") == nil)
        #expect(Hotkey.parse("Cmd+Nope") == nil)
        #expect(Hotkey.parse("Cmd+A+B") == nil)
        #expect(Hotkey.parse("5") == nil)
        #expect(Hotkey.parse("Cmd+Escape") == nil)
    }

    @Test func modifiersIgnoreCapsLockAndFn() {
        let flags: CGEventFlags = [.maskCommand, .maskShift, .maskAlphaShift, .maskSecondaryFn, .maskNumericPad]
        #expect(HotkeyModifiers(flags: flags) == [.command, .shift])
    }

    @Test func bareKeysAreInvalidExceptFunctionKeys() {
        #expect(!Hotkey(modifiers: [], keyCode: 23).isValid)
        #expect(Hotkey(modifiers: [], keyCode: 111).isValid)
        #expect(!Hotkey(modifiers: [.command], keyCode: 200).isValid)
    }

    @Test func storeFallsBackToDefaultAndPersists() throws {
        let suite = "klipp.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HotkeyStore(defaults: defaults)
        #expect(store.load() == .defaultCapture)
        let custom = Hotkey(modifiers: [.control, .shift], keyCode: 8)
        store.save(custom)
        #expect(store.load() == custom)
        defaults.set("garbage", forKey: HotkeyStore.key)
        #expect(store.load() == .defaultCapture)
    }

    @Test func fullScreenStartsUnsetAndClearingIsKept() throws {
        let suite = "klipp.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HotkeyStore(defaults: defaults)
        #expect(store.load(.captureFullScreen) == nil)
        let f3 = Hotkey(modifiers: [.command, .shift], keyCode: 20)
        store.save(f3, for: .captureFullScreen)
        #expect(store.load(.captureFullScreen) == f3)
        store.save(nil, for: .captureFullScreen)
        #expect(store.load(.captureFullScreen) == nil)
        // The area shortcut is untouched by the other action.
        #expect(store.load(.capture) == .defaultCapture)
    }

    @Test func openEditorStartsOnCmdShift6AndClearingIsKept() throws {
        let suite = "klipp.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HotkeyStore(defaults: defaults)
        #expect(store.load(.openEditor) == Hotkey(modifiers: [.command, .shift], keyCode: 22))
        store.save(nil, for: .openEditor)
        #expect(store.load(.openEditor) == nil)
        #expect(store.loadAll()[.capture] == .defaultCapture)
    }

    @Test func aDuplicateStoredShortcutIsDroppedForTheLaterAction() throws {
        let suite = "klipp.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HotkeyStore(defaults: defaults)
        store.save(.defaultCapture, for: .captureFullScreen)
        let all = store.loadAll()
        #expect(all[.capture] == .defaultCapture)
        #expect(all[.captureFullScreen] == nil)
    }
}

struct HotkeyMatcherTests {
    private func makeMatcher() -> HotkeyMatcher { HotkeyMatcher(hotkey: .defaultCapture) }
    private let mods: HotkeyModifiers = [.command, .shift]

    @Test func pressFiresOnceAndSwallowsDownAndUp() {
        var m = makeMatcher()
        #expect(m.process(.keyDown(isRepeat: false), keyCode: 23, modifiers: mods, now: 0) == .init(consume: true, fire: true))
        #expect(m.process(.keyDown(isRepeat: true), keyCode: 23, modifiers: mods, now: 0.5) == .init(consume: true, fire: false))
        #expect(m.process(.keyUp, keyCode: 23, modifiers: mods, now: 1) == .init(consume: true, fire: false))
        #expect(m.process(.keyDown(isRepeat: false), keyCode: 23, modifiers: mods, now: 2).fire)
    }

    @Test func otherKeysAndModifiersPassThrough() {
        var m = makeMatcher()
        #expect(m.process(.keyDown(isRepeat: false), keyCode: 23, modifiers: [.command], now: 0) == .pass)
        #expect(m.process(.keyDown(isRepeat: false), keyCode: 23, modifiers: [.command, .shift, .option], now: 0) == .pass)
        #expect(m.process(.keyDown(isRepeat: false), keyCode: 21, modifiers: mods, now: 0) == .pass)
        #expect(m.process(.keyUp, keyCode: 23, modifiers: mods, now: 0) == .pass)
    }

    @Test func staleModifierReleaseStillSwallowsUntilKeyUp() {
        var m = makeMatcher()
        _ = m.process(.keyDown(isRepeat: false), keyCode: 23, modifiers: mods, now: 0)
        #expect(m.process(.keyDown(isRepeat: true), keyCode: 23, modifiers: [], now: 0.4) == .init(consume: true, fire: false))
        #expect(m.process(.keyUp, keyCode: 23, modifiers: [], now: 0.8) == .init(consume: true, fire: false))
        #expect(m.process(.keyDown(isRepeat: false), keyCode: 23, modifiers: [], now: 1) == .pass)
    }

    @Test func resetAfterTapDisableDoesNotRefireOnRepeat() {
        var m = makeMatcher()
        _ = m.process(.keyDown(isRepeat: false), keyCode: 23, modifiers: mods, now: 0)
        m.reset()
        #expect(m.process(.keyDown(isRepeat: true), keyCode: 23, modifiers: mods, now: 0.1) == .init(consume: true, fire: false))
    }

    @Test func lostKeyUpIsReleasedByWatchdog() {
        var m = makeMatcher()
        _ = m.process(.keyDown(isRepeat: false), keyCode: 23, modifiers: mods, now: 0)
        let later = HotkeyMatcher.maxHold + 1
        #expect(m.process(.keyDown(isRepeat: false), keyCode: 23, modifiers: [], now: later) == .pass)
    }

    @Test func changingHotkeyReleasesHeldState() {
        var m = makeMatcher()
        _ = m.process(.keyDown(isRepeat: false), keyCode: 23, modifiers: mods, now: 0)
        m.hotkey = Hotkey(modifiers: [.control], keyCode: 8)
        #expect(m.process(.keyDown(isRepeat: false), keyCode: 23, modifiers: [], now: 1) == .pass)
        #expect(m.process(.keyDown(isRepeat: false), keyCode: 8, modifiers: [.control], now: 1).fire)
    }

    @Test func noHotkeyPassesEverything() {
        var m = HotkeyMatcher()
        #expect(m.process(.keyDown(isRepeat: false), keyCode: 23, modifiers: mods, now: 0) == .pass)
    }
}

struct HotkeyRecorderTests {
    @Test func comboIsRecorded() {
        #expect(HotkeyRecorder.evaluate(keyCode: 8, modifiers: [.command, .shift]) == .recorded(Hotkey(modifiers: [.command, .shift], keyCode: 8)))
    }

    @Test func bareEscapeCancels() {
        #expect(HotkeyRecorder.evaluate(keyCode: 53, modifiers: []) == .cancelled)
    }

    @Test func unsupportedCombosAreReported() {
        #expect(HotkeyRecorder.evaluate(keyCode: 8, modifiers: []) == .unsupported)
        #expect(HotkeyRecorder.evaluate(keyCode: 53, modifiers: [.command]) == .unsupported)
        #expect(HotkeyRecorder.evaluate(keyCode: 200, modifiers: [.command]) == .unsupported)
    }

    @Test func bareFunctionKeyIsAllowed() {
        #expect(HotkeyRecorder.evaluate(keyCode: 96, modifiers: []) == .recorded(Hotkey(modifiers: [], keyCode: 96)))
    }
}
