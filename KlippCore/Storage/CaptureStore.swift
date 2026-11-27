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
}

/// Files of the screenshot history. Pure file-system logic, no UI.
public struct CaptureStore: Sendable {
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    /// Annotation file written for a new capture; the editor fills in `shapes`.
    public static let emptyAnnotations = Data(#"{"version":1,"shapes":[]}"#.utf8)

    private var metaFolder: URL { folder.appendingPathComponent(".klipp", isDirectory: true) }

    /// `Klipp 2026-11-27 12.30.05`, with ` 2`, ` 3`... when that name is taken (several captures in
    /// one second).
    public static func name(for date: Date, timeZone: TimeZone = .current, isTaken: (String) -> Bool) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = "Klipp \(f.string(from: date))"
        guard isTaken(base) else { return base }
        var n = 2
        while isTaken("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    public func record(named name: String, date: Date) -> CaptureRecord {
        let meta = metaFolder.appendingPathComponent(name, isDirectory: true)
        return CaptureRecord(name: name,
                             pngURL: folder.appendingPathComponent("\(name).png"),
                             originalURL: meta.appendingPathComponent("original.png"),
                             annotationsURL: meta.appendingPathComponent("annotations.json"),
                             date: date)
    }

    /// Writes a new capture: the visible PNG, the original and empty annotations.
    public func save(png: Data, date: Date) throws -> CaptureRecord {
        let fm = FileManager.default
        try fm.createDirectory(at: metaFolder, withIntermediateDirectories: true)
        let name = Self.name(for: date) { candidate in
            fm.fileExists(atPath: folder.appendingPathComponent("\(candidate).png").path)
                || fm.fileExists(atPath: metaFolder.appendingPathComponent(candidate).path)
        }
        let record = record(named: name, date: date)
        try fm.createDirectory(at: record.originalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: record.originalURL, options: .atomic)
        try Self.emptyAnnotations.write(to: record.annotationsURL, options: .atomic)
        try png.write(to: record.pngURL, options: .atomic)
        return record
    }

    /// Captures that still have their original, newest first.
    public func list() -> [CaptureRecord] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: metaFolder.path) else { return [] }
        return names.compactMap { name -> CaptureRecord? in
            let r = record(named: name, date: .distantPast)
            guard let attrs = try? fm.attributesOfItem(atPath: r.originalURL.path),
                  let date = attrs[.creationDate] as? Date else { return nil }
            return record(named: name, date: date)
        }
        .sorted { $0.date != $1.date ? $0.date > $1.date : $0.name > $1.name }
    }

    public func delete(_ record: CaptureRecord) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: record.pngURL)
        try fm.removeItem(at: record.originalURL.deletingLastPathComponent())
    }
}
