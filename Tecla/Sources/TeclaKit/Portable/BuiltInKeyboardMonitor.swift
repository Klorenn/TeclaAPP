import Synchronization

public enum BuiltInProblem: Equatable, Sendable {
    case notPermitted, noControlInterface, openFailed(String)
}

public enum BuiltInKeyboardEvent: Sendable {
    case found(BladeModel, any RazerTransport)
    case unusable(BladeModel, BuiltInProblem, interfaces: [HidDeviceEntry])
    case gone
}

/// One serial consumer owns the handle. Failure callbacks, polls and user retries can only
/// enqueue requests. A second stream waits for the previous handle to finish closing.
public final class BuiltInKeyboardMonitor: Sendable {
    private enum Request: Sendable { case poll, retry, failed(Int) }
    private struct Watch {
        let requests: AsyncStream<Request>.Continuation
        let task: Task<Void, Never>
    }
    private let active = Mutex<Watch?>(nil)
    private let backend: any HidBackend
    private let interval: Duration

    public init(backend: any HidBackend, interval: Duration = .seconds(5)) {
        self.backend = backend
        self.interval = interval
    }

    /// The lighting interface: USB, generic-desktop mouse usage (page 1, usage 2). That is the
    /// control interface OpenRazer binds (`bInterfaceProtocol == MOUSE`), and it is not the
    /// typing interface (usage 6). The interface number is not fixed: 2020 Blades use 2, later
    /// ones do not. Several mouse usages are ambiguous unless exactly one of them is interface 2.
    public static func controlEntry(in entries: [HidDeviceEntry]) -> HidDeviceEntry? {
        let controls = entries.filter {
            $0.vendorID == BladeCatalog.vendorID && BladeCatalog.productIDs.contains($0.productID)
                && $0.bus == .usb && $0.usagePage == 1 && $0.usage == 2
                && !$0.path.isEmpty
        }
        if controls.count == 1 { return controls[0] }
        let numbered = controls.filter { $0.interfaceNumber == 2 }
        return numbered.count == 1 ? numbered[0] : nil
    }

    public func recheck() { active.withLock { $0?.requests }?.yield(.retry) }

    public func events() -> AsyncStream<BuiltInKeyboardEvent> {
        let (stream, sink) = AsyncStream.makeStream(of: BuiltInKeyboardEvent.self)
        let (requests, queue) = AsyncStream.makeStream(of: Request.self)
        active.withLock { current in
            let previous = current?.task
            previous?.cancel()
            let task = Task.detached { [backend, interval] in
                await previous?.value
                let timer = Task {
                    while !Task.isCancelled {
                        queue.yield(.poll)
                        do { try await Task.sleep(for: interval) } catch { break }
                    }
                }
                defer { timer.cancel(); queue.finish(); sink.finish() }
                var snapshot: [String]?
                var known: [HidDeviceEntry] = []
                var transport: RazerHidTransport?
                var generation = 0
                func disconnect(report: Bool = true) async {
                    if let old = transport {
                        transport = nil
                        await withCheckedContinuation { done in old.close { done.resume() } }
                    }
                    if report && !known.isEmpty { sink.yield(.gone) }
                    known = []
                    snapshot = nil
                }
                let vendor = BladeCatalog.vendorID
                let products = BladeCatalog.productIDs
                for await request in requests {
                    if Task.isCancelled { break }
                    if case .failed(let id) = request {
                        if id == generation { await disconnect() }
                        continue // only a poll or a user retry can reopen a dead handle
                    }
                    if case .retry = request { snapshot = nil }
                    let paths = backend.presence(vendorID: vendor, productIDs: products)
                    if let paths, paths == snapshot { continue }
                    guard let entries = try? backend.enumerate(vendorID: vendor, productIDs: products) else { continue }
                    let matches = entries.filter { $0.vendorID == vendor && products.contains($0.productID) }
                    if case .retry = request {
                        await disconnect(report: matches.isEmpty)
                    } else {
                        if matches == known { snapshot = paths; continue }
                        await disconnect()
                    }
                    snapshot = paths
                    known = matches
                    guard let first = matches.first, let model = BladeCatalog.model(productID: first.productID) else { continue }
                    guard matches.allSatisfy({ $0.productID == model.productID }),
                          let control = Self.controlEntry(in: matches) else {
                        sink.yield(.unusable(model, .noControlInterface, interfaces: matches))
                        continue
                    }
                    do {
                        let handle = try backend.open(path: control.path)
                        generation += 1
                        let link = RazerHidTransport(handle: handle, model: model) { [generation] in
                            queue.yield(.failed(generation))
                        }
                        transport = link
                        sink.yield(.found(model, link))
                    } catch {
                        let problem: BuiltInProblem = error as? IOKitError == .notPermitted
                            ? .notPermitted : .openFailed(String(describing: error))
                        sink.yield(.unusable(model, problem, interfaces: matches))
                    }
                }
                await disconnect()
            }
            sink.onTermination = { _ in task.cancel() }
            current = Watch(requests: queue, task: task)
        }
        return stream
    }
}
