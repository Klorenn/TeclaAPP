#if !canImport(IOKit)
/// The Mac's Input Monitoring permission has no counterpart on Windows and Linux: there, what
/// opening the keyboard needs is checked when it is opened (Linux: the udev rule). Same API as
/// the Mac's, always granted, so shared code needs no `#if`.
public enum InputMonitoringAccess {
    public enum Status: Sendable, Equatable { case granted, denied, unknown }

    public static func status() -> Status { .granted }

    @discardableResult
    public static func request() -> Bool { true }
}
#endif
