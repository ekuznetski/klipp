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
        let phase = self.phase
        guard phase != .done,
              stats[phase, default: PointerStats()].add(handlerMs: steps.totalMs, lagMs: lagMs, stallMs: Self.stallMs)
        else { return }
        Log.capture.notice("stall \(phase.rawValue, privacy: .public) at +\(self.sinceStart, privacy: .public) ms: lag=\(Int(lagMs), privacy: .public) handler=\(Int(steps.totalMs), privacy: .public) dim=\(Int(steps.dimMs), privacy: .public) guides=\(Int(steps.guidesMs), privacy: .public) loupe=\(Int(steps.loupeMs), privacy: .public) commit=\(Int(steps.commitMs), privacy: .public) ms")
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
            Log.capture.notice("main thread blocked \(blocked, privacy: .public) ms from +\(self.sinceStart - blocked, privacy: .public) ms phase=\(self.phase.rawValue, privacy: .public)")
        }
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
