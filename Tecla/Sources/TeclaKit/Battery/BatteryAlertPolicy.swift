public enum BatteryAlert: Equatable, Sendable { case low20, low10 }

/// Raises each low-battery alert once per discharge. Re-arms when charging or above 30 %.
public struct BatteryAlertPolicy: Sendable {
    private var firedLow20 = false
    private var firedLow10 = false

    public init() {}

    public mutating func evaluate(_ s: BatteryStatus) -> BatteryAlert? {
        if s.isCharging || s.percent > 30 {
            firedLow20 = false
            firedLow10 = false
            return nil
        }
        if s.percent <= 10, !firedLow10 {
            firedLow10 = true
            firedLow20 = true
            return .low10
        }
        if s.percent <= 20, !firedLow20 {
            firedLow20 = true
            return .low20
        }
        return nil
    }
}

/// «Teclado cargado»: once per charge and keyboard, when a full reading (the full flag, or 100 %
/// while charging) follows a charging one that was not full, the first reading after a cable
/// reconnect included. A dip below 100 % while still charging does not notify again: only a
/// reading that is neither charging nor full ends the charge.
public struct ChargeCompletePolicy: Sendable {
    public static var title: String { tr("Teclado cargado") }

    /// «El AULA F99 Pro ya tiene la batería llena».
    public static func body(model: KeyboardModel?) -> String {
        guard let model else { return tr("El teclado ya tiene la batería llena") }
        return tr("El %@ ya tiene la batería llena", model.displayName)
    }

    /// Keyboards (`BatteryHistory.keyboardKey`) seen charging and not full in this charge.
    private var charging: Set<String> = []
    /// Keyboards already notified in this charge.
    private var notified: Set<String> = []

    public init() {}

    /// Whether to notify now.
    public mutating func evaluate(_ s: BatteryStatus, keyboard: String) -> Bool {
        if s.isFull || (s.isCharging && s.percent >= 100) {
            return charging.contains(keyboard) && notified.insert(keyboard).inserted
        }
        if s.isCharging {
            charging.insert(keyboard)
        } else {
            charging.remove(keyboard)
            notified.remove(keyboard)
        }
        return false
    }
}
