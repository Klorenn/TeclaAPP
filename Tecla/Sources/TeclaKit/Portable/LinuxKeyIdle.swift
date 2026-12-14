#if os(Linux)
import Foundation
import Glibc
import Synchronization

/// Keyboard activity on Linux, as far as the desktop tells it.
///
/// The time since the last key event is the desktop's idle time, from the first source that
/// answers, in order: GNOME's Mutter, the freedesktop screen saver (KDE), XScreenSaver (X11).
/// All three count the mouse as well as the keyboard (`includesPointer`), and none can say a key
/// is held: here `anyKeyDown()` comes only from keys held in Tecla's own window
/// (`windowKeyActivity(down:)`). What protects a send while someone types in another program is
/// the 400 ms quiet rule, from the idle time: typing keeps it short.
///
/// The weak case: a desktop with none of the three (a Wayland desktop other than GNOME or KDE).
/// Then only the keys typed in Tecla's own window count, and keys typed elsewhere are not seen.
///
/// Nothing is linked: GIO, libX11 and libXss are loaded with `dlopen` when first needed, and a
/// missing library or symbol only means that source is skipped. A D-Bus call waits 100 ms at
/// most; the chain reuses a reading for 100 ms and skips a failing source for 10 s
/// (`IdleSourceChain`).
public struct SystemKeyIdle: KeyIdleProvider {
    private let layers = KeyIdleLayers(keyHeld: { false },
                                       systemSeconds: { LinuxIdleTime.chain.secondsIdle() },
                                       window: .shared)

    public init() {}

    /// A desktop source is in use, and it counts the mouse too.
    public static var includesPointer: Bool { LinuxIdleTime.chain.inUse }

    /// The Tecla window's own keys, from the bridge; any thread.
    public static func windowKeyActivity(down: Bool) { WindowKeyActivity.shared.record(down: down) }

    public func anyKeyDown() -> Bool { layers.anyKeyDown() }

    public func secondsSinceLastKeyEvent() -> Double { layers.secondsSinceLastKeyEvent() }
}

enum LinuxIdleTime {
    static let chain = IdleSourceChain(sources: [
        { GioIdle.shared.milliseconds(of: .mutter).map { $0 / 1000 } },
        { GioIdle.shared.milliseconds(of: .screenSaver).map { $0 / 1000 } },
        { X11Idle.shared.milliseconds().map { $0 / 1000 } },
    ])

    /// `dlopen` without making the library's symbols global; `nil` when it is not there.
    static func open(_ name: String) -> UnsafeMutableRawPointer? {
        dlopen(name, RTLD_NOW | RTLD_LOCAL)
    }

    /// The symbol as the C function type `T`; `nil` when it is not there.
    static func symbol<T>(_ library: UnsafeMutableRawPointer, _ name: String, as type: T.Type) -> T? {
        guard let pointer = dlsym(library, name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }
}

// MARK: - GIO (Mutter and the freedesktop screen saver, over the session bus)

/// The session bus through GIO (`libgio-2.0.so.0`), loaded on first use. Signatures from the
/// GIO and GLib reference manuals (docs.gtk.org/gio, docs.gtk.org/glib).
final class GioIdle: Sendable {
    static let shared = GioIdle()

    enum Service {
        /// `org.gnome.Mutter.IdleMonitor.GetIdletime() → (t)`, milliseconds.
        case mutter
        /// `org.freedesktop.ScreenSaver.GetSessionIdleTime() → (u)`, milliseconds (KDE).
        case screenSaver
    }

    /// Per call: at most this long, so two calls in one poll stay within 200 ms.
    static let timeoutMilliseconds: Int32 = 100

    // GBusType G_BUS_TYPE_SESSION; GDBusCallFlags G_DBUS_CALL_FLAGS_NONE.
    private static let sessionBus: Int32 = 2
    private static let noFlags: Int32 = 0

    // GDBusConnection* g_bus_get_sync(GBusType, GCancellable*, GError**)
    typealias BusGetSync = @convention(c) (Int32, OpaquePointer?, UnsafeMutablePointer<OpaquePointer?>?) -> OpaquePointer?
    // GVariant* g_dbus_connection_call_sync(GDBusConnection*, const gchar* bus_name,
    //   const gchar* object_path, const gchar* interface_name, const gchar* method_name,
    //   GVariant* parameters, const GVariantType* reply_type, GDBusCallFlags flags,
    //   gint timeout_msec, GCancellable*, GError**)
    typealias CallSync = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?,
                                         UnsafePointer<CChar>?, UnsafePointer<CChar>?, OpaquePointer?,
                                         OpaquePointer?, Int32, Int32, OpaquePointer?,
                                         UnsafeMutablePointer<OpaquePointer?>?) -> OpaquePointer?
    // const gchar* g_variant_get_type_string(GVariant*)
    typealias TypeString = @convention(c) (OpaquePointer?) -> UnsafePointer<CChar>?
    // GVariant* g_variant_get_child_value(GVariant*, gsize index)
    typealias ChildValue = @convention(c) (OpaquePointer?, UInt) -> OpaquePointer?
    // guint64 g_variant_get_uint64(GVariant*)
    typealias GetUInt64 = @convention(c) (OpaquePointer?) -> UInt64
    // guint32 g_variant_get_uint32(GVariant*)
    typealias GetUInt32 = @convention(c) (OpaquePointer?) -> UInt32
    // void g_variant_unref(GVariant*)
    typealias Unref = @convention(c) (OpaquePointer?) -> Void
    // void g_error_free(GError*)
    typealias ErrorFree = @convention(c) (OpaquePointer?) -> Void
    // void g_dbus_connection_set_exit_on_close(GDBusConnection*, gboolean exit_on_close)
    typealias SetExitOnClose = @convention(c) (OpaquePointer?, Int32) -> Void

    private struct Functions {
        let busGetSync: BusGetSync
        let callSync: CallSync
        let typeString: TypeString
        let childValue: ChildValue
        let getUInt64: GetUInt64
        let getUInt32: GetUInt32
        let unref: Unref
        let errorFree: ErrorFree
        let setExitOnClose: SetExitOnClose
    }

    private enum Library {
        case notLoaded
        case missing
        case loaded(Functions)
    }

    private struct State {
        var library = Library.notLoaded
        /// The shared session bus connection, kept for the life of the process.
        var connection: OpaquePointer?
    }

    private let state = Mutex(State())

    /// Idle milliseconds from `service`; `nil` when it cannot tell (no GIO, no session bus, the
    /// service is not there, an error or the timeout).
    func milliseconds(of service: Service) -> Double? {
        state.withLock { state in
            guard let functions = Self.functions(&state.library),
                  let connection = Self.connection(&state, functions) else { return nil }
            return Self.call(service, on: connection, functions)
        }
    }

    private static func functions(_ library: inout Library) -> Functions? {
        switch library {
        case .loaded(let functions): return functions
        case .missing: return nil
        case .notLoaded:
            let functions = load()
            library = functions.map(Library.loaded) ?? .missing
            return functions
        }
    }

    private static func load() -> Functions? {
        guard let gio = LinuxIdleTime.open("libgio-2.0.so.0"),
              let busGetSync = LinuxIdleTime.symbol(gio, "g_bus_get_sync", as: BusGetSync.self),
              let callSync = LinuxIdleTime.symbol(gio, "g_dbus_connection_call_sync", as: CallSync.self),
              let typeString = LinuxIdleTime.symbol(gio, "g_variant_get_type_string", as: TypeString.self),
              let childValue = LinuxIdleTime.symbol(gio, "g_variant_get_child_value", as: ChildValue.self),
              let getUInt64 = LinuxIdleTime.symbol(gio, "g_variant_get_uint64", as: GetUInt64.self),
              let getUInt32 = LinuxIdleTime.symbol(gio, "g_variant_get_uint32", as: GetUInt32.self),
              let unref = LinuxIdleTime.symbol(gio, "g_variant_unref", as: Unref.self),
              let errorFree = LinuxIdleTime.symbol(gio, "g_error_free", as: ErrorFree.self),
              let setExitOnClose = LinuxIdleTime.symbol(gio, "g_dbus_connection_set_exit_on_close", as: SetExitOnClose.self)
        else { return nil }
        return Functions(busGetSync: busGetSync, callSync: callSync, typeString: typeString,
                         childValue: childValue, getUInt64: getUInt64, getUInt32: getUInt32,
                         unref: unref, errorFree: errorFree, setExitOnClose: setExitOnClose)
    }

    /// Only a session bus that is announced: with neither `DBUS_SESSION_BUS_ADDRESS` nor
    /// `$XDG_RUNTIME_DIR/bus`, GIO would try to start one (`dbus-launch`), which Tecla must not.
    private static func connection(_ state: inout State, _ functions: Functions) -> OpaquePointer? {
        if let connection = state.connection { return connection }
        let environment = ProcessInfo.processInfo.environment
        let announced = environment["DBUS_SESSION_BUS_ADDRESS"].map { !$0.isEmpty } == true
            || environment["XDG_RUNTIME_DIR"].map { !$0.isEmpty && FileManager.default.fileExists(atPath: $0 + "/bus") } == true
        guard announced else { return nil }
        var error: OpaquePointer?
        let connection = functions.busGetSync(sessionBus, nil, &error)
        if let error { functions.errorFree(error) }
        // GIO's shared connection ends the process when the bus goes away; not Tecla.
        if let connection { functions.setExitOnClose(connection, 0) }
        state.connection = connection
        return connection
    }

    private static func call(_ service: Service, on connection: OpaquePointer, _ functions: Functions) -> Double? {
        let (name, path, method, replyType) = switch service {
        case .mutter: ("org.gnome.Mutter.IdleMonitor", "/org/gnome/Mutter/IdleMonitor/Core", "GetIdletime", "(t)")
        case .screenSaver: ("org.freedesktop.ScreenSaver", "/org/freedesktop/ScreenSaver", "GetSessionIdleTime", "(u)")
        }
        var error: OpaquePointer?
        let reply = functions.callSync(connection, name, path, name, method, nil, nil, noFlags,
                                       timeoutMilliseconds, nil, &error)
        if let error { functions.errorFree(error) }
        guard let reply else { return nil }
        defer { functions.unref(reply) }
        guard let type = functions.typeString(reply), String(cString: type) == replyType,
              let value = functions.childValue(reply, 0) else { return nil }
        defer { functions.unref(value) }
        return service == .mutter ? Double(functions.getUInt64(value)) : Double(functions.getUInt32(value))
    }
}

// MARK: - XScreenSaver (X11)

/// `XScreenSaverQueryInfo` through `libX11.so.6` and `libXss.so.1`, loaded on first use and only
/// with `DISPLAY` set. Signatures from the Xlib manual and the XScreenSaver extension's man page
/// (`Xss(3)`, `<X11/extensions/scrnsaver.h>`).
final class X11Idle: Sendable {
    static let shared = X11Idle()

    // Display* XOpenDisplay(const char* display_name)
    typealias OpenDisplay = @convention(c) (UnsafePointer<CChar>?) -> OpaquePointer?
    // Window XDefaultRootWindow(Display*)   (Window: XID, unsigned long)
    typealias DefaultRootWindow = @convention(c) (OpaquePointer?) -> CUnsignedLong
    // int XFree(void*)
    typealias Free = @convention(c) (UnsafeMutableRawPointer?) -> Int32
    // Bool XScreenSaverQueryExtension(Display*, int* event_base, int* error_base)
    typealias QueryExtension = @convention(c) (OpaquePointer?, UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<Int32>?) -> Int32
    // XScreenSaverInfo* XScreenSaverAllocInfo(void)
    typealias AllocInfo = @convention(c) () -> UnsafeMutableRawPointer?
    // Status XScreenSaverQueryInfo(Display*, Drawable, XScreenSaverInfo*)   (Drawable: XID)
    typealias QueryInfo = @convention(c) (OpaquePointer?, CUnsignedLong, UnsafeMutableRawPointer?) -> Int32

    /// `XScreenSaverInfo { Window window; int state; int kind; unsigned long til_or_since;
    /// unsigned long idle; unsigned long eventMask; }`: where `idle` (milliseconds) is.
    static let idleOffset = 2 * MemoryLayout<CUnsignedLong>.size + 2 * MemoryLayout<Int32>.size

    private struct Functions {
        let defaultRootWindow: DefaultRootWindow
        let free: Free
        let allocInfo: AllocInfo
        let queryInfo: QueryInfo
    }

    private struct State {
        var tried = false
        var functions: Functions?
        var display: OpaquePointer?
        var root: CUnsignedLong = 0
    }

    private let state = Mutex(State())

    /// Idle milliseconds of the X display; `nil` with no display, library or extension.
    func milliseconds() -> Double? {
        state.withLock { state in
            if !state.tried {
                state.tried = true
                Self.open(&state)
            }
            guard let functions = state.functions, let display = state.display,
                  let info = functions.allocInfo() else { return nil }
            defer { _ = functions.free(info) }
            guard functions.queryInfo(display, state.root, info) != 0 else { return nil }
            return Double(info.load(fromByteOffset: Self.idleOffset, as: CUnsignedLong.self))
        }
    }

    /// Once: a display that has the extension, or nothing. Without the extension a query would be
    /// an X error, which ends the process; so it is checked first.
    private static func open(_ state: inout State) {
        guard let name = ProcessInfo.processInfo.environment["DISPLAY"], !name.isEmpty,
              let x11 = LinuxIdleTime.open("libX11.so.6"),
              let xss = LinuxIdleTime.open("libXss.so.1"),
              let openDisplay = LinuxIdleTime.symbol(x11, "XOpenDisplay", as: OpenDisplay.self),
              let defaultRootWindow = LinuxIdleTime.symbol(x11, "XDefaultRootWindow", as: DefaultRootWindow.self),
              let free = LinuxIdleTime.symbol(x11, "XFree", as: Free.self),
              let queryExtension = LinuxIdleTime.symbol(xss, "XScreenSaverQueryExtension", as: QueryExtension.self),
              let allocInfo = LinuxIdleTime.symbol(xss, "XScreenSaverAllocInfo", as: AllocInfo.self),
              let queryInfo = LinuxIdleTime.symbol(xss, "XScreenSaverQueryInfo", as: QueryInfo.self),
              let display = openDisplay(nil)
        else { return }
        var eventBase: Int32 = 0, errorBase: Int32 = 0
        guard queryExtension(display, &eventBase, &errorBase) != 0 else { return }
        state.functions = Functions(defaultRootWindow: defaultRootWindow, free: free, allocInfo: allocInfo, queryInfo: queryInfo)
        state.display = display
        state.root = defaultRootWindow(display)
    }
}
#endif
