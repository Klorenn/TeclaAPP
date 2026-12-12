import Foundation
import IOKit.hid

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

    /// Dictionaries for `IOHIDManagerSetDeviceMatchingMultiple`.
    static var dictionaries: [[String: Int]] {
        criteria.map { criterion in
            var dictionary = [
                kIOHIDVendorIDKey: criterion.vendorID,
                kIOHIDProductIDKey: criterion.productID,
                kIOHIDDeviceUsagePageKey: criterion.usagePage,
            ]
            if let usage = criterion.usage { dictionary[kIOHIDDeviceUsageKey] = usage }
            return dictionary
        }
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

extension DeviceInfo {
    /// Reads the registry properties of a device the manager enumerated; `nil` if it meets
    /// no criterion. Opens nothing.
    init?(device: IOHIDDevice) {
        func number(_ key: String) -> Int? { IOHIDDeviceGetProperty(device, key as CFString) as? Int }
        guard let vendorID = number(kIOHIDVendorIDKey), let productID = number(kIOHIDProductIDKey) else { return nil }
        var pairs: [(page: Int, usage: Int)] = []
        if let list = IOHIDDeviceGetProperty(device, kIOHIDDeviceUsagePairsKey as CFString) as? [[String: Any]] {
            for entry in list {
                if let page = entry[kIOHIDDeviceUsagePageKey] as? Int, let usage = entry[kIOHIDDeviceUsageKey] as? Int {
                    pairs.append((page, usage))
                }
            }
        }
        if pairs.isEmpty, let page = number(kIOHIDPrimaryUsagePageKey), let usage = number(kIOHIDPrimaryUsageKey) {
            pairs.append((page, usage))
        }
        guard let match = DeviceMatching.classify(vendorID: vendorID, productID: productID, usagePairs: pairs)
        else { return nil }
        var registryID: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device), &registryID)
        self.init(kind: match.kind, vendorID: vendorID, productID: productID, usagePage: match.usagePage,
                  usage: match.usage, product: IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "",
                  registryID: registryID)
    }
}

/// Watches for the receiver and the keyboard's cable. Never calls `IOHIDManagerOpen`; only
/// the receiver's vendor interface is opened, non-exclusively, by `IOKitTransport`, and, with
/// `openCable`, the cable's 0xFF00/1 interface by `IOKitCableTransport`, also non-exclusively.
public final class IOKitDeviceMonitor: Sendable {
    private let openCable: Bool

    /// `openCable: false` (the CLI) only detects the cable, as before.
    public init(openCable: Bool = false) {
        self.openCable = openCable
    }

    /// Devices already present are reported at once, then arrivals and removals. Each call
    /// starts an independent watch. Ending the stream (cancelling the task that iterates it,
    /// or dropping it) stops the watch and closes the interfaces it opened, so keep iterating
    /// for as long as their transports are in use.
    public func events() -> AsyncStream<DeviceEvent> {
        let (stream, sink) = AsyncStream.makeStream(of: DeviceEvent.self)
        let watch = HIDWatch(sink: sink, openCable: openCable)
        sink.onTermination = { _ in watch.stop() }
        watch.start()
        return stream
    }

    /// Matching interfaces present now, receivers first. Enumerates with
    /// `IOHIDManagerCopyDevices`; opens nothing.
    public static func listMatching() -> [DeviceInfo] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatchingMultiple(manager, DeviceMatching.dictionaries as CFArray)
        guard let set = IOHIDManagerCopyDevices(manager) else { return [] }
        var values = [UnsafeRawPointer?](repeating: nil, count: CFSetGetCount(set))
        CFSetGetValues(set, &values)
        // The raw pointers are only valid while the set (and its manager) are alive.
        let found = withExtendedLifetime((manager, set)) {
            values.compactMap { value in
                value.flatMap { DeviceInfo(device: Unmanaged<IOHIDDevice>.fromOpaque($0).takeUnretainedValue()) }
            }
        }
        return found.sorted { ($0.kind == .receiver ? 0 : 1, $0.registryID) < ($1.kind == .receiver ? 0 : 1, $1.registryID) }
    }
}

/// A transport this watch opened, to close on removal or stop.
private enum OpenedTransport {
    case receiver(IOKitTransport)
    case cable(IOKitCableTransport)

    func close() {
        switch self {
        case .receiver(let transport): transport.close()
        case .cable(let transport): transport.close()
        }
    }
}

/// One `IOHIDManager` watch, from `events()` until its stream ends.
///
/// `@unchecked Sendable`: `devices` and `stopped` are only touched on `queue`, where IOKit
/// delivers every manager callback and where `stop()` runs.
private final class HIDWatch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.tecla.hid-monitor")
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private let sink: AsyncStream<DeviceEvent>.Continuation
    private let openCable: Bool
    private var devices: [(device: IOHIDDevice, info: DeviceInfo, transport: OpenedTransport?)] = []
    private var stopped = false

    init(sink: AsyncStream<DeviceEvent>.Continuation, openCable: Bool) {
        self.sink = sink
        self.openCable = openCable
    }

    /// The callback context holds a retain on `self` until the manager's cancel handler.
    func start() {
        IOHIDManagerSetDeviceMatchingMultiple(manager, DeviceMatching.dictionaries as CFArray)
        let context = Unmanaged.passRetained(self)
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<HIDWatch>.fromOpaque(context).takeUnretainedValue().matched(device)
        }, context.toOpaque())
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<HIDWatch>.fromOpaque(context).takeUnretainedValue().removed(device)
        }, context.toOpaque())
        IOHIDManagerSetDispatchQueue(manager, queue)
        IOHIDManagerSetCancelHandler(manager) {
            context.release()
        }
        IOHIDManagerActivate(manager)
    }

    /// Closes every interface this watch opened and cancels the manager. Any thread.
    func stop() {
        queue.async { [self] in
            guard !stopped else { return }
            stopped = true
            devices.forEach { $0.transport?.close() }
            devices.removeAll()
            IOHIDManagerCancel(manager)
        }
    }

    // MARK: - On `queue`

    private func matched(_ device: IOHIDDevice) {
        guard !stopped, !devices.contains(where: { $0.device === device }), let info = DeviceInfo(device: device)
        else { return }
        guard info.kind == .receiver else { return matchedCable(device, info) }
        switch IOKitTransport.open(device) {
        case .success(let transport):
            devices.append((device, info, .receiver(transport)))
            sink.yield(.connected(info, .receiver(transport)))
        case .failure(let error):
            devices.append((device, info, nil))
            sink.yield(.openFailed(info, error))
        }
    }

    /// Only the 0xFF00/1 interface is ever opened, and only with `openCable`.
    private func matchedCable(_ device: IOHIDDevice, _ info: DeviceInfo) {
        guard openCable, DeviceMatching.isCableControl(info) else {
            devices.append((device, info, nil))
            sink.yield(.connected(info, nil))
            return
        }
        switch IOKitCableTransport.open(device) {
        case .success(let transport):
            devices.append((device, info, .cable(transport)))
            sink.yield(.connected(info, .cable(transport)))
        case .failure(let error):
            devices.append((device, info, nil))
            sink.yield(.openFailed(info, error))
        }
    }

    private func removed(_ device: IOHIDDevice) {
        guard !stopped, let index = devices.firstIndex(where: { $0.device === device }) else { return }
        let entry = devices.remove(at: index)
        entry.transport?.close()
        sink.yield(.disconnected(entry.info))
    }
}
