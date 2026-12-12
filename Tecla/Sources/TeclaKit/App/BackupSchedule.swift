import Foundation

/// When the automatic backup is due: never done, or the latest one is at least 24 h old.
public enum BackupSchedule {
    public static let interval: TimeInterval = 24 * 3600

    public static func isDue(latest: Date?, now: Date) -> Bool {
        guard let latest else { return true }
        return now.timeIntervalSince(latest) >= interval
    }
}
