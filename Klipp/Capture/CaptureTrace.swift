import AppKit
import KlippCore

/// Timing of one area capture after the overlay is up: every pointer event while hovering and
/// dragging, the press and the release, and every stretch the main thread could not respond.
/// Stalls are logged when they happen; a summary when the capture ends.
@MainActor
final class CaptureTrace {
    enum Phase: String { case hover, drag, done }

    /// What one pointer event cost, per step of the overlay redraw.
    struct Steps {
        var dimMs = 0.0, guidesMs = 0.0, loupeMs = 0.0, commitMs = 0.0
        var totalMs: Double { dimMs + guidesMs + loupeMs + commitMs }
    }

    static let stallMs = 50.0
    /// A main thread this late on a 20 ms ping is reported: the overlay could not redraw meanwhile.
    private static let blockMs = 100

    private let startedAt: UInt64
    private(set) var phase = Phase.hover
    private var stats: [Phase: PointerStats] = [:]
    private var downAt: Int?
    private var upAt: Int?
    private var blocks = 0
    private var maxBlockMs = 0
    private var running = false
    /// Klipp's own main-thread steps since the last ping: a block names those that ran inside it,
    /// and the rest of it was spent outside Klipp's code (AppKit, Core Animation, the frameworks).
    private var spans: [(name: String, start: UInt64, end: UInt64)] = []

    init(startedAt: UInt64) { self.startedAt = startedAt }

    private var sinceStart: Int { elapsedMs(since: startedAt) }

    // MARK: Pointer

    func mouseDown() {
        downAt = sinceStart
        phase = .drag
        Log.capture.notice("mouse down at +\(self.sinceStart, privacy: .public) ms")
    }

    func mouseUp() {
        upAt = sinceStart
        phase = .done
        Log.capture.notice("mouse up at +\(self.sinceStart, privacy: .public) ms")
    }

    func record(_ event: NSEvent, steps: Steps) {
        // Both clocks count from boot.
        let lagMs = (ProcessInfo.processInfo.systemUptime - event.timestamp) * 1000
        let now = DispatchTime.now().uptimeNanoseconds
        spans.append(("pointer", now - UInt64(steps.totalMs * 1_000_000), now))
        let phase = self.phase
        guard phase != .done,
              stats[phase, default: PointerStats()].add(handlerMs: steps.totalMs, lagMs: lagMs, stallMs: Self.stallMs)
        else { return }
        Log.capture.notice("stall \(phase.rawValue, privacy: .public) at +\(self.sinceStart, privacy: .public) ms: lag=\(Int(lagMs), privacy: .public) handler=\(Int(steps.totalMs), privacy: .public) dim=\(Int(steps.dimMs), privacy: .public) guides=\(Int(steps.guidesMs), privacy: .public) loupe=\(Int(steps.loupeMs), privacy: .public) commit=\(Int(steps.commitMs), privacy: .public) ms")
    }

    /// Runs `body`, remembering how long it held the main thread for the block report.
    func measure<T>(_ name: String, _ body: () -> T) -> T {
        let start = DispatchTime.now().uptimeNanoseconds
        defer { spans.append((name, start, DispatchTime.now().uptimeNanoseconds)) }
        return body()
    }

    // MARK: Main thread watchdog

    /// One ping in flight at a time, so a long block is reported once, not once per queued ping.
    func startWatchdog() {
        guard !running else { return }
        running = true
        ping()
    }

    private func ping() {
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + .milliseconds(20)) { [weak self] in
            let posted = DispatchTime.now().uptimeNanoseconds
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.pong(posted: posted) } }
        }
    }

    private func pong(posted: UInt64) {
        guard running else { return }
        let blocked = elapsedMs(since: posted)
        if blocked >= Self.blockMs {
            blocks += 1
            maxBlockMs = max(maxBlockMs, blocked)
            let inside = spans.filter { $0.end > posted }
                .map { (name: $0.name, ms: Int(($0.end - max($0.start, posted)) / 1_000_000)) }
            let ours = inside.reduce(0) { $0 + $1.ms }
            let named = inside.map { "\($0.name)=\($0.ms)" }.joined(separator: " ")
            Log.capture.notice("main thread blocked \(blocked, privacy: .public) ms from +\(self.sinceStart - blocked, privacy: .public) ms phase=\(self.phase.rawValue, privacy: .public): klipp=\(ours, privacy: .public) ms [\(named, privacy: .public)], outside klipp=\(blocked - ours, privacy: .public) ms")
        }
        spans.removeAll()
        ping()
    }

    /// Stops the watchdog and logs the summary. `outcome`: captured or cancelled.
    func end(_ outcome: String) {
        guard running else { return }
        running = false
        let down = downAt.map { "+\($0)" } ?? "-"
        let up = upAt.map { "+\($0)" } ?? "-"
        Log.capture.notice("pointer \(outcome, privacy: .public) after \(self.sinceStart, privacy: .public) ms: down=\(down, privacy: .public) up=\(up, privacy: .public) ms; hover \(self.stats[.hover, default: PointerStats()].summary, privacy: .public); drag \(self.stats[.drag, default: PointerStats()].summary, privacy: .public); main blocks=\(self.blocks, privacy: .public) maxMs=\(self.maxBlockMs, privacy: .public), \(MemoryUsage.summary, privacy: .public)")
    }
}
