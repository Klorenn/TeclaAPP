import Foundation
import TeclaKit

/// What `AppModel` reaches outside itself besides the device monitor: where its files go, the
/// other keyboards' feed, the key-idle source, the permission and whether background reads must
/// wait for the Tecla window. `system` is what the app has always used; `simulated(data:)` is the
/// demo and the tests: nothing of the system is touched (no permission asked, no recognised
/// keyboards, no app-activation observer), and every file goes under `data`.
///
/// Every service is a closure, called by `AppModel.start()` or later, so choosing `simulated`
/// leaves the system's ones never even constructed (the recognised-keyboards feed opens hidapi
/// off the Mac).
@MainActor
struct AppServices {
    /// `Backups/` (`BackupStore`).
    var backupRoot: URL
    /// `Referencias/` (`KeymapReference`).
    var referenceRoot: URL
    /// `bateria.json` (`BatteryHistory`).
    var batteryURL: URL
    /// The other keyboards (`RecognizedKeyboardsFeed`), or none.
    var recognizedKeyboards: (@MainActor () -> AsyncStream<[PresentKeyboard]>)?
    /// What tells the session and the cable writer that someone is typing.
    var keyIdle: @MainActor () -> any KeyIdleProvider
    /// Nothing can be sent until the Tecla window is in front (`SystemKeyIdle.waitingForWindowFocus`):
    /// background reads skip that round. Always `false` on the Mac and on Windows.
    var waitingForWindowFocus: @MainActor () -> Bool
    /// Asks for the keyboard permission once at start (`InputMonitoringAccess.request`).
    var requestAccess: @MainActor () -> Bool
    /// Whether it is granted now (`InputMonitoringAccess.status`).
    var accessGranted: @MainActor () -> Bool
    /// Asks the system to show notifications (`Notifier.requestAuthorization`).
    var requestNotifications: @MainActor () -> Void
    /// Runs the action whenever the app becomes active (`AppPlatform.whenActive`).
    var whenActive: @MainActor (@escaping @MainActor () -> Void) -> (any NSObjectProtocol)?

    /// The real system, exactly as the app has always run.
    static var system: AppServices {
        AppServices(
            backupRoot: BackupStore.defaultRoot,
            referenceRoot: KeymapReference.defaultRoot,
            batteryURL: BatteryHistory.defaultURL,
            recognizedKeyboards: {
                // The experimental Logitech HID++ battery read, read once at launch
                // (`AppPlatform.logitechBatteryExperimental`).
                RecognizedKeyboardsFeed(hidppBattery: AppPlatform.logitechBatteryExperimental).keyboards()
            },
            keyIdle: { SystemKeyIdle() },
            waitingForWindowFocus: { SystemKeyIdle.waitingForWindowFocus },
            requestAccess: { InputMonitoringAccess.request() },
            accessGranted: { InputMonitoringAccess.status() == .granted },
            requestNotifications: { Notifier.requestAuthorization() },
            whenActive: { AppPlatform.whenActive($0) })
    }

    /// The simulated keyboard's world: files under `data` (`Backups`, `Referencias`,
    /// `bateria.json`, as in `AppDirectories.data`), no other keyboards, the permission granted,
    /// no notification request and no activation observer. `keyIdle` and
    /// `waitingForWindowFocus` stay the system's unless given (the demo behaves like the app).
    static func simulated(data: URL, keyIdle: @escaping @MainActor () -> any KeyIdleProvider = { SystemKeyIdle() },
                          waitingForWindowFocus: @escaping @MainActor () -> Bool = { SystemKeyIdle.waitingForWindowFocus })
        -> AppServices {
        AppServices(
            backupRoot: data.appendingPathComponent(BackupStore.defaultRoot.lastPathComponent, isDirectory: true),
            referenceRoot: data.appendingPathComponent(KeymapReference.defaultRoot.lastPathComponent, isDirectory: true),
            batteryURL: data.appendingPathComponent(BatteryHistory.defaultURL.lastPathComponent),
            recognizedKeyboards: nil,
            keyIdle: keyIdle,
            waitingForWindowFocus: waitingForWindowFocus,
            requestAccess: { true },
            accessGranted: { true },
            requestNotifications: {},
            whenActive: { _ in nil })
    }
}
