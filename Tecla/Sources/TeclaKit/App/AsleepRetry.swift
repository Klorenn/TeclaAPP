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

    /// The keyboard said it woke (`ConnectionNotice.online`) while Tecla took it for asleep: how
    /// long to wait before the one `identify()` that notice earns, so it still falls at least
    /// `frameCooldown` after the last attempt. A notice inside the cooldown is not lost: without
    /// this the keyboard stayed «dormido» for up to `interval` after waking.
    public static func wakeRetryDelay(lastAttempt: Date, now: Date) -> TimeInterval {
        max(0, frameCooldown - now.timeIntervalSince(lastAttempt))
    }
}
