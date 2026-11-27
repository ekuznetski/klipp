import AppKit

/// macOS ignores cursor changes from an app that is not active, and since macOS 14 an app cannot
/// make itself active from a global hotkey. The window server connection property
/// "SetsCursorInBackground" lifts that restriction. It is private API, looked up at run time:
/// if a future macOS removes it, capture still works with the arrow cursor.
enum BackgroundCursor {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32

    static func enable() {
        let handle = dlopen(nil, RTLD_NOW)
        guard let mainSym = dlsym(handle, "CGSMainConnectionID") ?? dlsym(handle, "_CGSDefaultConnection"),
              let setSym = dlsym(handle, "CGSSetConnectionProperty") else { return }
        let connection = unsafeBitCast(mainSym, to: MainConnection.self)()
        let set = unsafeBitCast(setSym, to: SetProperty.self)
        _ = set(connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}
