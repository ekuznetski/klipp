import Foundation

/// Finding screenshots by what is on them: recognised text, the user's own captions and the app or
/// window they were taken from.
public enum HistorySearch {
    /// Every word of `query` occurs in `text`, ignoring case and accents (so "ё" finds "е").
    public static func matches(_ query: String, in text: String) -> Bool {
        let words = fold(query).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let hay = fold(text)
        return words.allSatisfy { hay.contains($0) }
    }

    /// Everything a screenshot can be found by, in one string.
    public static func searchableText(recognized: String?, document: AnnotationDocument?, source: CaptureSource?) -> String {
        var parts: [String] = []
        if let recognized { parts.append(recognized) }
        for shape in document?.shapes ?? [] {
            if case .text(_, let string) = shape.kind { parts.append(string) }
        }
        if let source { parts.append(source.app); if let w = source.window { parts.append(w) } }
        return parts.joined(separator: "\n")
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
