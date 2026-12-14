#if canImport(IOKit)
import Foundation
import IOKit.hid

/// Non-exclusive link to the keyboard's cable interface (258A:010C, page 0xFF00, usage 1):
/// feature report 0x06 out and back, nothing else.
///
/// - Opened with `kIOHIDOptionsTypeNone` (never seized, no `IOHIDManagerOpen`), so the keyboard
///   keeps typing for the system. No input-report callback is registered and the device is not
///   scheduled, so no keystroke ever reaches this object.
/// - `setFeature` passes the whole 520-byte frame, 0x06 first, to `IOHIDDeviceSetReport` with
///   report ID 6: for numbered reports macOS expects the ID as byte 0 of the buffer and sends the
///   buffer as the SET_REPORT data (hidapi's `set_report` and Chrome's WebHID on macOS, which runs
///   the official HUB, do the same), so 520 bytes reach the keyboard, as PCH §3.1 requires.
/// - `getFeature` reads into a 520-byte buffer with `IOHIDDeviceGetReport` and returns the reply
///   with 0x06 first (`FeatureReport.normalized`).
/// - Both are synchronous IOKit calls: they run on a private serial queue, off the caller's actor,
///   and the caller stops waiting after 3 s (`CableError.noResponse`), without retrying.
/// - `setFeature` refuses any frame that is not one of `CableSafetyGate`'s twelve shapes.
///
/// `@unchecked Sendable`: `closed` is only touched on `queue`.
final class IOKitCableTransport: CableTransport, @unchecked Sendable {
    static let timeout: Duration = .seconds(3)

    private let device: IOHIDDevice
    private let queue = DispatchQueue(label: "local.tecla.hid-cable")
    private var closed = false

    /// Opens the cable interface `matched` (a device the manager enumerated) without
    /// exclusivity, through a device reference of its own. Without the Input Monitoring
    /// permission this fails with `IOKitError.notPermitted`.
    static func open(_ matched: IOHIDDevice) -> Result<IOKitCableTransport, IOKitError> {
        let service = IOHIDDeviceGetService(matched)
        guard service != IO_OBJECT_NULL, let device = IOHIDDeviceCreate(kCFAllocatorDefault, service)
        else { return .failure(.noDevice) }
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else { return .failure(IOKitError(code: result)) }
        return .success(IOKitCableTransport(device: device))
    }

    private init(device: IOHIDDevice) {
        self.device = device
    }

    func setFeature(_ bytes: [UInt8]) async throws {
        do {
            try CableSafetyGate.checkShape(bytes)
        } catch {
            throw CableError.blocked(error)
        }
        try await BlockingCall.run(on: queue, timeout: Self.timeout) { [self] in
            guard !closed else { throw IOKitError.notOpen }
            let result = bytes.withUnsafeBufferPointer {
                IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, CFIndex(FeatureReport.reportID),
                                     $0.baseAddress!, $0.count)
            }
            guard result == kIOReturnSuccess else { throw IOKitError(code: result) }
        }
    }

    func getFeature() async throws -> [UInt8] {
        try await BlockingCall.run(on: queue, timeout: Self.timeout) { [self] in
            guard !closed else { throw IOKitError.notOpen }
            var buffer = [UInt8](repeating: 0, count: FeatureReport.length)
            var length = CFIndex(buffer.count)
            let result = buffer.withUnsafeMutableBufferPointer {
                IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, CFIndex(FeatureReport.reportID),
                                     $0.baseAddress!, &length)
            }
            guard result == kIOReturnSuccess else { throw IOKitError(code: result) }
            let count = min(max(length, 0), buffer.count)
            // Empty: `CableReply` then reports `.unexpectedReply` for the command that was sent.
            return buffer.withUnsafeBufferPointer {
                FeatureReport.normalized(UnsafeBufferPointer(rebasing: $0[0..<count]))
            } ?? []
        }
    }

    /// Closes the device once any call in progress has finished. Safe to call more than once.
    func close() {
        queue.async { [self] in
            guard !closed else { return }
            closed = true
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
    }
}
#endif
