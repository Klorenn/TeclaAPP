import Foundation
#if os(macOS)
import AppKit
#endif

/// What `AppModel` asks of the system it runs on, besides the devices.
enum AppPlatform {
    /// Runs `action` each time the app becomes active (the Mac's `didBecomeActiveNotification`),
    /// for as long as the returned observer is kept. Elsewhere there is no such moment for the
    /// core (the desktop window owns the focus) and `nil` comes back.
    @MainActor
    static func whenActive(_ action: @escaping @MainActor () -> Void) -> (any NSObjectProtocol)? {
        #if os(macOS)
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { action() }
        }
        #else
        nil
        #endif
    }

    /// The experimental Logitech HID++ battery read: off unless set on the Mac with
    /// `defaults write local.tecla.Tecla bateriaLogitechExperimental -bool YES` (no UI). Off the
    /// Mac it does not exist (`RecognizedKeyboardsFeed` reads no battery there).
    static var logitechBatteryExperimental: Bool {
        #if os(macOS)
        UserDefaults.standard.bool(forKey: "bateriaLogitechExperimental")
        #else
        false
        #endif
    }
}
