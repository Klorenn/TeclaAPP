#if canImport(IOKit)
import IOKit.hidsystem

/// The Input Monitoring permission (TCC "ListenEvent"), which opening the receiver needs
/// because its vendor interface shares a device with keyboard collections.
public enum InputMonitoringAccess {
    public enum Status: Sendable, Equatable { case granted, denied, unknown }

    public static func status() -> Status {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: .granted
        case kIOHIDAccessTypeDenied: .denied
        default: .unknown
        }
    }

    /// Asks the user (system prompt) if they have not decided yet. `true` if granted.
    @discardableResult
    public static func request() -> Bool {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }
}
#endif
