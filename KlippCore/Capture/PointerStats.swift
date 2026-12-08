import Foundation

/// Pointer events of one capture phase (hovering, dragging): how long each took to handle and how
/// late it was handled after the system created it. A late event means the selection lagged on
/// screen even when its own handling was quick.
public struct PointerStats: Equatable, Sendable {
    public private(set) var events = 0
    public private(set) var totalMs = 0.0
    public private(set) var maxMs = 0.0
    public private(set) var maxLagMs = 0.0
    public private(set) var stalls = 0

    public init() {}

    /// Adds one event. Returns true when it is a stall: handled for `stallMs` or more, or handled
    /// `stallMs` or more after it was created.
    @discardableResult
    public mutating func add(handlerMs: Double, lagMs: Double, stallMs: Double) -> Bool {
        events += 1
        totalMs += handlerMs
        maxMs = max(maxMs, handlerMs)
        maxLagMs = max(maxLagMs, lagMs)
        let stall = handlerMs >= stallMs || lagMs >= stallMs
        if stall { stalls += 1 }
        return stall
    }

    public var summary: String {
        guard events > 0 else { return "events=0" }
        return String(format: "events=%d avgMs=%.1f maxMs=%.1f maxLagMs=%.0f stalls=%d",
                      events, totalMs / Double(events), maxMs, maxLagMs, stalls)
    }
}
