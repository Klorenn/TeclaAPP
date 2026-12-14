#if os(Windows)
import Foundation
import Synchronization
import WinSDK

/// Keyboard activity on Windows, from every keyboard (not just the AULA).
///
/// - A key held: `GetAsyncKeyState` over the virtual keys 0x08…0xFE (never 0x01…0x06, the mouse
///   buttons), high bit only: the low bit is "toggled", so Caps Lock on is not a key held.
/// - The last key event: a Raw Input listener for keyboards (`keyIdleListener`). If it cannot
///   start, `GetLastInputInfo`, which counts the mouse too (`includesPointer` then says so).
/// - The Tecla window's own keys (`windowKeyActivity(down:)`), and the same 30 s staleness rule
///   as the Mac (`KeyIdleLayers`).
///
/// No global hook and nothing that needs administrator rights.
public struct SystemKeyIdle: KeyIdleProvider {
    private let layers = KeyIdleLayers(keyHeld: { WindowsKeyListener.anyKeyHeld() },
                                       systemSeconds: { WindowsKeyListener.secondsSinceLastEvent() },
                                       window: .shared)

    public init() {
        WindowsKeyListener.startOnce()
    }

    /// The source in use counts the mouse too (`GetLastInputInfo`, when Raw Input is not available).
    public static var includesPointer: Bool { WindowsKeyListener.usesLastInputInfo }

    /// The Tecla window's own keys, from the bridge; any thread.
    public static func windowKeyActivity(down: Bool) { WindowKeyActivity.shared.record(down: down) }

    public func anyKeyDown() -> Bool { layers.anyKeyDown() }

    public func secondsSinceLastKeyEvent() -> Double { layers.secondsSinceLastKeyEvent() }
}

/// The Raw Input listener: its own thread, a message-only window, keyboards registered with
/// `RIDEV_INPUTSINK` (events arrive while another program has the focus). Started once per
/// process, on the first `SystemKeyIdle()`, and kept until the process ends.
enum WindowsKeyListener {
    private enum Mode: UInt8 {
        case notStarted, starting, rawInput, lastInputInfo
    }

    private static let mode = Atomic<UInt8>(Mode.notStarted.rawValue)
    /// `GetTickCount64()` of the last keyboard event; 0 before the first.
    private static let lastKeyTick = Atomic<UInt64>(0)

    /// `HWND_MESSAGE`, a macro cast that Swift does not import: the parent of a message-only window.
    private static var messageOnlyParent: HWND? { HWND(bitPattern: -3) }
    /// `WM_INPUT`.
    private static let inputMessage: UINT = 0x00FF
    /// `RIDEV_INPUTSINK`.
    private static let inputSink: DWORD = 0x0000_0100
    private static let className = "TeclaKeyIdleListener"

    static var usesLastInputInfo: Bool {
        switch Mode(rawValue: mode.load(ordering: .acquiring)) {
        case .starting, .lastInputInfo: true
        case .notStarted, .rawInput, nil: false
        }
    }

    static func startOnce() {
        guard mode.compareExchange(expected: Mode.notStarted.rawValue, desired: Mode.starting.rawValue,
                                   ordering: .acquiringAndReleasing).exchanged else { return }
        let thread = Thread { listen() }
        thread.name = className
        thread.start()
    }

    /// Any virtual key but the mouse buttons held now (the high bit of `GetAsyncKeyState`).
    static func anyKeyHeld() -> Bool {
        (0x08...0xFE).contains { UInt16(bitPattern: GetAsyncKeyState(Int32($0))) & 0x8000 != 0 }
    }

    /// Seconds since the last keyboard event (Raw Input), or since the last input of any kind
    /// while Raw Input is starting or not available (`GetLastInputInfo`).
    static func secondsSinceLastEvent() -> Double? {
        guard mode.load(ordering: .acquiring) == Mode.rawInput.rawValue else { return secondsSinceLastInput() }
        let last = lastKeyTick.load(ordering: .acquiring)
        guard last != 0 else { return nil }
        let now = GetTickCount64()
        return now > last ? Double(now - last) / 1000 : 0
    }

    private static func secondsSinceLastInput() -> Double? {
        var info = LASTINPUTINFO()
        info.cbSize = UINT(MemoryLayout<LASTINPUTINFO>.size)
        guard GetLastInputInfo(&info) else { return nil }
        return Double(GetTickCount() &- info.dwTime) / 1000   // both wrap every 49.7 days
    }

    /// The listener's thread: sets up the window and Raw Input, then runs its message loop for
    /// ever. If any step fails, `GetLastInputInfo` from then on.
    private static func listen() {
        let instance = GetModuleHandleW(nil)
        let registered = className.withCString(encodedAs: UTF16.self) { name -> Bool in
            var windowClass = WNDCLASSEXW()
            windowClass.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
            windowClass.lpfnWndProc = { window, message, wParam, lParam in
                if message == WindowsKeyListener.inputMessage {
                    // Only the time. Tecla never reads what is typed: no `GetRawInputData`, so
                    // not even which key it was.
                    WindowsKeyListener.lastKeyTick.store(max(1, GetTickCount64()), ordering: .releasing)
                }
                return DefWindowProcW(window, message, wParam, lParam)
            }
            windowClass.hInstance = instance
            windowClass.lpszClassName = name
            guard RegisterClassExW(&windowClass) != 0,
                  let window = CreateWindowExW(0, name, nil, 0, 0, 0, 0, 0, messageOnlyParent, nil, instance, nil)
            else { return false }
            var keyboards = RAWINPUTDEVICE()
            keyboards.usUsagePage = 0x01      // Generic Desktop
            keyboards.usUsage = 0x06          // Keyboard
            keyboards.dwFlags = inputSink
            keyboards.hwndTarget = window
            guard RegisterRawInputDevices(&keyboards, 1, UINT(MemoryLayout<RAWINPUTDEVICE>.size)) else {
                DestroyWindow(window)
                return false
            }
            return true
        }
        guard registered else {
            mode.store(Mode.lastInputInfo.rawValue, ordering: .releasing)
            return
        }
        mode.store(Mode.rawInput.rawValue, ordering: .releasing)
        var message = MSG()
        while GetMessageW(&message, nil, 0, 0) {
            DispatchMessageW(&message)
        }
    }
}
#endif
