import Foundation
import TeclaKit
import UserNotifications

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
        content.title = switch alert {
        case .low20: tr("Batería del teclado al %ld %%", 20)
        case .low10: tr("Batería del teclado al %ld %%", 10)
        }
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
