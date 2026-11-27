import Foundation
import Testing
@testable import KlippCore

struct HistorySearchTests {
    @Test func everyWordMustOccurInAnyOrderAndCase() {
        let text = "Ошибка подключения\nServer returned 502 Bad Gateway"
        #expect(HistorySearch.matches("502 ошибка", in: text))
        #expect(HistorySearch.matches("GATEWAY", in: text))
        #expect(!HistorySearch.matches("502 timeout", in: text))
    }

    @Test func accentsAndYoAreIgnored() {
        #expect(HistorySearch.matches("еще", in: "Ещё раз"))
        #expect(HistorySearch.matches("cafe", in: "Café menu"))
    }

    @Test func emptyQueryMatchesEverything() {
        #expect(HistorySearch.matches("", in: "anything"))
        #expect(HistorySearch.matches("   ", in: ""))
    }

    @Test func searchableTextJoinsRecognisedTextCaptionsAndSource() {
        let doc = AnnotationDocument(scale: 2, shapes: [
            Annotation(kind: .text(origin: .zero, string: "fix this"), color: RGBA(1, 0, 0), size: .medium),
            Annotation(kind: .arrow(from: .zero, to: CGPoint(x: 5, y: 5)), color: RGBA(1, 0, 0), size: .medium),
        ])
        let text = HistorySearch.searchableText(recognized: "Login failed", document: doc,
                                                source: CaptureSource(app: "Safari", window: "Jira"))
        #expect(HistorySearch.matches("login fix safari jira", in: text))
        #expect(HistorySearch.searchableText(recognized: nil, document: nil, source: nil).isEmpty)
    }
}
