import Foundation
import os

/// Unified logging for Klipp, one category per area. Read with:
/// `log show --last 30m --info --predicate 'subsystem == "com.ekuznetski.klipp"'`
/// Notices and errors are kept on disk; info lines only while they fit in memory.
/// Paths and names of screenshots are logged in the clear: they are the user's own files and
/// the log stays on this Mac.
public enum Log {
    public static let subsystem = "com.ekuznetski.klipp"
    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let hotkey = Logger(subsystem: subsystem, category: "hotkey")
    public static let capture = Logger(subsystem: subsystem, category: "capture")
    public static let clipboard = Logger(subsystem: subsystem, category: "clipboard")
    public static let store = Logger(subsystem: subsystem, category: "store")
    public static let editor = Logger(subsystem: subsystem, category: "editor")
    public static let preview = Logger(subsystem: subsystem, category: "preview")
}

/// Milliseconds since `start`, for timing log lines.
public func elapsedMs(since start: UInt64) -> Int {
    Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
}
