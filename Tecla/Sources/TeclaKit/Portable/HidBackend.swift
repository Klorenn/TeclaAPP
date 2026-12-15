// What the hidapi transports and monitor need from hidapi, as protocols, so that everything
// above them is tested with a fake on every system. `HidapiBackend` is the real one (Linux and
// Windows only).

/// One entry of `hid_enumerate`: one usage pair of one interface. On Linux every usage pair of
/// an interface comes as its own entry with the same path; on Windows each top-level collection
/// is its own entry with its own path.
public struct HidDeviceEntry: Sendable, Equatable {
    public let path: String
    public let vendorID: Int
    public let productID: Int
    public let usagePage: Int
    public let usage: Int
    public let product: String
    /// The USB interface number, or -1 when hidapi does not know it.
    public let interfaceNumber: Int
    /// hidapi's `bus_type`.
    public let bus: HidBus

    public init(path: String, vendorID: Int, productID: Int, usagePage: Int, usage: Int, product: String,
                interfaceNumber: Int, bus: HidBus = .unknown) {
        self.path = path
        self.vendorID = vendorID
        self.productID = productID
        self.usagePage = usagePage
        self.usage = usage
        self.product = product
        self.interfaceNumber = interfaceNumber
        self.bus = bus
    }
}

/// How a HID device is connected, as hidapi says (`hid_bus_type`); `unknown` when it does not
/// know, or for a virtual device.
public enum HidBus: Sendable, Equatable {
    case usb, bluetooth, i2c, spi, unknown
}

/// hidapi's device list and `hid_open_path`.
public protocol HidBackend: Sendable {
    /// The entries of the receiver and the cable present now (the VID:PID pairs of
    /// `DeviceMatching.criteria`), and nothing else: what the monitor needs. Opens nothing.
    func enumerate() throws -> [HidDeviceEntry]
    /// Just the IDs supported by the built-in keyboard monitor.
    func enumerate(vendorID: Int, productIDs: Set<Int>) throws -> [HidDeviceEntry]
    func presence(vendorID: Int, productIDs: Set<Int>) -> [String]?
    /// Every other HID entry present now (any VID:PID but those of `enumerate()`), for the
    /// keyboards Tecla only recognises (`HidapiRecognizedKeyboardsFeed`). Never opens a device for
    /// use; on Windows each HID interface is looked at as `hid_enumerate` does (see
    /// `HidapiBackend.enumerateOthers`), the receiver's and the cable's only for their VID:PID.
    func enumerateOthers() throws -> [HidDeviceEntry]
    /// Opens `path` for reading and writing, never exclusively. Fails with
    /// `IOKitError.notPermitted` when the system denies access (Linux: no udev rule).
    func open(path: String) throws -> any HidHandle
    /// The paths of the receivers and cables present now, sorted, read without sending anything
    /// to any device; `nil` where `enumerate()` itself sends nothing (Linux) or the snapshot is
    /// not available. The monitor enumerates only when it changes.
    func presence() -> [String]?
}

extension HidBackend {
    public func presence(vendorID: Int, productIDs: Set<Int>) -> [String]? { nil }
    public func presence() -> [String]? { nil }
}

/// One open hidapi device. Every buffer has the report ID first, in both directions.
///
/// The caller keeps hidapi's rules: no call after `close()`; `close()` never while another
/// thread is inside a call; a read and a write may run at the same time, but never two reads
/// or two writes (feature calls count as writes).
public protocol HidHandle: Sendable {
    /// `hid_send_feature_report`: at most 520 bytes, the report ID first.
    func sendFeature(_ bytes: [UInt8]) throws
    /// `hid_get_feature_report` into a `length`-byte buffer whose first byte is `reportID`; the
    /// bytes hidapi says it returned (on Windows possibly the whole report length).
    func getFeature(reportID: UInt8, length: Int) throws -> [UInt8]
    /// `hid_write`: one output report, the report ID first.
    func write(_ bytes: [UInt8]) throws
    /// `hid_read_timeout`: the next input report (the report ID first), or `nil` when none came
    /// within `timeoutMs`. Throws when the device is gone.
    func read(timeoutMs: Int) throws -> [UInt8]?
    /// `hid_close`. Once.
    func close()
}

extension IOKitError {
    // hidapi gives no error codes, only text for logs (`hid_error`). These two stable codes
    // ("HID" + 1/2 in ASCII) stand for its failures; permission denied is `notPermitted`.

    /// `hid_open_path` failed for any reason but permission (or hidapi did not start).
    public static let hidOpenFailed = IOKitError(code: 0x4849_4401)
    /// A read, write or feature call on an open hidapi device returned -1.
    public static let hidIOFailed = IOKitError(code: 0x4849_4402)
}
