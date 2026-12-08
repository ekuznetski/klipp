import Foundation

/// One screenshot in the history folder.
/// - `pngURL`: the visible, flattened PNG (`Klipp YYYY-MM-DD HH.MM.SS.png`), usable from Finder.
/// - `originalURL`, `annotationsURL`: inside the hidden `.klipp/<name>/` folder; the original image
///   without annotations and the editable annotation objects.
public struct CaptureRecord: Equatable, Sendable {
    public let name: String
    public let pngURL: URL
    public let originalURL: URL
    public let annotationsURL: URL
    public let date: Date

    /// `source.json` beside the original: the app and window the screenshot was taken from.
    public var sourceURL: URL { originalURL.deletingLastPathComponent().appendingPathComponent("source.json") }
    /// `stitch.json` beside the original of a stitched screenshot: how it was joined (`Stitch.Info`).
    public var stitchURL: URL { originalURL.deletingLastPathComponent().appendingPathComponent("stitch.json") }
    /// The screenshots a stitched one was joined from, as they looked when stitched.
    public func partURL(_ index: Int) -> URL {
        originalURL.deletingLastPathComponent().appendingPathComponent("part-\(index).png")
    }
}

/// The app and window under the selection when the screenshot was taken.
public struct CaptureSource: Codable, Equatable, Sendable {
    /// Empty when no window was under the selection (the desktop).
    public var app: String
    public var bundleID: String?
    public var window: String?
    /// The selected area in global screen points, top-left origin (as CGWindowList reports
    /// windows), so the same area can be taken again.
    public var area: CGRect?

    public init(app: String, bundleID: String? = nil, window: String? = nil, area: CGRect? = nil) {
        (self.app, self.bundleID, self.window, self.area) = (app, bundleID, window, area)
    }

    /// One line for the history: "Safari - Klipp issues", the app alone, or nothing.
    public var summary: String {
        guard let window, !window.isEmpty, window != app else { return app }
        return "\(app) - \(window)"
    }
}

/// Files of the screenshot history. Pure file-system logic, no UI.
public struct CaptureStore: Sendable {
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    /// Annotation file written for a new capture; the editor fills in `shapes`.
    public static let emptyAnnotations = Data(#"{"version":1,"shapes":[]}"#.utf8)

    private var metaFolder: URL { folder.appendingPathComponent(".klipp", isDirectory: true) }

    private static let localFormatter = makeFormatter(.current)
    private static let formatterLock = NSLock()

    /// DateFormatter is expensive to create (the history lists many names); the local one is shared.
    private static func formatter(_ timeZone: TimeZone) -> DateFormatter {
        timeZone == .current ? localFormatter : makeFormatter(timeZone)
    }

    private static func makeFormatter(_ timeZone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f
    }

    /// `Klipp 2026-11-27 12.30.05`, with ` 2`, ` 3`... when that name is taken (several captures in
    /// one second).
    public static func name(for date: Date, timeZone: TimeZone = .current, isTaken: (String) -> Bool) -> String {
        let stamp = formatterLock.withLock { formatter(timeZone).string(from: date) }
        let base = "Klipp \(stamp)"
        guard isTaken(base) else { return base }
        var n = 2
        while isTaken("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    /// Capture date and same-second counter encoded in a name; nil for names Klipp did not make.
    static func parse(_ name: String, timeZone: TimeZone = .current) -> (date: Date, index: Int)? {
        guard name.hasPrefix("Klipp "), name.count >= 25 else { return nil }
        let stamp = String(name.dropFirst(6).prefix(19))
        guard let date = formatterLock.withLock({ formatter(timeZone).date(from: stamp) }) else { return nil }
        let rest = name.dropFirst(25)
        if rest.isEmpty { return (date, 1) }
        guard rest.first == " ", let n = Int(rest.dropFirst()) else { return nil }
        return (date, n)
    }

    public func record(named name: String, date: Date) -> CaptureRecord {
        let meta = metaFolder.appendingPathComponent(name, isDirectory: true)
        return CaptureRecord(name: name,
                             pngURL: folder.appendingPathComponent("\(name).png"),
                             originalURL: meta.appendingPathComponent("original.png"),
                             annotationsURL: meta.appendingPathComponent("annotations.json"),
                             date: date)
    }

    /// Writes a new capture: the visible PNG, the original and the annotations (empty unless given,
    /// for a capture edited before it was saved). The name is claimed by creating its metadata
    /// folder, which fails if another save got there first, so concurrent saves never share a name. A failed save leaves nothing behind.
    public func save(png: Data, original: Data, annotations: Data = CaptureStore.emptyAnnotations, date: Date,
                     source: CaptureSource? = nil) throws -> CaptureRecord {
        let fm = FileManager.default
        try fm.createDirectory(at: metaFolder, withIntermediateDirectories: true)
        var taken = Set<String>()
        while true {
            let name = Self.name(for: date) { candidate in
                taken.contains(candidate) || fm.fileExists(atPath: folder.appendingPathComponent("\(candidate).png").path)
            }
            let record = record(named: name, date: date)
            let meta = record.originalURL.deletingLastPathComponent()
            do {
                try fm.createDirectory(at: meta, withIntermediateDirectories: false)
            } catch CocoaError.fileWriteFileExists {
                taken.insert(name)
                continue
            }
            do {
                try original.write(to: record.originalURL, options: .atomic)
                try annotations.write(to: record.annotationsURL, options: .atomic)
                if let source { try JSONEncoder().encode(source).write(to: record.sourceURL, options: .atomic) }
                try png.write(to: record.pngURL, options: .atomic)
            } catch {
                try? fm.removeItem(at: meta)
                try? fm.removeItem(at: record.pngURL)
                throw error
            }
            return record
        }
    }

    /// Captures that still have their original, newest first by capture time (from the name, which
    /// survives copying and syncing; the file date is the fallback for renamed folders).
    /// Where the screenshot was taken, for screenshots taken since Klipp records it.
    public static func source(of record: CaptureRecord) -> CaptureSource? {
        (try? Data(contentsOf: record.sourceURL)).flatMap { try? JSONDecoder().decode(CaptureSource.self, from: $0) }
    }

    public func list() -> [CaptureRecord] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: metaFolder.path) else { return [] }
        let entries = names.compactMap { name -> (CaptureRecord, Int)? in
            let r = record(named: name, date: .distantPast)
            guard fm.fileExists(atPath: r.originalURL.path) else { return nil }
            if let (date, index) = Self.parse(name) { return (record(named: name, date: date), index) }
            let date = (try? fm.attributesOfItem(atPath: r.originalURL.path)[.creationDate]) as? Date ?? .distantPast
            return (record(named: name, date: date), 1)
        }
        return entries.sorted { a, b in
            a.0.date != b.0.date ? a.0.date > b.0.date : a.1 > b.1
        }.map(\.0)
    }

    /// Removes the visible PNG first; if that fails for any reason other than it being gone already,
    /// the editable original and annotations are kept.
    public func delete(_ record: CaptureRecord) throws {
        let fm = FileManager.default
        Log.store.notice("delete \(record.name, privacy: .public)")
        do { try fm.removeItem(at: record.pngURL) } catch CocoaError.fileNoSuchFile {}
        try fm.removeItem(at: record.originalURL.deletingLastPathComponent())
    }
}
