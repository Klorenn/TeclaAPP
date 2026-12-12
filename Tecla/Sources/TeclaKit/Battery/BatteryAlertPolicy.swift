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
