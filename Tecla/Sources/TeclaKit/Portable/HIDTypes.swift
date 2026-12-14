import Foundation
import Synchronization

// The plain types of the HID layer: what the transports, the monitor and the tests share on
// every platform. The IOKit code that fills them lives in `System/`, on macOS only.

/// An IOKit call failed. `code` is its `IOReturn`, e.g. `0xE00002E2` when the app lacks the
/// Input Monitoring permission.
public struct IOKitError: Error, Equatable, Sendable {
    public let code: Int32

    public init(code: Int32) {
        self.code = code
    }

    /// `kIOReturnNotPermitted`: opening the receiver needs the Input Monitoring permission.
    public static let notPermitted = IOKitError(code: Int32(bitPattern: 0xE000_02E2))
    /// `kIOReturnNoDevice`.
    static let noDevice = IOKitError(code: Int32(bitPattern: 0xE000_02C0))
    /// `kIOReturnBadArgument`.
    static let badArgument = IOKitError(code: Int32(bitPattern: 0xE000_02C2))
    /// `kIOReturnNotOpen`.
    public static let notOpen = IOKitError(code: Int32(bitPattern: 0xE000_02CD))

    /// `code` as 8 uppercase hex digits, e.g. `"0xE00002E2"`.
    public var hex: String {
        let digits = String(UInt32(bitPattern: code), radix: 16, uppercase: true)
        return "0x" + String(repeating: "0", count: max(0, 8 - digits.count)) + digits
    }
}

/// Input reports as `KeyboardSession` expects them.
enum InputReport {
    /// Size of the buffer IOKit copies each input report into (reports here are at most 20 bytes).
    static let bufferSize = 64

    /// A 0x13 report as 20 bytes starting with 0x13: 20 bytes pass as they are, 19 bytes (no
    /// report ID) get 0x13 in front, anything else is dropped. Bytes are copied only once the
    /// shape is right.
    static func normalized(_ raw: UnsafeBufferPointer<UInt8>) -> [UInt8]? {
        switch raw.count {
        case 20: return raw[0] == ReceiverFrame.reportID ? Array(raw) : nil
        case 19: return [ReceiverFrame.reportID] + raw
        default: return nil
        }
    }
}

/// One matched HID interface of the receiver or of the keyboard's cable.
/// `usagePage`/`usage` are the pair that matched (not necessarily the primary one).
public struct DeviceInfo: Sendable, Equatable {
    public let kind: ConnectionKind
    public let vendorID: Int
    public let productID: Int
    public let usagePage: Int
    public let usage: Int
    public let product: String
    public let registryID: UInt64

    public init(kind: ConnectionKind, vendorID: Int, productID: Int, usagePage: Int, usage: Int,
                product: String, registryID: UInt64) {
        self.kind = kind
        self.vendorID = vendorID
        self.productID = productID
        self.usagePage = usagePage
        self.usage = usage
        self.product = product
        self.registryID = registryID
    }
}

extension DeviceInfo: CustomStringConvertible {
    /// e.g. `receiver 3554:FA09 page FF02 usage 02 "2.4G Wireless Receiver"`.
    public var description: String {
        func hex(_ value: Int, _ width: Int) -> String {
            let digits = String(value, radix: 16, uppercase: true)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        let label = kind == .receiver ? "receiver" : "cable"
        return "\(label) \(hex(vendorID, 4)):\(hex(productID, 4)) page \(hex(usagePage, 4)) usage \(hex(usage, 2)) \"\(product)\""
    }
}

/// The open link that comes with a connected interface.
public enum DeviceTransport: Sendable {
    /// The receiver's vendor interface: output and input report 0x13.
    case receiver(any HIDTransport)
    /// The keyboard's cable interface (page 0xFF00, usage 1): feature report 0x06.
    case cable(any CableTransport)
}

public enum DeviceEvent: Sendable {
    /// A matched interface appeared. The receiver comes with its open transport. The cable
    /// comes with its open transport only when the monitor was made with `openCable` and the
    /// interface matched on page 0xFF00 usage 1; otherwise it is only detected (`nil`).
    case connected(DeviceInfo, DeviceTransport?)
    /// An interface appeared but could not be opened (`IOKitError.notPermitted` without the
    /// Input Monitoring permission). Its removal is still reported.
    case openFailed(DeviceInfo, IOKitError)
    case disconnected(DeviceInfo)
}

/// What the monitor looks for. Matching uses `DeviceUsagePage`/`DeviceUsage`, which IOKit
/// compares against every top-level collection of the interface (`DeviceUsagePairs`): the
/// cable's 0xFF00 collection is not its primary usage, and the primary keys would miss it.
enum DeviceMatching {
    struct Criterion: Equatable {
        let kind: ConnectionKind
        let vendorID: Int
        let productID: Int
        let usagePage: Int
        /// `nil`: any usage on that page.
        let usage: Int?
    }

    /// In order of preference: an interface with several matching pairs reports the first.
    static let criteria: [Criterion] = [
        Criterion(kind: .receiver, vendorID: 0x3554, productID: 0xFA09, usagePage: 0xFF02, usage: 0x02),
        Criterion(kind: .receiver, vendorID: 0x3554, productID: 0xFA09, usagePage: 0xFF00, usage: 0x01),
        Criterion(kind: .cable, vendorID: 0x258A, productID: 0x010C, usagePage: 0xFF00, usage: nil),
    ]

    /// The cable interface Tecla may open: 258A:010C matched on page 0xFF00, usage 1.
    static func isCableControl(_ info: DeviceInfo) -> Bool {
        info.kind == .cable && info.vendorID == 0x258A && info.productID == 0x010C
            && info.usagePage == 0xFF00 && info.usage == 0x01
    }

    /// The first criterion an interface meets and the usage pair that met it.
    static func classify(vendorID: Int, productID: Int, usagePairs: [(page: Int, usage: Int)])
        -> (kind: ConnectionKind, usagePage: Int, usage: Int)? {
        for criterion in criteria where criterion.vendorID == vendorID && criterion.productID == productID {
            for pair in usagePairs where pair.page == criterion.usagePage && (criterion.usage ?? pair.usage) == pair.usage {
                return (criterion.kind, pair.page, pair.usage)
            }
        }
        return nil
    }
}

/// Replies of feature report 0x06 as `CableReply` expects them.
enum FeatureReport {
    static let reportID = CableRequest.reportID
    static let length = CableRequest.frameLength

    /// The reply with the report ID first. macOS returns numbered feature reports with their ID
    /// in byte 0 (the same buffer hidapi and Chrome's WebHID use, PCH §3.5), so a reply starting
    /// with 0x06 passes as it is. Otherwise the ID is put in front: the first byte of a reply to
    /// our reads is the command echo (0x82, 0x83, 0x84, 0x86, 0x87 or 0x8A), never 0x06 (no GET
    /// follows the 0x06 write), so this cannot mistake data for the ID. Empty or longer than 520
    /// bytes: `nil`.
    static func normalized(_ raw: UnsafeBufferPointer<UInt8>) -> [UInt8]? {
        guard !raw.isEmpty, raw.count <= length else { return nil }
        return raw[0] == reportID ? Array(raw) : [reportID] + raw
    }
}

/// Runs a blocking call on a serial queue and gives up waiting for it after `timeout`.
enum BlockingCall {
    /// The result of `work`, or `CableError.noResponse` once `timeout` passes. A call that times
    /// out keeps running on `queue` (IOKit's synchronous calls cannot be interrupted); whatever it
    /// returns later is dropped, and later work on `queue` waits behind it.
    static func run<T: Sendable>(on queue: DispatchQueue, timeout: Duration,
                                 _ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, any Error>) in
            let once = ResumeOnce(continuation)
            queue.async {
                once.resume(with: Result { try work() })
            }
            let (seconds, attoseconds) = timeout.components
            let nanoseconds = Int(seconds) * 1_000_000_000 + Int(attoseconds / 1_000_000_000)
            DispatchQueue.global().asyncAfter(deadline: .now() + .nanoseconds(nanoseconds)) {
                once.resume(with: .failure(CableError.noResponse))
            }
        }
    }

    /// Resumes its continuation the first time only.
    private final class ResumeOnce<T: Sendable>: Sendable {
        private let continuation: Mutex<CheckedContinuation<T, any Error>?>

        init(_ continuation: CheckedContinuation<T, any Error>) {
            self.continuation = Mutex(continuation)
        }

        func resume(with result: Result<T, any Error>) {
            let pending = continuation.withLock { value in
                defer { value = nil }
                return value
            }
            pending?.resume(with: result)
        }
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
