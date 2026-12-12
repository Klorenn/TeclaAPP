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
    /// The process id of another running copy with the same bundle id (`running` lists every
    /// copy, this one included); `nil` outside an app bundle (`swift run`).
    public static func other(bundleID: String?, ownPID: Int32, running: [Int32]) -> Int32? {
        guard bundleID != nil else { return nil }
        return running.first { $0 != ownPID }
    }
}
