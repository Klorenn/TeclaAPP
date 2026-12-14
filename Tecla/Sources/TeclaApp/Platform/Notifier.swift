import Foundation
import TeclaKit
#if os(macOS)
import UserNotifications
#else
import Synchronization
#endif

#if os(macOS)
/// Low-battery and charge-complete notifications. Does nothing outside an app bundle (e.g. `swift run`), where
/// `UNUserNotificationCenter` is unavailable.
@MainActor
enum Notifier {
    private static var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    static func requestAuthorization() {
        center?.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func send(_ alert: BatteryAlert) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title(for: alert)
        content.sound = .default
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// «Teclado cargado · El AULA F99 Pro ya tiene la batería llena» (`ChargeCompletePolicy`).
    static func sendChargeComplete(model: KeyboardModel?) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = ChargeCompletePolicy.title
        content.body = ChargeCompletePolicy.body(model: model)
        content.sound = .default
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
#else
/// Low-battery and charge-complete notifications, handed to `sink` (title, body) as they come:
/// the bridge sets it and the desktop window shows them. With no sink they are dropped.
@MainActor
enum Notifier {
    typealias Sink = @Sendable (_ title: String, _ body: String) -> Void

    private nonisolated static let current = Mutex<Sink?>(nil)

    /// Where notifications go; `nil`: nowhere.
    nonisolated static var sink: Sink? {
        get { current.withLock { $0 } }
        set { current.withLock { $0 = newValue } }
    }

    /// The window asks the system itself.
    static func requestAuthorization() {}

    static func send(_ alert: BatteryAlert) {
        sink?(title(for: alert), "")
    }

    /// «Teclado cargado · El AULA F99 Pro ya tiene la batería llena» (`ChargeCompletePolicy`).
    static func sendChargeComplete(model: KeyboardModel?) {
        sink?(ChargeCompletePolicy.title, ChargeCompletePolicy.body(model: model))
    }
}
#endif

extension Notifier {
    /// «Batería del teclado al 20 %».
    static func title(for alert: BatteryAlert) -> String {
        switch alert {
        case .low20: tr("Batería del teclado al %ld %%", 20)
        case .low10: tr("Batería del teclado al %ld %%", 10)
        }
    }
}
