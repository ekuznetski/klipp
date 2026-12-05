import Foundation

/// Counts presses of a key that acts only when pressed twice within `interval`, such as Esc closing
/// the editor. A press that did something else (dropped a selection) calls `reset`.
public struct DoublePress: Sendable {
    private var firstAt: TimeInterval?

    public init() {}

    /// True on the second press within `interval` of the first; the pair is then used up.
    public mutating func press(at time: TimeInterval, interval: TimeInterval) -> Bool {
        if let firstAt, time - firstAt <= interval {
            self.firstAt = nil
            return true
        }
        firstAt = time
        return false
    }

    public mutating func reset() { firstAt = nil }
}
