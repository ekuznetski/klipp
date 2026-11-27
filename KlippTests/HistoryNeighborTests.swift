import Testing
@testable import KlippCore

struct HistoryNeighborTests {
    private let names = ["a", "b", "c", "d"]

    @Test func prefersTheRowBelow() {
        #expect(HistoryNeighbor.replacement(for: "b", in: names, removing: ["b"]) == "c")
    }

    @Test func fallsBackToTheRowAboveAtTheEnd() {
        #expect(HistoryNeighbor.replacement(for: "d", in: names, removing: ["d"]) == "c")
    }

    @Test func skipsOtherRowsBeingDeleted() {
        #expect(HistoryNeighbor.replacement(for: "b", in: names, removing: ["b", "c", "d"]) == "a")
        #expect(HistoryNeighbor.replacement(for: "a", in: names, removing: ["a", "b"]) == "c")
    }

    @Test func staysWithinTheVisibleList() {
        // A search shows only a and d: c is not a neighbour even though it is adjacent in history.
        #expect(HistoryNeighbor.replacement(for: "a", in: ["a", "d"], removing: ["a"]) == "d")
    }

    @Test func nothingLeftOrNotListed() {
        #expect(HistoryNeighbor.replacement(for: "a", in: ["a"], removing: ["a"]) == nil)
        #expect(HistoryNeighbor.replacement(for: "x", in: names, removing: ["x"]) == nil)
    }
}
