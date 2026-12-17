import AppKit
import ImageIO
import KlippCore
import UniformTypeIdentifiers

/// The whole screen frame behind the latest capture, kept so the editor can expand that capture to
/// show what was around it. Only the latest is kept: the next capture replaces it, and a capture with
/// no frame around it (full screen) drops it. It waits on disk, not in memory (a 5K frame is about
/// 60 MB decoded), with a note of which capture it belongs to, so it outlives a restart of Klipp.
@MainActor
enum LastScreen {
    private struct Entry {
        /// The capture it belongs to, and its history name once saved.
        var id: Int
        var record: String?
        /// Where the capture's original lies in the frame, in pixels; grows when it is expanded.
        var area: CGRect
        var file: URL
        var written = false
    }

    /// What `note.json` keeps across launches; only a capture saved to history can be found again.
    private struct Note: Codable { var file: String; var record: String; var area: CGRect }

    private static var entry: Entry?
    /// Called when a frame becomes ready or goes, so an open editor can show or hide Expand.
    static var onChange: (() -> Void)?

    private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Klipp", isDirectory: true)
        .appendingPathComponent("LastScreen", isDirectory: true)

    /// Keeps `frame` for capture `id`, whose pixels are `area` of it; written off the main thread.
    /// Each frame gets its own file, so a slow write never lands over a newer one.
    static func keep(_ frame: CGImage, area: CGRect, id: Int) {
        let file = folder.appendingPathComponent("\(UUID().uuidString).png")
        entry = Entry(id: id, area: area, file: file)
        onChange?()
        let folder = folder
        DispatchQueue.global(qos: .utility).async {
            let start = DispatchTime.now().uptimeNanoseconds
            let written = write(frame, to: file, folder: folder)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard entry?.file == file else { try? FileManager.default.removeItem(at: file); return }
                Log.store.info("screen frame kept \(frame.width, privacy: .public)x\(frame.height, privacy: .public) ok=\(written, privacy: .public) in \(elapsedMs(since: start), privacy: .public) ms")
                if written { entry?.written = true } else { entry = nil }
                removeAll(except: written ? file : nil)
                saveNote()
                onChange?()
            } }
        }
    }

    /// Drops the kept frame: the latest capture has nothing around it to show.
    static func clear() {
        entry = nil
        removeAll(except: nil)
        onChange?()
    }

    /// The capture `id` was saved to history as `record`.
    static func attach(record: String, to id: Int) {
        if entry?.id == id { entry?.record = record; saveNote() }
    }

    /// Where the open capture lies in the kept frame, if the frame is its own and ready.
    static func area(record: String?, capture id: Int?) -> CGRect? {
        guard let e = entry, e.written else { return nil }
        if let id, e.id == id { return e.area }
        if let record, e.record == record { return e.area }
        return nil
    }

    /// The capture was expanded, or the expansion undone: its original now lies at `area`.
    static func setArea(_ area: CGRect, record: String?, capture id: Int?) {
        guard let e = entry else { return }
        if (id != nil && e.id == id) || (record != nil && e.record == record) { entry?.area = area; saveNote() }
    }

    /// Decodes the kept frame off the main thread.
    static func load(_ done: @escaping @MainActor (CGImage?) -> Void) {
        guard let file = entry?.file else { done(nil); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            let image = CGImageSourceCreateWithURL(file as CFURL, nil)
                .flatMap { CGImageSourceCreateImageAtIndex($0, 0, options) }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(image) } }
        }
    }

    private nonisolated static func write(_ frame: CGImage, to file: URL, folder: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch { return false }
        guard let dest = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(dest, frame, nil)
        return CGImageDestinationFinalize(dest)
    }

    private static var noteURL: URL { folder.appendingPathComponent("note.json") }

    /// Notes the ready frame of a saved capture; an unsaved one is not found again after a restart.
    private static func saveNote() {
        guard let e = entry, e.written, let record = e.record,
              let data = try? JSONEncoder().encode(Note(file: e.file.lastPathComponent, record: record, area: e.area))
        else { try? FileManager.default.removeItem(at: noteURL); return }
        try? data.write(to: noteURL, options: .atomic)
    }

    private static func removeAll(except keep: URL?) {
        let fm = FileManager.default
        for url in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            where url != keep && url.lastPathComponent != noteURL.lastPathComponent {
            try? fm.removeItem(at: url)
        }
        if keep == nil { try? fm.removeItem(at: noteURL) }
    }

    /// At launch: picks up the frame of the last run's latest capture, so that capture can still be
    /// expanded; anything else in the folder is dropped. Capture ids restart with each run, so the
    /// frame is found again by its history name only.
    static func restore() {
        guard let data = try? Data(contentsOf: noteURL), let note = try? JSONDecoder().decode(Note.self, from: data),
              FileManager.default.fileExists(atPath: folder.appendingPathComponent(note.file).path) else {
            removeAll(except: nil)
            return
        }
        let file = folder.appendingPathComponent(note.file)
        entry = Entry(id: 0, record: note.record, area: note.area, file: file, written: true)
        removeAll(except: file)
    }
}
