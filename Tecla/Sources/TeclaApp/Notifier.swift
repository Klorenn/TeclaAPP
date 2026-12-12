import Foundation
import TeclaKit
import UserNotifications

/// Low-battery notifications. Does nothing outside an app bundle (e.g. `swift run`), where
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
        case .low20: "Batería del teclado al 20 %"
        case .low10: "Batería del teclado al 10 %"
        }
        content.sound = .default
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
