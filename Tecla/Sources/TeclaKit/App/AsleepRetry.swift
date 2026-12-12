import Foundation

/// While the keyboard is asleep, `identify()` is retried only when spontaneous traffic arrives
/// (at least `frameCooldown` after the last attempt, so late replies cannot start a loop) or
/// once 10 minutes have passed since the last attempt; never sooner, never in a loop.
public enum AsleepRetry {
    public static let interval: TimeInterval = 600
    public static let frameCooldown: TimeInterval = 5

    public static func shouldRetry(frameSeen: Bool, lastAttempt: Date, now: Date) -> Bool {
        let elapsed = now.timeIntervalSince(lastAttempt)
        return (frameSeen && elapsed >= frameCooldown) || elapsed >= interval
    }
}
