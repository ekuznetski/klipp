import Testing
@testable import KlippCore

struct MemoryUsageTests {
    @Test func readsOwnProcess() throws {
        let usage = try #require(MemoryUsage.current())
        #expect(usage.footprintMB > 0)
        #expect(usage.peakMB >= usage.footprintMB)
    }

    @Test func summaryFormat() {
        let usage = MemoryUsage(footprintMB: 23, peakMB: 418, graphicsMB: 5, neuralMB: 114, compressedMB: 2)
        #expect(usage.summary == "mem=23 MB (peak 418, graphics 5, neural 114, compressed 2)")
    }
}
