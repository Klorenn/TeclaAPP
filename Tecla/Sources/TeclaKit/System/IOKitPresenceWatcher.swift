import Foundation
import IOKit.hid

/// Watches for keyboards that Tecla can only name: AULA's (`AulaCatalog`, except the receiver
/// and the cable, which stay with `IOKitDeviceMonitor`) and other brands' (`KnownKeyboards`:
/// catalogued IDs, brands' vendor IDs, and any other keyboard by its product name).
///
/// Recognition only: it reads registry properties (IDs, product name, usages, transport,
/// location) and never opens anything (no `IOHIDDeviceOpen`, no `IOHIDManagerOpen`), so it needs
/// no permission and nothing ever reaches the keyboard.
public final class IOKitPresenceWatcher: Sendable {
    public init() {}

    /// The recognised keyboards present, one entry per keyboard with the interfaces it showed
    /// up as: a list after the first arrival, then one after every change. Ending the stream
    /// stops the watch.
    public func presences() -> AsyncStream<[KeyboardPresence]> {
        let (stream, sink) = AsyncStream.makeStream(of: [KeyboardPresence].self, bufferingPolicy: .bufferingNewest(1))
        let watch = PresenceWatch(sink: sink)
        sink.onTermination = { _ in watch.stop() }
        watch.start()
        return stream
    }

    /// `presences()`, keyboards only.
    public func keyboards() -> AsyncStream<[RecognizedKeyboard]> {
        let presences = presences()
        let (stream, sink) = AsyncStream.makeStream(of: [RecognizedKeyboard].self, bufferingPolicy: .bufferingNewest(1))
        let task = Task {
            for await list in presences { sink.yield(list.map(\.keyboard)) }
            sink.finish()
        }
        sink.onTermination = { _ in task.cancel() }
        return stream
    }

    /// Dictionaries for `IOHIDManagerSetDeviceMatchingMultiple`: every interface with a keyboard
    /// collection, every one with a mouse collection (to tell a mouse with macro keys from a
    /// keyboard), and the catalogued VID:PIDs (their vendor interfaces too).
    static var matching: [[String: Int]] {
        let usages = [[kIOHIDDeviceUsagePageKey: 0x01, kIOHIDDeviceUsageKey: 0x06],
                      [kIOHIDDeviceUsagePageKey: 0x01, kIOHIDDeviceUsageKey: 0x02]]
        let pairs = AulaCatalog.presencePairs + KnownKeyboards.entries.map { (vid: $0.vid, pid: $0.pid) }
        return usages + pairs.map { [kIOHIDVendorIDKey: Int($0.vid), kIOHIDProductIDKey: Int($0.pid)] }
    }
}

extension HIDInterfaceInfo {
    /// The registry properties of a device the manager enumerated. Opens nothing.
    init(device: IOHIDDevice) {
        func value(_ key: String) -> Any? { IOHIDDeviceGetProperty(device, key as CFString) }
        func number(_ key: String) -> Int? { value(key) as? Int }
        var pairs: [HIDUsagePair] = []
        for entry in value(kIOHIDDeviceUsagePairsKey) as? [[String: Any]] ?? [] {
            if let page = entry[kIOHIDDeviceUsagePageKey] as? Int, let usage = entry[kIOHIDDeviceUsageKey] as? Int {
                pairs.append(HIDUsagePair(page: page, usage: usage))
            }
        }
        let page = number(kIOHIDPrimaryUsagePageKey) ?? 0
        let usage = number(kIOHIDPrimaryUsageKey) ?? 0
        if pairs.isEmpty { pairs = [HIDUsagePair(page: page, usage: usage)] }
        var registryID: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device), &registryID)
        self.init(vendorID: number(kIOHIDVendorIDKey).flatMap(UInt16.init(exactly:)) ?? 0,
                  productID: number(kIOHIDProductIDKey).flatMap(UInt16.init(exactly:)) ?? 0,
                  product: value(kIOHIDProductKey) as? String, primaryUsagePage: page, primaryUsage: usage,
                  usagePairs: pairs, transport: value(kIOHIDTransportKey) as? String,
                  builtIn: (value(kIOHIDBuiltInKey) as? Bool) ?? false, locationID: number(kIOHIDLocationIDKey),
                  registryID: registryID)
    }
}

/// One `IOHIDManager` watch, from `presences()` until its stream ends.
///
/// `@unchecked Sendable`: `devices`, `reported` and `stopped` are only touched on `queue`,
/// where IOKit delivers every manager callback and where `stop()` runs.
private final class PresenceWatch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.tecla.presence")
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private let sink: AsyncStream<[KeyboardPresence]>.Continuation
    private var devices: [(device: IOHIDDevice, info: HIDInterfaceInfo)] = []
    private var reported: [KeyboardPresence]?
    private var stopped = false

    init(sink: AsyncStream<[KeyboardPresence]>.Continuation) {
        self.sink = sink
    }

    /// The callback context holds a retain on `self` until the manager's cancel handler.
    func start() {
        IOHIDManagerSetDeviceMatchingMultiple(manager, IOKitPresenceWatcher.matching as CFArray)
        let context = Unmanaged.passRetained(self)
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<PresenceWatch>.fromOpaque(context).takeUnretainedValue().matched(device)
        }, context.toOpaque())
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<PresenceWatch>.fromOpaque(context).takeUnretainedValue().removed(device)
        }, context.toOpaque())
        IOHIDManagerSetDispatchQueue(manager, queue)
        IOHIDManagerSetCancelHandler(manager) {
            context.release()
        }
        IOHIDManagerActivate(manager)
    }

    /// Any thread.
    func stop() {
        queue.async { [self] in
            guard !stopped else { return }
            stopped = true
            devices.removeAll()
            IOHIDManagerCancel(manager)
        }
    }

    // MARK: - On `queue`

    private func matched(_ device: IOHIDDevice) {
        guard !stopped, !devices.contains(where: { $0.device === device }) else { return }
        devices.append((device, HIDInterfaceInfo(device: device)))
        report()
    }

    private func removed(_ device: IOHIDDevice) {
        guard !stopped, let index = devices.firstIndex(where: { $0.device === device }) else { return }
        devices.remove(at: index)
        report()
    }

    /// Only when the recognised keyboards change: mice and other devices come and go unseen.
    private func report() {
        let presences = KnownKeyboards.presences(in: devices.map(\.info))
        guard presences != reported else { return }
        reported = presences
        sink.yield(presences)
    }
}
