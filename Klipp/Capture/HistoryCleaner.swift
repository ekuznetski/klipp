import Foundation
import KlippCore

/// Moves screenshots older than the retention setting to the Trash. Runs at launch, after each
/// capture and about once a day; with the default (keep forever) it does nothing. The capture open
/// in the editor is never touched.
enum HistoryCleaner {
    @MainActor private static var timer: Timer?

    /// Starts the daily run; the first run happens now.
    @MainActor static func start() {
        run()
        timer = Timer.scheduledTimer(withTimeInterval: 86_400, repeats: true) { _ in
            MainActor.assumeIsolated { run() }
        }
        timer?.tolerance = 3_600
    }

    @MainActor static func run() {
        let days = CaptureSettings.retentionDays
        guard days > 0 else { return }
        let store = CaptureStore(folder: CaptureSettings.folder)
        let open = EditorWindowController.shared.openCaptureName
        DispatchQueue.global(qos: .utility).async {
            let old = HistoryRetention.expired(store.list(), days: days, now: Date(), open: open)
            guard !old.isEmpty else { return }
            let fm = FileManager.default
            for r in old {
                do {
                    try fm.trashItem(at: r.pngURL, resultingItemURL: nil)
                } catch CocoaError.fileNoSuchFile {
                } catch {
                    Log.store.error("auto-clean: could not trash \(r.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    continue
                }
                do {
                    try fm.trashItem(at: r.originalURL.deletingLastPathComponent(), resultingItemURL: nil)
                    Log.store.notice("auto-clean: trashed \(r.name, privacy: .public), older than \(days, privacy: .public) days")
                } catch {
                    Log.store.error("auto-clean: could not trash the folder of \(r.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { EditorWindowController.shared.historyChanged() } }
        }
    }
}
