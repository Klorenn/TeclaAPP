#if canImport(IOKit)
import Foundation
import IOKit.hid

/// Opens Logitech HID++ interfaces for `RecognizedBatteryMonitor`.
struct IOKitHIDPPOpener: HIDPPOpening {
    func open(registryID: UInt64) -> (any HIDPPLink)? {
        IOKitHIDPPLink.open(registryID: registryID)
    }
}

/// Non-exclusive link to a Logitech keyboard's HID++ interface (page 0xFF00, usage 2), for one
/// poll: long output report 0x11 out, HID++ input reports 0x10 and 0x11 in.
///
/// - Opened with `kIOHIDOptionsTypeNone` (never seized, no `IOHIDManagerOpen`), so the keyboard
///   and the receiver keep working for the system and for other apps.
/// - Every other input report on the interface (DJ 0x20/0x21, anything else) is refused in the
///   callback before a single byte is read.
/// - `send` refuses any frame `HIDPPSafetyGate` does not allow.
///
/// `@unchecked Sendable`: `closing` and the input buffer are only touched on `queue`, where IOKit
/// delivers every callback and where `send` and `close` run.
final class IOKitHIDPPLink: HIDPPLink, @unchecked Sendable {
    private static let bufferSize = 64

    private let device: IOHIDDevice
    private let queue = DispatchQueue(label: "local.tecla.hidpp")
    private let inbox = ReportInbox()
    /// Filled by IOKit before each input callback; freed in the cancel handler.
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: IOKitHIDPPLink.bufferSize)
    private var closing = false

    /// The interface with registry entry `registryID`, opened without exclusivity; `nil` if it is
    /// gone or cannot be opened (without Input Monitoring, for instance).
    static func open(registryID: UInt64) -> IOKitHIDPPLink? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registryID))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service),
              IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess
        else { return nil }
        let link = IOKitHIDPPLink(device: device)
        link.activate()
        return link
    }

    private init(device: IOHIDDevice) {
        self.device = device
    }

    /// The callback context holds a retain on `self` until the cancel handler.
    private func activate() {
        IOHIDDeviceSetDispatchQueue(device, queue)
        let context = Unmanaged.passRetained(self)
        IOHIDDeviceRegisterInputReportCallback(device, buffer, Self.bufferSize, { context, _, _, _, reportID, report, length in
            guard reportID == UInt32(HIDPP.shortReportID) || reportID == UInt32(HIDPP.longReportID), let context
            else { return }
            Unmanaged<IOKitHIDPPLink>.fromOpaque(context).takeUnretainedValue().received(report, length: length)
        }, context.toOpaque())
        IOHIDDeviceSetCancelHandler(device) {
            context.takeRetainedValue().cancelled()
        }
        IOHIDDeviceActivate(device)
    }

    func send(_ request: HIDPPRequest) async throws {
        try HIDPPSafetyGate.check(request.bytes, resolved: request.resolved)
        let bytes = request.bytes
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in
                guard !closing else { return done.resume(throwing: IOKitError.notOpen) }
                let result = bytes.withUnsafeBufferPointer {
                    IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(HIDPP.longReportID),
                                         $0.baseAddress!, $0.count)
                }
                if result == kIOReturnSuccess {
                    done.resume()
                } else {
                    done.resume(throwing: IOKitError(code: result))
                }
            }
        }
    }

    func nextReport(timeout: Duration) async -> [UInt8]? {
        await inbox.next(timeout: timeout)
    }

    /// Stops delivery and closes the device once IOKit is done with it. Safe to call more than once.
    func close() {
        queue.async { [self] in
            guard !closing else { return }
            closing = true
            inbox.finish()
            IOHIDDeviceCancel(device)
        }
    }

    // MARK: - On `queue`

    /// The report with its ID first: IOKit gives numbered reports with the ID in byte 0.
    private func received(_ report: UnsafeMutablePointer<UInt8>, length: CFIndex) {
        guard !closing else { return }
        let count = min(max(length, 0), Self.bufferSize)
        guard count >= 4 else { return }
        inbox.put(Array(UnsafeBufferPointer(start: report, count: count)))
    }

    /// Runs once, after IOKit has delivered its last callback.
    private func cancelled() {
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        buffer.deallocate()
    }
}
#endif
