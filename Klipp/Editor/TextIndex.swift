import CoreGraphics
import Foundation
import ImageIO
import KlippCore

/// Recognises the text on each screenshot once, in the background, and keeps it beside the original
/// (`text.txt`) so the history can be searched. New captures are indexed right after saving; older
/// ones while the editor is open, one at a time at low priority.
final class TextIndex: @unchecked Sendable {
    static let shared = TextIndex()
    private let queue = DispatchQueue(label: "com.ekuznetski.klipp.textindex", qos: .utility)
    /// Called on the main thread with the screenshot's name once its text is on disk. Main-actor state:
    /// set and read on the main thread only (the OCR queue reads it inside its hop to main).
    @MainActor var onIndexed: ((String) -> Void)?
    private var backfilling = false  // touched on `queue` only

    private init() {}

    func index(_ record: CaptureRecord) {
        queue.async { self.run(record) }
    }

    /// Indexes every screenshot that has no text yet; a call while one runs is dropped.
    func backfill(_ records: [CaptureRecord]) {
        queue.async {
            guard !self.backfilling else { return }
            self.backfilling = true
            defer { self.backfilling = false }
            let missing = records.filter { !FileManager.default.fileExists(atPath: $0.textURL.path) }
            guard !missing.isEmpty else { return }
            Log.store.notice("text index: \(missing.count, privacy: .public) screenshots to read")
            missing.forEach(self.run)
        }
    }

    private func run(_ record: CaptureRecord) {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: record.textURL.path), fm.fileExists(atPath: record.originalURL.path),
              let src = CGImageSourceCreateWithURL(record.originalURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        let start = DispatchTime.now().uptimeNanoseconds
        do {
            let text = try TextRecognizer.recognize(image)
            // Written even when empty, so a screenshot without text is not read again.
            try Data(text.utf8).write(to: record.textURL, options: .atomic)
            Log.store.notice("text index: \(record.name, privacy: .public) \(text.count, privacy: .public) chars in \(elapsedMs(since: start), privacy: .public) ms, \(MemoryUsage.summary, privacy: .public)")
            let name = record.name
            DispatchQueue.main.async { MainActor.assumeIsolated { TextIndex.shared.onIndexed?(name) } }
        } catch {
            Log.store.error("text index: \(record.name, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
