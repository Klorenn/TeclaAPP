import Foundation
import IOKit.hid
import Synchronization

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

/// Input reports waiting for a reader, and at most one reader waiting for a report.
final class ReportInbox: Sendable {
    private struct State {
        var reports: [[UInt8]] = []
        var waiter: (id: Int, continuation: CheckedContinuation<[UInt8]?, Never>)?
        var nextID = 0
        var finished = false
    }

    /// Reports nobody asked for yet; the oldest go first past this.
    private static let limit = 32
    private let state = Mutex(State())

    func put(_ report: [UInt8]) {
        let waiter = state.withLock { state -> CheckedContinuation<[UInt8]?, Never>? in
            guard !state.finished else { return nil }
            if let waiter = state.waiter {
                state.waiter = nil
                return waiter.continuation
            }
            state.reports.append(report)
            if state.reports.count > Self.limit { state.reports.removeFirst() }
            return nil
        }
        waiter?.resume(returning: report)
    }

    /// The oldest waiting report, the next to arrive, or `nil` after `timeout` or `finish()`.
    func next(timeout: Duration) async -> [UInt8]? {
        await withCheckedContinuation { (continuation: CheckedContinuation<[UInt8]?, Never>) in
            enum Now { case report([UInt8]?), wait(Int, CheckedContinuation<[UInt8]?, Never>?) }
            let now = state.withLock { state -> Now in
                if !state.reports.isEmpty { return .report(state.reports.removeFirst()) }
                if state.finished { return .report(nil) }
                let previous = state.waiter?.continuation
                state.nextID += 1
                state.waiter = (state.nextID, continuation)
                return .wait(state.nextID, previous)
            }
            switch now {
            case .report(let report):
                continuation.resume(returning: report)
            case .wait(let id, let previous):
                previous?.resume(returning: nil)
                let (seconds, attoseconds) = timeout.components
                let nanoseconds = max(0, Int(seconds) * 1_000_000_000 + Int(attoseconds / 1_000_000_000))
                DispatchQueue.global().asyncAfter(deadline: .now() + .nanoseconds(nanoseconds)) { [self] in
                    let expired = state.withLock { state -> CheckedContinuation<[UInt8]?, Never>? in
                        guard let waiter = state.waiter, waiter.id == id else { return nil }
                        state.waiter = nil
                        return waiter.continuation
                    }
                    expired?.resume(returning: nil)
                }
            }
        }
    }

    /// No more reports: a waiting reader gets `nil` now, later ones at once.
    func finish() {
        let waiter = state.withLock { state -> CheckedContinuation<[UInt8]?, Never>? in
            state.finished = true
            state.reports.removeAll()
            defer { state.waiter = nil }
            return state.waiter?.continuation
        }
        waiter?.resume(returning: nil)
    }
}
