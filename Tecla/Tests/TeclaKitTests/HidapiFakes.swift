import Foundation
import Synchronization
@testable import TeclaKit

struct HidWaitTimedOut: Error {}

/// Polls `condition` every millisecond for up to 3 s.
func hidWaitUntil(_ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !(await condition()) {
        guard ContinuousClock.now < deadline else { throw HidWaitTimedOut() }
        try await Task.sleep(for: .milliseconds(1))
    }
}

/// A scripted hidapi device handle. Records every call and every breach of hidapi's rules:
/// a call after `close()`, `close()` while a call is running, two reads or two writes at once.
final class FakeHidHandle: HidHandle, Sendable {
    enum ReadStep: Sendable {
        case report([UInt8])
        /// The read fails after this delay (the device was unplugged).
        case fail(after: Duration)
    }

    struct State {
        var features: [[UInt8]] = []
        var writes: [[UInt8]] = []
        var getFeatureCalls: [(reportID: UInt8, length: Int)] = []
        var featureReplies: [[UInt8]] = []
        var featureError: IOKitError?
        var writeError: IOKitError?
        var sendFeatureGate: DispatchSemaphore?
        var sendFeatureDelay: Duration = .zero
        /// `close()` takes this long (the old handle of a path is still closing).
        var closeDelay: Duration = .zero
        var reads: [ReadStep] = []
        var readCalls = 0
        var closeCount = 0
        var activeCalls = 0
        var activeReads = 0
        var activeWrites = 0
        var violations: [String] = []
    }

    let state = Mutex(State())

    var closeCount: Int { state.withLock { $0.closeCount } }
    var violations: [String] { state.withLock { $0.violations } }
    var features: [[UInt8]] { state.withLock { $0.features } }
    var writes: [[UInt8]] { state.withLock { $0.writes } }

    func script(_ steps: [ReadStep]) { state.withLock { $0.reads += steps } }

    private func enter(read: Bool = false, write: Bool = false) {
        state.withLock { state in
            if state.closeCount > 0 { state.violations.append("call after close") }
            state.activeCalls += 1
            if read {
                if state.activeReads > 0 { state.violations.append("two reads at once") }
                state.activeReads += 1
            }
            if write {
                if state.activeWrites > 0 { state.violations.append("two writes at once") }
                state.activeWrites += 1
            }
        }
    }

    private func leave(read: Bool = false, write: Bool = false) {
        state.withLock { state in
            state.activeCalls -= 1
            if read { state.activeReads -= 1 }
            if write { state.activeWrites -= 1 }
        }
    }

    func sendFeature(_ bytes: [UInt8]) throws {
        enter(write: true)
        defer { leave(write: true) }
        let (delay, error, gate) = state.withLock { state in
            state.features.append(bytes)
            return (state.sendFeatureDelay, state.featureError, state.sendFeatureGate)
        }
        if let gate, gate.wait(timeout: .now() + 5) == .timedOut { throw HidWaitTimedOut() }
        if delay > .zero { Thread.sleep(forTimeInterval: Double(delay.components.seconds) + Double(delay.components.attoseconds) / 1e18) }
        if let error { throw error }
    }

    func getFeature(reportID: UInt8, length: Int) throws -> [UInt8] {
        enter(write: true)
        defer { leave(write: true) }
        return try state.withLock { state in
            state.getFeatureCalls.append((reportID, length))
            if let error = state.featureError { throw error }
            return state.featureReplies.isEmpty ? [] : state.featureReplies.removeFirst()
        }
    }

    func write(_ bytes: [UInt8]) throws {
        enter(write: true)
        defer { leave(write: true) }
        try state.withLock { state in
            state.writes.append(bytes)
            if let error = state.writeError { throw error }
        }
    }

    func read(timeoutMs: Int) throws -> [UInt8]? {
        enter(read: true)
        defer { leave(read: true) }
        state.withLock { $0.readCalls += 1 }
        let deadline = ContinuousClock.now + .milliseconds(timeoutMs)
        while true {
            let step = state.withLock { state -> ReadStep? in
                state.reads.isEmpty ? nil : state.reads.removeFirst()
            }
            switch step {
            case .report(let bytes):
                return bytes
            case .fail(let after):
                Thread.sleep(forTimeInterval: Double(after.components.seconds) + Double(after.components.attoseconds) / 1e18)
                throw IOKitError.hidIOFailed
            case nil:
                guard ContinuousClock.now < deadline else { return nil }
                Thread.sleep(forTimeInterval: 0.002)
            }
        }
    }

    func close() {
        let delay = state.withLock { state in
            if state.activeCalls > 0 { state.violations.append("close during a call") }
            return state.closeDelay
        }
        if delay > .zero { Thread.sleep(forTimeInterval: Double(delay.components.seconds) + Double(delay.components.attoseconds) / 1e18) }
        state.withLock { $0.closeCount += 1 }
    }
}

/// A scripted hidapi: the entries `enumerate()` and `enumerateOthers()` return and what
/// `open(path:)` gives per path.
final class FakeHidBackend: HidBackend, Sendable {
    struct State {
        var entries: [HidDeviceEntry] = []
        var enumerateFails = false
        var openErrors: [String: IOKitError] = [:]
        var opened: [String] = []
        var handles: [FakeHidHandle] = []
        /// Every successful open, with its path.
        var openedHandles: [(path: String, handle: FakeHidHandle)] = []
        var enumerations = 0
        /// What `presence()` returns (`nil`: not available, as on Linux).
        var presence: [String]?
        var presenceCalls = 0
        /// What `enumerateOthers()` returns, and how many times it was called.
        var others: [HidDeviceEntry] = []
        var otherListings = 0
        /// An open of a path whose previous handle is still open.
        var violations: [String] = []
    }

    let state = Mutex(State())

    var opened: [String] { state.withLock { $0.opened } }
    var handles: [FakeHidHandle] { state.withLock { $0.handles } }
    var enumerations: Int { state.withLock { $0.enumerations } }
    var violations: [String] { state.withLock { $0.violations } }
    var otherListings: Int { state.withLock { $0.otherListings } }
    var presenceCalls: Int { state.withLock { $0.presenceCalls } }

    /// Paths of the handles still open.
    var openPaths: [String] {
        state.withLock { $0.openedHandles }.filter { $0.handle.closeCount == 0 }.map(\.path)
    }

    func set(_ entries: [HidDeviceEntry]) { state.withLock { $0.entries = entries } }
    func setOthers(_ entries: [HidDeviceEntry]) { state.withLock { $0.others = entries } }

    func enumerate() throws -> [HidDeviceEntry] {
        try state.withLock { state in
            state.enumerations += 1
            if state.enumerateFails { throw IOKitError.hidIOFailed }
            return state.entries
        }
    }

    func enumerate(vendorID: Int, productIDs: Set<Int>) throws -> [HidDeviceEntry] {
        try enumerate().filter { $0.vendorID == vendorID && productIDs.contains($0.productID) }
    }

    func presence(vendorID: Int, productIDs: Set<Int>) -> [String]? { presence() }

    func enumerateOthers() throws -> [HidDeviceEntry] {
        state.withLock { state in
            state.otherListings += 1
            return state.others
        }
    }

    func presence() -> [String]? {
        state.withLock { state in
            state.presenceCalls += 1
            return state.presence
        }
    }

    func open(path: String) throws -> any HidHandle {
        try state.withLock { state in
            state.opened.append(path)
            if let error = state.openErrors[path] { throw error }
            if state.openedHandles.contains(where: { $0.path == path && $0.handle.closeCount == 0 }) {
                state.violations.append("opened \(path) while still open")
            }
            let handle = FakeHidHandle()
            state.handles.append(handle)
            state.openedHandles.append((path, handle))
            return handle
        }
    }
}

extension HidDeviceEntry {
    /// The receiver's vendor interface as hidapi on Linux lists it: one entry per usage pair,
    /// all with the same path.
    static func linuxReceiver(_ path: String = "/dev/hidraw3") -> [HidDeviceEntry] {
        [(0x01, 0x06), (0x0C, 0x01), (0xFF00, 0x01), (0xFF02, 0x02)].map {
            HidDeviceEntry(path: path, vendorID: 0x3554, productID: 0xFA09, usagePage: $0.0, usage: $0.1,
                           product: "2.4G Wireless Receiver", interfaceNumber: 1)
        }
    }

    /// The keyboard's cable interface on Linux: 0xFF00 is not its first collection.
    static func linuxCable(_ path: String = "/dev/hidraw5") -> [HidDeviceEntry] {
        [(0x01, 0x80), (0x0C, 0x01), (0xFF00, 0x01), (0x01, 0x06)].map {
            HidDeviceEntry(path: path, vendorID: 0x258A, productID: 0x010C, usagePage: $0.0, usage: $0.1,
                           product: "Gaming Keyboard", interfaceNumber: 1)
        }
    }
}
