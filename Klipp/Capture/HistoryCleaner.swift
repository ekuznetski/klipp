import Foundation
import KlippCore

/// Moves screenshots older than the retention setting to the Trash. Runs at launch and after each
/// capture; with the default (keep forever) it does nothing.
enum HistoryCleaner {
    @MainActor static func run() {
        let days = CaptureSettings.retentionDays
        guard days > 0 else { return }
        let store = CaptureStore(folder: CaptureSettings.folder)
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        DispatchQueue.global(qos: .utility).async {
            let old = store.list().filter { $0.date < cutoff && $0.date != .distantPast }
            guard !old.isEmpty else { return }
            Log.store.notice("auto-clean: \(old.count, privacy: .public) screenshots older than \(days, privacy: .public) days to the Trash")
            let fm = FileManager.default
            for r in old {
                try? fm.trashItem(at: r.pngURL, resultingItemURL: nil)
                try? fm.trashItem(at: r.originalURL.deletingLastPathComponent(), resultingItemURL: nil)
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { EditorWindowController.shared.historyChanged() } }
        }
    }
}
