import Foundation
import Testing
@testable import KlippCore

struct DoublePressTests {
    @Test func oneTapDoesNothing() {
        var p = DoublePress()
        let r1 = p.press(at: 10, interval: 0.5)
        #expect(!r1)
    }

    @Test func twoQuickTapsAct() {
        var p = DoublePress()
        _ = p.press(at: 10, interval: 0.5)
        let r2 = p.press(at: 10.3, interval: 0.5)
        #expect(r2)
    }

    @Test func slowTapsStartOver() {
        var p = DoublePress()
        _ = p.press(at: 10, interval: 0.5)
        let r3 = p.press(at: 11, interval: 0.5)
        #expect(!r3)
        let r4 = p.press(at: 11.2, interval: 0.5)
        #expect(r4)
    }

    @Test func aPairIsUsedUp() {
        var p = DoublePress()
        _ = p.press(at: 10, interval: 0.5)
        let r5 = p.press(at: 10.2, interval: 0.5)
        #expect(r5)
        let r6 = p.press(at: 10.4, interval: 0.5)
        #expect(!r6)
    }

    /// The Esc that dropped a selection is not the first of a pair.
    @Test func resetForgetsTheFirstTap() {
        var p = DoublePress()
        _ = p.press(at: 10, interval: 0.5)
        p.reset()
        let r7 = p.press(at: 10.2, interval: 0.5)
        #expect(!r7)
    }
}
