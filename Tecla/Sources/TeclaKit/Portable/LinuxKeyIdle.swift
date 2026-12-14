#if os(Linux)
import Foundation
import Glibc
import Synchronization

/// Keyboard activity on Linux. Where Tecla cannot know whether someone is typing, it does not
/// send. Two modes, chosen once at first use (`LinuxKeyIdleMode`):
///
/// - **X11** (`DISPLAY` set, `WAYLAND_DISPLAY` unset or empty, `XDG_SESSION_TYPE` not `wayland`,
///   libX11 and libXss present, the XScreenSaver extension on the server): a key held from
///   `XQueryKeymap` (every keyboard), the time since the last event from XScreenSaver's idle
///   time, which counts the mouse as well (`includesPointer`). A held key keeps sending
///   auto-repeat events, so it stays fresh; one with no input for 30 s is stale and ignored. The
///   window's own keys are added on top. If XScreenSaver cannot be read, the keyboard counts as
///   busy.
///   Limits: a key that does not auto-repeat goes stale after 30 s with no other input, and is
///   then not seen: a modifier held alone (Shift, Ctrl…), and any key with auto-repeat off
///   (`xset r off`, or turned off for that key).
/// - **Window focus** (Wayland, no display, or the X libraries missing): the system does not let a
///   program know about keys typed in other programs. Tecla then talks to the keyboard only while
///   its own window is in front (`windowFocus(_:)`, repeated every 2 s, expiring after 5 s), where
///   the window sees the keys typed in it (`windowKeyActivity(down:)`). With the window behind,
///   hidden or closed, nothing is sent: the battery is not refreshed in the background and no
///   low-battery notice can fire until the window is in front again. `needsWindowFocus` is true,
///   and `waitingForWindowFocus` while the window is not in front.
///   Limit: a key pressed before the window came to the front and still held is invisible (no
///   auto-repeat reaches the window for it). Coming to the front counts as a key event, so the
///   400 ms quiet rule starts there, but that only covers a key released just before. The window
///   reports a modifier it sees held on pointer and focus events as a key held, which covers
///   Shift, Ctrl, Alt and the like; any other key held across the change is not seen.
///
/// Nothing is linked: libX11 and libXss are loaded with `dlopen`, and a missing library or symbol
/// only means window-focus mode. Opening a display that is set but unreachable may block the first
/// use for as long as Xlib takes to give up.
public struct SystemKeyIdle: KeyIdleProvider {
    private let layers = KeyIdleLayers(system: LinuxIdleTime.mode == .x11 ? LinuxIdleTime.x11Source : nil,
                                       window: .shared)

    public init() {}

    /// X11 mode: XScreenSaver's idle time counts the mouse too.
    public static var includesPointer: Bool { LinuxIdleTime.mode.includesPointer }

    /// Window-focus mode: Tecla sends only while its window is in front.
    public static var needsWindowFocus: Bool { LinuxIdleTime.mode.needsWindowFocus }

    /// Window-focus mode and the window not in front now: a send would only wait and give up.
    public static var waitingForWindowFocus: Bool { LinuxIdleTime.mode.waitingForWindowFocus(.shared) }

    /// The Tecla window's own keys, from the bridge; any thread.
    public static func windowKeyActivity(down: Bool) { WindowSignals.shared.keyActivity(down: down) }

    /// The Tecla window came to the front (`true`, repeated every 2 s) or went behind (`false`),
    /// from the bridge; any thread. Recorded in X11 mode too, where it changes nothing.
    public static func windowFocus(_ focused: Bool) { WindowSignals.shared.focus(focused) }

    public func anyKeyDown() -> Bool { layers.anyKeyDown() }

    public func secondsSinceLastKeyEvent() -> Double { layers.secondsSinceLastKeyEvent() }
}

enum LinuxIdleTime {
    static let mode = LinuxKeyIdleMode.choose(environment: { ProcessInfo.processInfo.environment[$0] },
                                              x11Available: { X11Idle.shared.open() })

    /// Two calls per poll, one query: idle seconds reused for 20 ms. A failed read is `nil`, which
    /// `KeyIdleLayers` takes as busy.
    private static let idleSeconds = ShortReuse { X11Idle.shared.idleMilliseconds().map { $0 / 1000 } }

    static let x11Source = SystemKeySource(keyHeld: { X11Idle.shared.anyKeyDown() },
                                           secondsSinceLastEvent: { idleSeconds.value() })
}

// MARK: - X11

/// libX11 (`libX11.so.6`) and XScreenSaver (`libXss.so.1`), loaded with `dlopen`. Every Xlib call
/// goes through one mutex. Signatures from the Xlib manual (XOpenDisplay, XDefaultRootWindow,
/// XQueryKeymap, XFree) and the XScreenSaver extension's man page (`Xss(3)`,
/// `<X11/extensions/scrnsaver.h>`).
final class X11Idle: Sendable {
    static let shared = X11Idle()

    // Display* XOpenDisplay(const char* display_name)
    typealias OpenDisplay = @convention(c) (UnsafePointer<CChar>?) -> OpaquePointer?
    // int XCloseDisplay(Display*)
    typealias CloseDisplay = @convention(c) (OpaquePointer?) -> Int32
    // Window XDefaultRootWindow(Display*)   (Window: XID, unsigned long)
    typealias DefaultRootWindow = @convention(c) (OpaquePointer?) -> CUnsignedLong
    // int XQueryKeymap(Display*, char keys_return[32])
    typealias QueryKeymap = @convention(c) (OpaquePointer?, UnsafeMutablePointer<CChar>?) -> Int32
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

    private struct Connection {
        let display: OpaquePointer
        let root: CUnsignedLong
        let queryKeymap: QueryKeymap
        let free: Free
        let allocInfo: AllocInfo
        let queryInfo: QueryInfo
    }

    private struct State {
        var tried = false
        var connection: Connection?
    }

    private let state = Mutex(State())

    /// Opens the display once (`$DISPLAY`); true if it has the XScreenSaver extension. Without the
    /// extension a query would be an X error, which ends the process: so it is checked here.
    func open() -> Bool {
        state.withLock { state in
            if !state.tried {
                state.tried = true
                state.connection = Self.connect()
            }
            return state.connection != nil
        }
    }

    /// Idle milliseconds of the X display (keyboard and pointer); `nil` if it cannot be read.
    func idleMilliseconds() -> Double? {
        state.withLock { state in
            guard let connection = state.connection, let info = connection.allocInfo() else { return nil }
            defer { _ = connection.free(info) }
            guard connection.queryInfo(connection.display, connection.root, info) != 0 else { return nil }
            return Double(info.load(fromByteOffset: Self.idleOffset, as: CUnsignedLong.self))
        }
    }

    /// Any key of any keyboard down now (a bit set in the 32-byte keymap).
    func anyKeyDown() -> Bool {
        state.withLock { state in
            guard let connection = state.connection else { return false }
            var keys = [CChar](repeating: 0, count: 32)
            _ = connection.queryKeymap(connection.display, &keys)
            return keys.contains { $0 != 0 }
        }
    }

    private static func connect() -> Connection? {
        guard let x11 = dlopen("libX11.so.6", RTLD_NOW | RTLD_LOCAL),
              let xss = dlopen("libXss.so.1", RTLD_NOW | RTLD_LOCAL),
              let openDisplay = symbol(x11, "XOpenDisplay", as: OpenDisplay.self),
              let closeDisplay = symbol(x11, "XCloseDisplay", as: CloseDisplay.self),
              let defaultRootWindow = symbol(x11, "XDefaultRootWindow", as: DefaultRootWindow.self),
              let queryKeymap = symbol(x11, "XQueryKeymap", as: QueryKeymap.self),
              let free = symbol(x11, "XFree", as: Free.self),
              let queryExtension = symbol(xss, "XScreenSaverQueryExtension", as: QueryExtension.self),
              let allocInfo = symbol(xss, "XScreenSaverAllocInfo", as: AllocInfo.self),
              let queryInfo = symbol(xss, "XScreenSaverQueryInfo", as: QueryInfo.self),
              let display = openDisplay(nil)
        else { return nil }
        var eventBase: Int32 = 0, errorBase: Int32 = 0
        guard queryExtension(display, &eventBase, &errorBase) != 0 else {
            _ = closeDisplay(display)
            return nil
        }
        return Connection(display: display, root: defaultRootWindow(display), queryKeymap: queryKeymap,
                          free: free, allocInfo: allocInfo, queryInfo: queryInfo)
    }

    /// The symbol as the C function type `T`; `nil` when it is not there.
    private static func symbol<T>(_ library: UnsafeMutableRawPointer, _ name: String, as type: T.Type) -> T? {
        guard let pointer = dlsym(library, name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }
}
#endif
