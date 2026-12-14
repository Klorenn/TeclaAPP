#if canImport(IOKit)
import Foundation
import IOKit.hid

/// Non-exclusive link to the receiver's vendor interface: output report 0x13 out, input
/// report 0x13 in. Every other input report on the interface (keystrokes, consumer, system,
/// mouse) is refused in the callback before a single byte is read.
///
/// The device is opened with `kIOHIDOptionsTypeNone`, so the keyboard keeps typing for the
/// system. `inputReports` is created once and supports a single consumer (one
/// `KeyboardSession` per transport); it finishes when the receiver is removed or `close()`
/// runs, and when its consumer stops, the device is closed.
///
/// `@unchecked Sendable`: the mutable state (`closing`) and the input buffer are only touched
/// on `queue`, the serial queue IOKit delivers every callback on and `send` runs on.
final class IOKitTransport: HIDTransport, @unchecked Sendable {
    let inputReports: AsyncStream<[UInt8]>

    private let device: IOHIDDevice
    private let queue = DispatchQueue(label: "local.tecla.hid-transport")
    private let reports: AsyncStream<[UInt8]>.Continuation
    /// Filled by IOKit before each input callback; freed in the cancel handler.
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: InputReport.bufferSize)
    private var closing = false

    /// Opens the receiver interface `matched` (a device the manager enumerated) without
    /// exclusivity, through a device reference of its own so it can be given its own queue.
    static func open(_ matched: IOHIDDevice) -> Result<IOKitTransport, IOKitError> {
        let service = IOHIDDeviceGetService(matched)
        guard service != IO_OBJECT_NULL, let device = IOHIDDeviceCreate(kCFAllocatorDefault, service)
        else { return .failure(.noDevice) }
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else { return .failure(IOKitError(code: result)) }
        let transport = IOKitTransport(device: device)
        transport.activate()
        return .success(transport)
    }

    private init(device: IOHIDDevice) {
        self.device = device
        // Bounded so reports nobody reads do not pile up without limit.
        (inputReports, reports) = AsyncStream.makeStream(of: [UInt8].self, bufferingPolicy: .bufferingNewest(1024))
    }

    /// Registers the callbacks and starts delivery. The callback context holds a retain on
    /// `self` from here until the cancel handler, so IOKit never calls into a freed object.
    private func activate() {
        reports.onTermination = { [weak self] _ in self?.close() }
        IOHIDDeviceSetDispatchQueue(device, queue)
        let context = Unmanaged.passRetained(self)
        IOHIDDeviceRegisterInputReportCallback(device, buffer, InputReport.bufferSize, { context, _, _, _, reportID, report, length in
            // Keystrokes share this interface: anything but 0x13 leaves before a byte is read.
            guard reportID == UInt32(ReceiverFrame.reportID), let context else { return }
            Unmanaged<IOKitTransport>.fromOpaque(context).takeUnretainedValue().received(report, length: length)
        }, context.toOpaque())
        IOHIDDeviceSetCancelHandler(device) {
            context.takeRetainedValue().cancelled()
        }
        IOHIDDeviceActivate(device)
    }

    /// Sends one output report (the 20 bytes, 0x13 first) and waits until IOKit has issued it.
    func send(_ report: [UInt8]) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in
                guard !closing else { return done.resume(throwing: IOKitError.notOpen) }
                guard report.count == 20, report[0] == ReceiverFrame.reportID
                else { return done.resume(throwing: IOKitError.badArgument) }
                let result = report.withUnsafeBufferPointer {
                    IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(ReceiverFrame.reportID),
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

    /// Ends `inputReports` and closes the device. Safe to call more than once, from any thread.
    func close() {
        queue.async { [self] in
            guard !closing else { return }
            closing = true
            reports.finish()
            IOHIDDeviceCancel(device)  // the cancel handler closes the device once callbacks are done
        }
    }

    // MARK: - On `queue`

    private func received(_ report: UnsafeMutablePointer<UInt8>, length: CFIndex) {
        guard !closing else { return }
        let count = min(max(length, 0), InputReport.bufferSize)
        guard let frame = InputReport.normalized(UnsafeBufferPointer(start: report, count: count)) else { return }
        reports.yield(frame)
    }

    /// Runs once, after IOKit has delivered its last callback.
    private func cancelled() {
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        buffer.deallocate()
    }
}
#endif
