import Foundation
import KlippCore

/// When the capture overlay dims the screen.
enum DimMode: String, CaseIterable {
    /// Never dims; the selection shows only its border.
    case never
    /// Dims around the selection while it is dragged, not while hovering (as in Shottr).
    case whileDragging
    /// Dims everything except the window under the cursor or the selection.
    case always
}

/// How the loupe next to the cursor looks during a capture.
enum LoupeStyle: String, CaseIterable {
    /// The glass lens: refraction at the rim, slight colour fringes, a hairline light.
    case glass
    /// The same 8x magnification, flat, with a thin even border.
    case plain
    /// No loupe; the crosshair and guides only.
    case off
}

enum CaptureSettings {
    static let dimKey = "dimMode"
    /// The earlier on/off setting; read once so "off" stays off.
    private static let legacyDimKey = "dimWhileSelecting"
    static let autosaveKey = "autosave"
    static let folderKey = "historyFolder"
    static let openEditorKey = "openEditorAfterCapture"
    static let retentionKey = "historyRetentionDays"
    static let previewSecondsKey = "previewVisibleSeconds"
    static let loupeKey = "loupeStyle"
    static let stitchGapKey = "stitchGap"

    static var dimMode: DimMode {
        let d = UserDefaults.standard
        if let raw = d.string(forKey: dimKey), let mode = DimMode(rawValue: raw) { return mode }
        return d.object(forKey: legacyDimKey) as? Bool == false ? .never : .whileDragging
    }
    static var autosave: Bool { UserDefaults.standard.object(forKey: autosaveKey) as? Bool ?? true }
    /// Pixels between stitched screenshots: the last one picked in the history menu.
    static var stitchGap: Int {
        get { UserDefaults.standard.object(forKey: stitchGapKey) as? Int ?? Stitch.defaultGap }
        set { UserDefaults.standard.set(newValue, forKey: stitchGapKey) }
    }
    static var openEditorAfterCapture: Bool { UserDefaults.standard.bool(forKey: openEditorKey) }
    /// 0 keeps history forever.
    static var retentionDays: Int { UserDefaults.standard.integer(forKey: retentionKey) }

    /// How long the preview stays after a capture; 0 keeps it until it is closed.
    static var previewSeconds: Int { UserDefaults.standard.object(forKey: previewSecondsKey) as? Int ?? 5 }

    static var loupeStyle: LoupeStyle {
        UserDefaults.standard.string(forKey: loupeKey).flatMap(LoupeStyle.init(rawValue:)) ?? .glass
    }

    static let defaultFolder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Klipp", isDirectory: true)

    static var folder: URL {
        get { UserDefaults.standard.string(forKey: folderKey).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultFolder }
        set { UserDefaults.standard.set(newValue.path, forKey: folderKey) }
    }
}
