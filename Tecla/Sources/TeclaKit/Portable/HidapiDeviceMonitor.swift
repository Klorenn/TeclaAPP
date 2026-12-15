import Foundation
import Synchronization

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
/// - A receiver or cable whose transport dies while still listed is reported `disconnected`
///   and reopened once at the next poll (see `PollWatch`).
/// - Where `HidBackend.presence()` is available (Windows), enumerates only when it changed.
/// - A failed enumeration counts as "no change".
public final class HidapiDeviceMonitor: Sendable {
    private let openCable: Bool
    private let backend: any HidBackend
    private let interval: Duration
    private let healthyAfter: Duration
    /// The watch of the latest `events()` stream.
    private let current = Mutex<PollWatch?>(nil)

    /// `openCable: false` (the CLI) only detects the cable. `healthyAfter`: how long a reopened
    /// receiver must keep reading before a later read failure counts as a new first one (see
    /// `PollWatch`).
    public init(openCable: Bool = false, backend: any HidBackend, interval: Duration = .seconds(2),
                healthyAfter: Duration = .seconds(10)) {
        self.openCable = openCable
        self.backend = backend
        self.interval = interval
        self.healthyAfter = healthyAfter
    }

    /// Devices already present are reported at once, then arrivals and removals. Ending the
    /// stream (cancelling the task that iterates it, or dropping it) stops the watch and closes
    /// the interfaces it opened, so keep iterating for as long as their transports are in use.
    ///
    /// Each call starts from a clean slate (the app's "recheck", the way out of a dead handle
    /// after sleep and wake): the previous stream of this monitor ends, everything it opened is
    /// closed, and only then does the new watch enumerate and open again.
    public func events() -> AsyncStream<DeviceEvent> {
        let (stream, sink) = AsyncStream.makeStream(of: DeviceEvent.self)
        let watch = PollWatch(backend: backend, sink: sink, openCable: openCable, interval: interval,
                              healthyAfter: healthyAfter)
        sink.onTermination = { _ in watch.stop() }
        let previous = current.withLock { current in
            defer { current = watch }
            return current
        }
        if let previous {
            previous.stop(then: { watch.start() })
        } else {
            watch.start()
        }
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

    /// A matched interface: its key (`interfaceKey` of its paths, its VID:PID and what it is, so
    /// a different device that takes over the same hidraw path within one poll is a removal plus
    /// an arrival), what it is, and the path to open.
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
            let key = interfaceKey(path: entry.path) + "|\(entry.vendorID):\(entry.productID)"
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
            return Interface(key: key + (match.kind == .receiver ? "|receiver" : "|cable"), info: info, path: entry.path)
        }
    }
}

/// A transport this watch opened, to close on removal or stop.
private enum OpenedHidapiTransport {
    case receiver(HidapiReceiverTransport)
    case cable(HidapiCableTransport)

    func close(then: (@Sendable () -> Void)? = nil) {
        switch self {
        case .receiver(let transport): transport.close(then: then)
        case .cable(let transport): transport.close(then: then)
        }
    }

    /// A feature call is queued or inside hidapi.
    var isBusy: Bool {
        switch self {
        case .receiver: false
        case .cable(let transport): transport.isBusy
        }
    }
}

/// Runs its work the first time only.
private final class RunOnce: Sendable {
    private let work: Mutex<(@Sendable () -> Void)?>

    init(_ work: @escaping @Sendable () -> Void) {
        self.work = Mutex(work)
    }

    func run() {
        let pending = work.withLock { work in
            defer { work = nil }
            return work
        }
        pending?()
    }
}

/// One polling watch, from `events()` until its stream ends or the next `events()` replaces it.
///
/// A transport that dies while its device is still listed (sleep and wake, a USB reset: it can
/// come back under the same path between two polls; a receiver whose read or write failed, a
/// cable with two failed calls in a row) is reported `disconnected` at once and, if still listed
/// at the next poll, opened again as a new arrival, once. If the reopened transport dies again
/// within `healthyAfter` of opening, without having disappeared from the
/// list, it is reported `disconnected` and left alone until it disappears and comes back, or a
/// new `events()` stream starts (no reopen loop). If it dies after `healthyAfter` (it proved
/// healthy, e.g. a later sleep and wake), that counts as a first death again.
///
/// `@unchecked Sendable`: everything mutable is only touched on `queue`, where every poll,
/// every read-failure notice and `stop(then:)` run.
private final class PollWatch: @unchecked Sendable {
    /// How long a replacing watch waits for this one's interfaces to close before it starts
    /// anyway (a hidapi call that never returns must not stop the recheck).
    static let closeWait: DispatchTimeInterval = .seconds(5)

    private struct Device {
        let key: String
        let info: DeviceInfo
        /// The path opened (or that would be opened).
        let path: String
        /// `nil` when detected only or when opening failed.
        let transport: OpenedHidapiTransport?
        /// Tells this device's read-failure notice from a later one of the same interface.
        let token: Int
        let openedAt: ContinuousClock.Instant
    }

    private let queue = DispatchQueue(label: "local.tecla.hidapi-monitor")
    private let backend: any HidBackend
    private let sink: AsyncStream<DeviceEvent>.Continuation
    private let openCable: Bool
    private let interval: Duration
    private let healthyAfter: Duration
    /// Known interfaces, in arrival order.
    private var devices: [Device] = []
    /// Interfaces whose receiver died while listed and have not disappeared since.
    private var diedOnce: Set<String> = []
    /// Interfaces whose reopened receiver died again within `healthyAfter`: not opened again
    /// until they disappear.
    private var parked: Set<String> = []
    private var nextToken = 0
    /// `interfaceKey`s of opened paths whose transport is still closing: not opened again until
    /// it has closed (a different device can take over the same hidraw path).
    private var closingPaths: [String: Int] = [:]
    /// The last `backend.presence()` an enumeration followed; `nil` before the first one, and
    /// whenever the watch still owes an open (a transport died and its device may be reopened, a
    /// path still closing, an open put off), so the next poll enumerates even if presence did
    /// not change.
    private var lastPresence: [String]?
    /// Polls in a row whose enumeration was put off because a cable call was in flight.
    private var busySkips = 0
    /// After this many, enumerate anyway (a call that never returns must not stop the watch).
    static let maxBusySkips = 5
    private var stopped = false
    /// Closes started by `stop(then:)` that have not finished yet.
    private let closing = DispatchGroup()

    init(backend: any HidBackend, sink: AsyncStream<DeviceEvent>.Continuation, openCable: Bool, interval: Duration,
         healthyAfter: Duration) {
        self.backend = backend
        self.sink = sink
        self.openCable = openCable
        self.interval = interval
        self.healthyAfter = healthyAfter
    }

    func start() {
        queue.async { [self] in poll() }
    }

    /// Stops polling, ends the stream and closes every interface this watch opened. `then` runs
    /// once they are all closed (or after `closeWait`). Any thread, more than once.
    func stop(then: (@Sendable () -> Void)? = nil) {
        queue.async { [self] in
            if !stopped {
                stopped = true
                for device in devices {
                    guard let transport = device.transport else { continue }
                    closing.enter()
                    transport.close(then: { [closing] in closing.leave() })
                }
                devices.removeAll()
                sink.finish()
            }
            guard let then else { return }
            let once = RunOnce(then)
            closing.notify(queue: .global()) { once.run() }
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.closeWait) { once.run() }
        }
    }

    // MARK: - On `queue`

    private func poll() {
        guard !stopped else { return }
        scan()
        let (seconds, attoseconds) = interval.components
        let nanoseconds = max(0, Int(seconds) * 1_000_000_000 + Int(attoseconds / 1_000_000_000))
        queue.asyncAfter(deadline: .now() + .nanoseconds(nanoseconds)) { [self] in poll() }
    }

    /// Enumerates and compares. Where the backend has a presence snapshot that sends nothing to
    /// the devices (Windows: `hid_enumerate` talks to every matching device), enumerates only
    /// when it changed or an open is owed, and not while a cable call is in flight (retried at
    /// the next poll, at most `maxBusySkips` times in a row).
    private func scan() {
        let presence = backend.presence()
        if let presence {
            guard presence != lastPresence else { return }
            if devices.contains(where: { $0.transport?.isBusy == true }), busySkips < Self.maxBusySkips {
                busySkips += 1
                return
            }
        }
        busySkips = 0
        guard let entries = try? backend.enumerate() else { return }  // no change; retried next poll
        lastPresence = presence
        update(HidapiDeviceMonitor.interfaces(in: entries))
    }

    private func update(_ present: [HidapiDeviceMonitor.Interface]) {
        let keys = Set(present.map(\.key))
        for device in devices where !keys.contains(device.key) {
            if let transport = device.transport {
                let path = HidapiDeviceMonitor.interfaceKey(path: device.path)
                closingPaths[path, default: 0] += 1
                transport.close(then: { [weak self] in
                    guard let self else { return }
                    queue.async {
                        self.closingPaths[path, default: 1] -= 1
                        if self.closingPaths[path] == 0 { self.closingPaths[path] = nil }
                    }
                })
            }
            sink.yield(.disconnected(device.info))
        }
        devices.removeAll { !keys.contains($0.key) }
        // Gone from the list: a death no longer counts, and a parked interface may come back.
        diedOnce.formIntersection(keys)
        parked.formIntersection(keys)
        for interface in present
        where !parked.contains(interface.key) && !devices.contains(where: { $0.key == interface.key }) {
            guard closingPaths[HidapiDeviceMonitor.interfaceKey(path: interface.path)] == nil else {
                lastPresence = nil  // enumerate again at the next poll, once it has closed
                continue
            }
            arrived(interface)
        }
    }

    private func arrived(_ interface: HidapiDeviceMonitor.Interface) {
        let info = interface.info
        nextToken += 1
        let token = nextToken
        func add(_ transport: OpenedHidapiTransport?) {
            devices.append(Device(key: interface.key, info: info, path: interface.path, transport: transport,
                                  token: token, openedAt: .now))
        }
        let opens = info.kind == .receiver || (openCable && DeviceMatching.isCableControl(info))
        guard opens else {
            add(nil)
            sink.yield(.connected(info, nil))
            return
        }
        // Never two open transports on one interface.
        let key = HidapiDeviceMonitor.interfaceKey(path: interface.path)
        guard !devices.contains(where: { $0.transport != nil && HidapiDeviceMonitor.interfaceKey(path: $0.path) == key })
        else {
            lastPresence = nil  // still owed: try again at the next poll
            return
        }
        let handle: any HidHandle
        do {
            handle = try backend.open(path: interface.path)
        } catch {
            add(nil)
            sink.yield(.openFailed(info, error as? IOKitError ?? .hidOpenFailed))
            return
        }
        if info.kind == .receiver {
            let transport = HidapiReceiverTransport.open(handle: handle, onFailure: { [weak self] in
                guard let self else { return }
                queue.async { self.transportDied(token: token) }
            })
            add(.receiver(transport))
            sink.yield(.connected(info, .receiver(transport)))
        } else {
            let transport = HidapiCableTransport(handle: handle, onFailure: { [weak self] in
                guard let self else { return }
                queue.async { self.transportDied(token: token) }
            })
            add(.cable(transport))
            sink.yield(.connected(info, .cable(transport)))
        }
    }

    /// The transport opened as `token` died while its device may still be listed (a receiver
    /// whose read or write failed, a cable with two failed calls in a row); its device is
    /// already closed.
    private func transportDied(token: Int) {
        guard !stopped, let index = devices.firstIndex(where: { $0.token == token }) else { return }
        let device = devices.remove(at: index)
        sink.yield(.disconnected(device.info))
        // A reopen that died before proving healthy: no further reopen. Otherwise this is a
        // first death (again): one reopen at the next poll.
        if diedOnce.contains(device.key), ContinuousClock.now - device.openedAt < healthyAfter {
            parked.insert(device.key)
        } else {
            diedOnce.insert(device.key)
            lastPresence = nil  // the reopen is owed even if presence does not change (Windows)
        }
    }
}
