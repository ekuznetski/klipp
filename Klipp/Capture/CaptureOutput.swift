import AppKit
import KlippCore

/// What happens to a finished capture: clipboard, preview at the cursor, history folder.
///
/// Order matters for speed: encoding starts first, the clipboard gets a promise of the PNG at once
/// (an app that pastes immediately waits only for the encode itself), then the preview appears from
/// the in-memory image. Disk writes follow in the background.
@MainActor
final class CaptureOutput {
    static let shared = CaptureOutput()

    /// The latest capture, also when autosave is off (then it exists only here, until saved by hand).
    /// `id` identifies the capture (not its pixels, which are swapped for a compact copy once encoded).
    private(set) var latest: (image: CGImage, scale: CGFloat, record: CaptureRecord?, id: Int)?
    private var job: PNGJob?
    private var generation = 0
    private var reportedFolders: Set<URL> = []

    private init() { TemporaryExport.removeAll() }

    /// `screen`: the whole display frame the capture was cut from and where in it, kept so the editor
    /// can expand the capture later; nil when there is nothing around it (a full-screen capture).
    func deliver(_ image: CGImage, scale: CGFloat, source: CaptureSource? = nil,
                 screen: (frame: CGImage, area: CGRect)? = nil) {
        Log.clipboard.notice("deliver \(image.width, privacy: .public)x\(image.height, privacy: .public) autosave=\(CaptureSettings.autosave, privacy: .public) editorAfter=\(CaptureSettings.openEditorAfterCapture, privacy: .public)")
        let t0 = DispatchTime.now().uptimeNanoseconds
        generation += 1
        let gen = generation
        let job = PNGJob(image: image, scale: scale)
        self.job = job
        latest = (image, scale, nil, gen)
        if let screen { LastScreen.keep(screen.frame, area: screen.area, id: gen) } else { LastScreen.clear() }
        TemporaryExport.removeAll()

        let item = NSPasteboardItem()
        item.setDataProvider(job, forTypes: [.png, .tiff])
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
        Clipboard.markOwned()
        let tPasteboard = elapsedMs(since: t0)

        if CaptureSettings.openEditorAfterCapture {
            EditorWindowController.shared.openUnsaved(image, scale: scale, id: gen,
                                                      on: EditorWindowController.screenUnderMouse)
        } else {
            // An editor left open shows the new capture from now on, so Cmd+Tab lands on it.
            if EditorWindowController.shared.isOpen {
                EditorWindowController.shared.openUnsaved(image, scale: scale, id: gen, background: true)
            }
            PreviewPanel.shared.show(image: image, scale: scale, near: NSEvent.mouseLocation,
                                 onOpen: { EditorWindowController.shared.openLatest(on: EditorWindowController.screenUnderMouse) },
                                 fileURL: { [weak self] in self?.dragURL() })
        }
        // Cumulative ms since deliver began: PNG job queued and clipboard promise, editor or preview shown.
        Log.clipboard.notice("deliver steps pasteboard=\(tPasteboard, privacy: .public) shown=\(elapsedMs(since: t0), privacy: .public) ms")

        let store = CaptureSettings.autosave ? CaptureStore(folder: CaptureSettings.folder) : nil
        let date = Date()
        // A plain queue, not a task: waiting for the encode blocks this thread, which must not be one of
        // Swift concurrency's cooperative threads.
        DispatchQueue.global(qos: .userInitiated).async {
            let (own, png) = job.wait()
            let tEncoded = elapsedMs(since: t0)
            let tSave = DispatchTime.now().uptimeNanoseconds
            let result: Result<CaptureRecord, Error>? = store.map { s in
                Result { try s.save(png: png, original: PNGJob.encode(own, scale: scale), date: date, source: source) }
            }
            let saveMs = elapsedMs(since: tSave)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                let output = CaptureOutput.shared
                guard output.generation == gen else { return }
                // The crop shared the whole display frame's memory; keep only its own pixels (unless
                // the editor already replaced it with an expanded one).
                if output.latest?.image === image { output.latest?.image = own }
                switch result {
                case .success(let record):
                    Log.store.notice("saved \(record.name, privacy: .public) \(png.count, privacy: .public) bytes; encoded at +\(tEncoded, privacy: .public) save=\(saveMs, privacy: .public) on main at +\(elapsedMs(since: t0), privacy: .public) ms after deliver, \(MemoryUsage.summary, privacy: .public)")
                    output.latest?.record = record
                    LastScreen.attach(record: record.name, to: gen)
                    EditorWindowController.shared.captureSaved(id: gen, as: record)
                    HistoryCleaner.run()
                case .failure(let error):
                    Log.store.error("save failed: \(error.localizedDescription, privacy: .public)")
                    if let store { output.reportSaveFailure(error, folder: store.folder) }
                case nil: break
                }
            } }
        }
    }

    /// The unsaved capture `id` was expanded in the editor: its original is now `image`.
    func replaceLatest(_ image: CGImage, id: Int) {
        if latest?.id == id { latest?.image = image }
    }

    /// A deleted capture must not be reopened as "latest".
    func forget(_ record: CaptureRecord) {
        if latest?.record?.name == record.name { latest = nil }
    }

    /// A file for dragging the preview: the saved PNG, or a temporary copy of the encoded one.
    private func dragURL() -> URL? {
        if let url = latest?.record?.pngURL { return url }
        guard let job else { return nil }
        return TemporaryExport.write(job.wait().png)
    }

    /// One alert per folder per run, so an unwritable folder does not stack an alert per capture.
    private func reportSaveFailure(_ error: Error, folder: URL) {
        guard reportedFolders.insert(folder).inserted else { return }
        let alert = NSAlert()
        alert.messageText = "Klipp could not save the screenshot"
        alert.informativeText = "\(folder.path)\n\(error.localizedDescription)\n\nThe screenshot is still on the clipboard."
        AppActivation.bringToFront()
        alert.runModal()
    }
}

/// Prepares one capture off the main thread, once: its own copy of the pixels (the original, kept
/// for editing) and the finished image with rounded corners, encoded as PNG. Also the clipboard's
/// data provider: an app that pastes before the encode finishes waits for it; TIFF is made from the
/// PNG only if an app asks for it, so the finished bitmap is not kept (31 MB for a 5K screen).
final class PNGJob: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    private let condition = NSCondition()
    private var result: (own: CGImage, png: Data)?

    init(image: CGImage, scale: CGFloat) {
        super.init()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let own = Self.copy(image) ?? image
            let finished = AnnotationRenderer(scale: Double(scale)).flatten([], original: own) ?? own
            let start = DispatchTime.now().uptimeNanoseconds
            let png = Self.encode(finished, scale: scale)
            Log.clipboard.notice("png encoded \(png.count, privacy: .public) bytes in \(elapsedMs(since: start), privacy: .public) ms")
            condition.lock()
            result = (own, png)
            condition.broadcast()
            condition.unlock()
        }
    }

    func wait() -> (own: CGImage, png: Data) {
        condition.lock()
        defer { condition.unlock() }
        while result == nil { condition.wait() }
        return result!
    }

    static func encode(_ image: CGImage, scale: CGFloat) -> Data {
        bitmap(image, scale: scale).representation(using: .png, properties: [:]) ?? Data()
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        let (_, png) = wait()
        Log.clipboard.info("paste requested type=\(type.rawValue, privacy: .public)")
        switch type {
        case .png: item.setData(png, forType: .png)
        case .tiff: if let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        default: break
        }
    }

    /// The point size in the bitmap keeps Retina captures at their on-screen size where honoured.
    private static func bitmap(_ image: CGImage, scale: CGFloat) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        return rep
    }

    /// Redraws a crop into its own buffer so it stops referencing the full display frame.
    static func copy(_ image: CGImage) -> CGImage? {
        guard let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }
}

/// Files written for dragging when there is no saved PNG. Each export gets its own folder, so names
/// never collide; all of them are removed at launch and when the next capture arrives.
enum TemporaryExport {
    private static let root = FileManager.default.temporaryDirectory.appendingPathComponent("Klipp", isDirectory: true)

    static func write(_ png: Data) -> URL? {
        let dir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = dir.appendingPathComponent("\(CaptureStore.name(for: Date()) { _ in false }).png")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try png.write(to: url)
            return url
        } catch { return nil }
    }

    static func removeAll() { try? FileManager.default.removeItem(at: root) }
}
