import Foundation

/// Watches for the receiver and the keyboard's cable through hidapi, which does not announce
/// arrivals: it enumerates every `interval` and compares. Same events as `IOKitDeviceMonitor`.
///
/// - Entries are grouped by interface (`interfaceKey`) and each interface is classified with
///   `DeviceMatching.classify` over all its usage pairs; the path opened is the one of the entry
///   whose pair matched.
/// - Only the receiver's interface is opened, and, with `openCable`, the cable's 0xFF00/1;
///   unknown devices never are. Enumerating opens nothing.
/// - An interface that failed to open stays known (no retry each poll) until it disappears;
///   it is tried again when it comes back, or by a new `events()` stream.
/// - A failed enumeration counts as "no change".
public final class HidapiDeviceMonitor: Sendable {
    private let openCable: Bool
    private let backend: any HidBackend
    private let interval: Duration

    /// `openCable: false` (the CLI) only detects the cable.
    public init(openCable: Bool = false, backend: any HidBackend, interval: Duration = .seconds(2)) {
        self.openCable = openCable
        self.backend = backend
        self.interval = interval
    }

    /// Devices already present are reported at once, then arrivals and removals. Each call
    /// starts an independent watch. Ending the stream (cancelling the task that iterates it,
    /// or dropping it) stops the watch and closes the interfaces it opened, so keep iterating
    /// for as long as their transports are in use.
    public func events() -> AsyncStream<DeviceEvent> {
        let (stream, sink) = AsyncStream.makeStream(of: DeviceEvent.self)
        let watch = PollWatch(backend: backend, sink: sink, openCable: openCable, interval: interval)
        sink.onTermination = { _ in watch.stop() }
        watch.start()
        return stream
    }

    /// Matching interfaces present now, receivers first. Opens nothing.
    public static func listMatching(backend: any HidBackend) -> [DeviceInfo] {
        guard let entries = try? backend.enumerate() else { return [] }
        return interfaces(in: entries).map(\.info)
            .sorted { ($0.kind == .receiver ? 0 : 1, $0.registryID) < ($1.kind == .receiver ? 0 : 1, $1.registryID) }
    }

    /// Which entries are one interface.
    ///
    /// - Linux: hidapi lists one entry per usage pair, all with the interface's hidraw path, so
    ///   the path is the key.
    /// - Windows: each top-level collection is its own entry with its own path, e.g.
    ///   `\\?\hid#vid_3554&pid_fa09&mi_01&col02#8&2b7d4a6&0&0001#{4d1e55b2-…}`. The collections of
    ///   one interface differ only in `&colNN` and in the last `&NNNN` of the instance part, so
    ///   the key is the path lowercased without those two. Two identical devices plugged at once
    ///   have different instance parts (`8&2b7d4a6&0`), so they stay apart. A path without
    ///   `&col` (one collection) is its own key.
    static func interfaceKey(path: String) -> String {
        let lower = path.lowercased()
        guard lower.hasPrefix(#"\\?\hid#"#), let col = lower.range(of: "&col") else { return path }
        // `&col` and its two hex digits.
        let colEnd = lower.index(col.upperBound, offsetBy: 2, limitedBy: lower.endIndex) ?? lower.endIndex
        var key = String(lower[..<col.lowerBound]) + String(lower[colEnd...])
        // The instance part, between the second and third `#`: drop its last `&…`.
        let parts = key.split(separator: "#", omittingEmptySubsequences: false)
        if parts.count >= 3, let amp = parts[2].lastIndex(of: "&") {
            var trimmed = parts.map(String.init)
            trimmed[2] = String(parts[2][..<amp])
            key = trimmed.joined(separator: "#")
        }
        return key
    }

    /// A stable id for an interface: FNV-1a 64 of the path that was matched (the same while the
    /// device stays plugged, different for two devices plugged at once).
    static func registryID(path: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in path.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }

    /// A matched interface: its key, what it is, and the path to open.
    struct Interface {
        let key: String
        let info: DeviceInfo
        let path: String
    }

    /// The matched interfaces among `entries`, in the order they were listed.
    static func interfaces(in entries: [HidDeviceEntry]) -> [Interface] {
        var keys: [String] = []
        var groups: [String: [HidDeviceEntry]] = [:]
        for entry in entries {
            let key = interfaceKey(path: entry.path)
            if groups[key] == nil { keys.append(key) }
            groups[key, default: []].append(entry)
        }
        return keys.compactMap { key in
            guard let group = groups[key], let first = group.first,
                  let match = DeviceMatching.classify(vendorID: first.vendorID, productID: first.productID,
                                                      usagePairs: group.map { ($0.usagePage, $0.usage) }),
                  let entry = group.first(where: { $0.usagePage == match.usagePage && $0.usage == match.usage })
            else { return nil }
            let info = DeviceInfo(kind: match.kind, vendorID: entry.vendorID, productID: entry.productID,
                                  usagePage: match.usagePage, usage: match.usage, product: entry.product,
                                  registryID: registryID(path: entry.path))
            return Interface(key: key, info: info, path: entry.path)
        }
    }
}

/// A transport this watch opened, to close on removal or stop.
private enum OpenedHidapiTransport {
    case receiver(HidapiReceiverTransport)
    case cable(HidapiCableTransport)

    func close() {
        switch self {
        case .receiver(let transport): transport.close()
        case .cable(let transport): transport.close()
        }
    }
}

/// One polling watch, from `events()` until its stream ends.
///
/// `@unchecked Sendable`: `devices` and `stopped` are only touched on `queue`, where every poll
/// and `stop()` run.
private final class PollWatch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.tecla.hidapi-monitor")
    private let backend: any HidBackend
    private let sink: AsyncStream<DeviceEvent>.Continuation
    private let openCable: Bool
    private let interval: Duration
    /// Known interfaces by key, in arrival order; `transport` is `nil` when detected only or
    /// when opening failed.
    private var devices: [(key: String, info: DeviceInfo, transport: OpenedHidapiTransport?)] = []
    private var stopped = false

    init(backend: any HidBackend, sink: AsyncStream<DeviceEvent>.Continuation, openCable: Bool, interval: Duration) {
        self.backend = backend
        self.sink = sink
        self.openCable = openCable
        self.interval = interval
    }

    func start() {
        queue.async { [self] in poll() }
    }

    /// Closes every interface this watch opened and stops polling. Any thread.
    func stop() {
        queue.async { [self] in
            guard !stopped else { return }
            stopped = true
            devices.forEach { $0.transport?.close() }
            devices.removeAll()
        }
    }

    // MARK: - On `queue`

    private func poll() {
        guard !stopped else { return }
        if let entries = try? backend.enumerate() {
            update(HidapiDeviceMonitor.interfaces(in: entries))
        }
        let (seconds, attoseconds) = interval.components
        let nanoseconds = max(0, Int(seconds) * 1_000_000_000 + Int(attoseconds / 1_000_000_000))
        queue.asyncAfter(deadline: .now() + .nanoseconds(nanoseconds)) { [self] in poll() }
    }

    private func update(_ present: [HidapiDeviceMonitor.Interface]) {
        let keys = Set(present.map(\.key))
        for device in devices where !keys.contains(device.key) {
            device.transport?.close()
            sink.yield(.disconnected(device.info))
        }
        devices.removeAll { !keys.contains($0.key) }
        for interface in present where !devices.contains(where: { $0.key == interface.key }) {
            arrived(interface)
        }
    }

    private func arrived(_ interface: HidapiDeviceMonitor.Interface) {
        let info = interface.info
        let opens = info.kind == .receiver || (openCable && DeviceMatching.isCableControl(info))
        guard opens else {
            devices.append((interface.key, info, nil))
            sink.yield(.connected(info, nil))
            return
        }
        let handle: any HidHandle
        do {
            handle = try backend.open(path: interface.path)
        } catch {
            devices.append((interface.key, info, nil))
            sink.yield(.openFailed(info, error as? IOKitError ?? .hidOpenFailed))
            return
        }
        if info.kind == .receiver {
            let transport = HidapiReceiverTransport.open(handle: handle)
            devices.append((interface.key, info, .receiver(transport)))
            sink.yield(.connected(info, .receiver(transport)))
        } else {
            let transport = HidapiCableTransport(handle: handle)
            devices.append((interface.key, info, .cable(transport)))
            sink.yield(.connected(info, .cable(transport)))
        }
    }
}
