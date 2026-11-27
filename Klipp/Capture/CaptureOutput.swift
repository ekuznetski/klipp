import AppKit
import KlippCore

/// What happens to a finished capture: clipboard, preview at the cursor, history folder.
/// The preview appears at once from the in-memory image; PNG encoding, clipboard and disk writes run
/// off the main thread so nothing on screen waits for them.
@MainActor
final class CaptureOutput {
    static let shared = CaptureOutput()

    /// The latest capture, also when autosave is off (then it exists only here, until saved by hand).
    private(set) var latest: (image: CGImage, scale: CGFloat, record: CaptureRecord?)?

    func deliver(_ image: CGImage, scale: CGFloat) {
        latest = (image, scale, nil)
        PreviewPanel.shared.show(image: image, scale: scale, near: NSEvent.mouseLocation,
                                 onOpen: {}, fileURL: { [weak self] in self?.latest?.record?.pngURL })

        let store = CaptureSettings.autosave ? CaptureStore(folder: CaptureSettings.folder) : nil
        let date = Date()
        Task.detached(priority: .userInitiated) {
            let rep = NSBitmapImageRep(cgImage: image)
            rep.size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
            guard let png = rep.representation(using: .png, properties: [:]) else { return }
            Self.copyToClipboard(png: png, tiff: rep.tiffRepresentation)
            guard let store else { return }
            do {
                let record = try store.save(png: png, date: date)
                await MainActor.run {
                    let output = CaptureOutput.shared
                    if output.latest?.image === image { output.latest?.record = record }
                }
            } catch {
                await MainActor.run { Self.reportSaveFailure(error, folder: store.folder) }
            }
        }
    }

    /// PNG and TIFF; the point size in the bitmap keeps Retina captures at their on-screen size in
    /// apps that honour it.
    nonisolated private static func copyToClipboard(png: Data, tiff: Data?) {
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff { item.setData(tiff, forType: .tiff) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    private static func reportSaveFailure(_ error: Error, folder: URL) {
        let alert = NSAlert()
        alert.messageText = "Klipp could not save the screenshot"
        alert.informativeText = "\(folder.path)\n\(error.localizedDescription)\n\nThe screenshot is still on the clipboard."
        NSApp.activate()
        alert.runModal()
    }
}
