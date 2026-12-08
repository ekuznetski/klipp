import Testing
@testable import KlippCore

struct PointerStatsTests {
    @Test func emptySummary() {
        #expect(PointerStats().summary == "events=0")
    }

    @Test func aggregatesAndCountsStalls() {
        var stats = PointerStats()
        let quick = stats.add(handlerMs: 2, lagMs: 10, stallMs: 50)
        let slow = stats.add(handlerMs: 60, lagMs: 5, stallMs: 50)
        let late = stats.add(handlerMs: 1, lagMs: 1200, stallMs: 50)
        #expect(!quick && slow && late)
        #expect(stats.events == 3)
        #expect(stats.maxMs == 60)
        #expect(stats.maxLagMs == 1200)
        #expect(stats.stalls == 2)
        #expect(stats.summary == "events=3 avgMs=21.0 maxMs=60.0 maxLagMs=1200 stalls=2")
    }

    @Test func thresholdIsInclusive() {
        var stats = PointerStats()
        let stall = stats.add(handlerMs: 50, lagMs: 0, stallMs: 50)
        #expect(stall)
    }
}
