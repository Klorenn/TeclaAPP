#if canImport(IOKit)
import Foundation
import IOKit.hid

extension DeviceMatching {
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
#endif
