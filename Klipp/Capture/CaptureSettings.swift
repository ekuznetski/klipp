import Foundation

enum CaptureSettings {
    static let dimKey = "dimWhileSelecting"
    static let autosaveKey = "autosave"
    static let folderKey = "historyFolder"
    static let openEditorKey = "openEditorAfterCapture"
    static let retentionKey = "historyRetentionDays"

    static var dimWhileSelecting: Bool { UserDefaults.standard.object(forKey: dimKey) as? Bool ?? true }
    static var autosave: Bool { UserDefaults.standard.object(forKey: autosaveKey) as? Bool ?? true }
    static var openEditorAfterCapture: Bool { UserDefaults.standard.bool(forKey: openEditorKey) }
    /// 0 keeps history forever.
    static var retentionDays: Int { UserDefaults.standard.integer(forKey: retentionKey) }

    static let defaultFolder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Klipp", isDirectory: true)

    static var folder: URL {
        get { UserDefaults.standard.string(forKey: folderKey).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultFolder }
        set { UserDefaults.standard.set(newValue.path, forKey: folderKey) }
    }
}
