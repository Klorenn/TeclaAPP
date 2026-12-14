import Foundation
import Synchronization

// The part of `SystemKeyIdle` off macOS that does not depend on the system: how its sources are
// layered, the 30 s staleness rule (per source), the Tecla window's own keys and focus, Linux's
// choice of mode and the short reuse of a reading. `WindowsKeyIdle.swift` and `LinuxKeyIdle.swift`
// only plug the system's sources in; this file is compiled and tested on every system, the Mac
// included.

/// Seconds on a monotonic clock: never goes back, whatever happens to the time of day.
func monotonicSeconds() -> Double {
    (ContinuousClock.now - monotonicOrigin) / .seconds(1)
}

private let monotonicOrigin = ContinuousClock.now

/// What the Tecla window itself reports through the bridge, for the whole process; any thread.
///
/// - Keys: `down` true while any key is held in the window, false when none is. Each report is a
///   key event at that moment. Only that is kept; never which key.
/// - Focus: `focused(true)` arrives when the window comes to the front and is repeated every 2 s
///   while it stays there; `focused(false)` when it goes behind. Focus counts only while a `true`
///   is less than `focusExpiresAfter` old, so a lost blur or a dead window fails closed. Gaining
///   focus is stamped as a key event, so the 400 ms quiet rule starts there: that only covers a
///   key released just before. A key pressed before the window came to the front and still held
///   is invisible to the window (no auto-repeat reaches it, and modifiers never repeat). The
///   window reports a modifier it sees held on pointer and focus events as `keyActivity(down:
///   true)`, which covers Shift, Ctrl, Alt and the like; any other key held across the change
///   is not seen.
final class WindowSignals: Sendable {
    /// What `SystemKeyIdle.windowKeyActivity(down:)` and `windowFocus(_:)` feed.
    static let shared = WindowSignals()

    static let focusExpiresAfter: Double = 5

    private struct State {
        var held = false
        var lastKeyEvent: Double?
        var lastFocused: Double?
        var focusGained: Double?
    }

    private let state = Mutex(State())
    private let now: @Sendable () -> Double

    init(now: @escaping @Sendable () -> Double = monotonicSeconds) {
        self.now = now
    }

    func keyActivity(down: Bool) {
        let time = now()
        state.withLock {
            $0.held = down
            $0.lastKeyEvent = time
        }
    }

    func focus(_ focused: Bool) {
        let time = now()
        state.withLock { state in
            guard focused else { state.lastFocused = nil; return }
            if !Self.isFocused(state, at: time) { state.focusGained = time }
            state.lastFocused = time
        }
    }

    /// A key held in the window, judged against the window's own last key event (30 s rule).
    func keyHeld() -> Bool {
        let time = now()
        return state.withLock { state in
            guard state.held, let last = state.lastKeyEvent else { return false }
            return time - last <= KeyIdleLayers.staleAfter
        }
    }

    /// Seconds since the window's last key report; `nil` before the first one.
    func secondsSinceKeyEvent() -> Double? {
        let time = now()
        return state.withLock { $0.lastKeyEvent.map { max(0, time - $0) } }
    }

    /// The window is in front: a `focused(true)` less than `focusExpiresAfter` old, no `false` since.
    func isFocused() -> Bool {
        let time = now()
        return state.withLock { Self.isFocused($0, at: time) }
    }

    /// Seconds since the window last came to the front; `nil` while it is not in front.
    func secondsSinceFocusGained() -> Double? {
        let time = now()
        return state.withLock { state in
            guard Self.isFocused(state, at: time), let gained = state.focusGained else { return nil }
            return max(0, time - gained)
        }
    }

    private static func isFocused(_ state: State, at time: Double) -> Bool {
        guard let last = state.lastFocused else { return false }
        return time - last <= focusExpiresAfter
    }
}

/// The system's own view of the keyboard, where it has one: a key held now, and seconds since its
/// last event (keys only, or keys and pointer: `includesPointer`). `nil` when it cannot tell.
struct SystemKeySource: Sendable {
    let keyHeld: @Sendable () -> Bool
    let secondsSinceLastEvent: @Sendable () -> Double?
}

/// A `KeyIdleProvider` from layered sources.
///
/// With a system source (Windows; Linux on X11):
/// - The time since the last key event is the smallest of the system's and the window's. If the
///   system cannot answer (a failed read), it is 0, whatever the window says: where Tecla cannot
///   know, it does not send.
/// - A key is down if a source says one is held and that same source had an event in the last
///   `staleAfter` seconds. As on the Mac: a held state with no event for that long is a key-up
///   lost (sleep, a re-plug, a window reloaded), a latch or a remapper's virtual key, and would
///   hold every send back for ever; a key really held keeps sending events (auto-repeat). Where
///   the system's only time counts the pointer too (Windows' `GetLastInputInfo`, X11), that is
///   the time its held state is judged against.
///
/// Without one (`system` nil: Linux on Wayland or with nothing to ask), only the window can see
/// the keys, and only while it is in front: then everything comes from the window, and the last
/// key event is at the latest when it came to the front. While it is not in front the time is 0
/// (someone may be typing elsewhere), so nothing is sent.
struct KeyIdleLayers: KeyIdleProvider {
    /// Seconds without an event after which a source's held state is stale (the Mac's limit).
    static let staleAfter: Double = 30
    let system: SystemKeySource?
    let window: WindowSignals

    func secondsSinceLastKeyEvent() -> Double {
        guard let system else {
            guard let focusGained = window.secondsSinceFocusGained() else { return 0 }
            return min(focusGained, window.secondsSinceKeyEvent() ?? focusGained)
        }
        guard let seconds = system.secondsSinceLastEvent() else { return 0 }
        return min(seconds, window.secondsSinceKeyEvent() ?? seconds)
    }

    func anyKeyDown() -> Bool {
        guard let system else { return window.isFocused() && window.keyHeld() }
        if window.keyHeld() { return true }
        guard let seconds = system.secondsSinceLastEvent(), seconds <= Self.staleAfter else { return false }
        return system.keyHeld()
    }
}

/// How Linux learns about the keyboard, decided once at first use.
enum LinuxKeyIdleMode: Equatable, Sendable {
    /// X11: keys held from `XQueryKeymap`, idle time from XScreenSaver (pointer included).
    case x11
    /// Wayland, no display, or the X libraries or extension missing: only the window, in front.
    case windowFocus

    /// XScreenSaver's idle time counts the mouse too.
    var includesPointer: Bool { self == .x11 }

    /// Tecla sends only while its window is in front.
    var needsWindowFocus: Bool { self == .windowFocus }

    /// Window-focus mode and the window not in front (never was, went behind, or no news for
    /// `focusExpiresAfter`): nothing can be sent until it is, so there is no point waiting.
    func waitingForWindowFocus(_ window: WindowSignals) -> Bool {
        needsWindowFocus && !window.isFocused()
    }

    /// X11 only with `DISPLAY` set, `WAYLAND_DISPLAY` unset or empty and `XDG_SESSION_TYPE` not
    /// `wayland` (on Wayland the X server, XWayland, only sees input sent to X programs; a sandbox
    /// or launcher may hide `WAYLAND_DISPLAY` but not the session type). Unset, empty, `x11`,
    /// `tty` (a plain `startx`) or anything else allow X11. Only then are the X libraries tried
    /// (`x11Available`).
    static func choose(environment: (String) -> String?, x11Available: () -> Bool) -> LinuxKeyIdleMode {
        func isSet(_ name: String) -> Bool { environment(name).map { !$0.isEmpty } == true }
        let session = environment("XDG_SESSION_TYPE")?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard isSet("DISPLAY"), !isSet("WAYLAND_DISPLAY"), session != "wayland", x11Available() else { return .windowFocus }
        return .x11
    }
}

/// A reading reused for a moment: the session asks twice per 50 ms poll (`anyKeyDown`, then
/// `secondsSinceLastKeyEvent`), and both calls should cost one query. Kept short (20 ms) so a key
/// pressed just after a reading is seen at the next poll.
final class ShortReuse<Value: Sendable>: Sendable {
    static var reuseFor: Double { 0.02 }

    private let read: @Sendable () -> Value
    private let now: @Sendable () -> Double
    private let last: Mutex<(at: Double, value: Value)?>

    init(now: @escaping @Sendable () -> Double = monotonicSeconds, read: @escaping @Sendable () -> Value) {
        self.read = read
        self.now = now
        last = Mutex(nil)
    }

    func value() -> Value {
        let time = now()
        if let cached = last.withLock({ $0 }), time >= cached.at, time - cached.at < Self.reuseFor {
            return cached.value
        }
        let value = read()
        last.withLock { $0 = (time, value) }
        return value
    }
}

#if canImport(CoreGraphics)
extension SystemKeyIdle {
    /// The Mac's source counts keys only.
    public static var includesPointer: Bool { false }

    /// The Mac sees every key in the background: the window never needs to be in front.
    public static var needsWindowFocus: Bool { false }

    /// Nothing to do on the Mac: its source already sees every key, the window's included.
    public static func windowKeyActivity(down: Bool) {}

    /// Nothing to do on the Mac.
    public static func windowFocus(_ focused: Bool) {}

    /// The Mac never waits for the window.
    public static var waitingForWindowFocus: Bool { false }
}
#endif
