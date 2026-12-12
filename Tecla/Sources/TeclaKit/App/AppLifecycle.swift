import Foundation

/// M8: Input Monitoring is checked again when the app becomes active and when the menu opens.
public enum PermissionRecheck {
    /// Watch the devices anew, so what failed to open for lack of the permission is opened now
    /// that it is granted; only while nothing is open, since a new watch closes what the old
    /// one opened.
    public static func shouldWatchAgain(granted: Bool, failedForPermission: Bool, anyOpen: Bool) -> Bool {
        granted && failedForPermission && !anyOpen
    }
}

/// M7: only one Tecla runs at a time.
public enum SingleInstance {
    /// A running copy: its process id and when it was launched, if known.
    public struct Copy: Equatable, Sendable {
        public let pid: Int32
        public let launched: Date?

        public init(pid: Int32, launched: Date?) {
            self.pid = pid
            self.launched = launched
        }
    }

    /// The copy this one defers to: the first launched of the other running copies with the
    /// same bundle id that were launched before it (the lower process id when the times tie or
    /// are unknown), so of two launched together exactly one quits, and a later copy never
    /// keeps an earlier one out. `nil` outside an app bundle (`swift run`).
    public static func copyToDeferTo(bundleID: String?, own: Copy, running: [Copy]) -> Int32? {
        guard bundleID != nil else { return nil }
        return running.filter { $0.pid != own.pid && precedes($0, own) }.min(by: precedes)?.pid
    }

    static func precedes(_ a: Copy, _ b: Copy) -> Bool {
        if let x = a.launched, let y = b.launched, x != y { return x < y }
        return a.pid < b.pid
    }
}
