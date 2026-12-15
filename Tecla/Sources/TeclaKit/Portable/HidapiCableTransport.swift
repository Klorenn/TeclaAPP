import Foundation
import Synchronization

/// Link to the keyboard's cable interface (258A:010C, page 0xFF00, usage 1) through hidapi:
/// feature report 0x06 out and back, nothing else. Same contract as `IOKitCableTransport`:
///
/// - hidapi opens it shared (hidraw is never exclusive; on Windows hidapi opens with
///   `FILE_SHARE_READ | FILE_SHARE_WRITE`), so the keyboard keeps typing for the system. No
///   input report is ever read here.
/// - `setFeature` refuses any frame that is not one of `CableSafetyGate`'s shapes, before
///   anything reaches hidapi; the 520-byte frame, 0x06 first, goes to `hid_send_feature_report`
///   as it is.
/// - `getFeature` reads into a 520-byte buffer with 0x06 first and returns the reply with 0x06
///   first (`FeatureReport.normalized`); anything empty or longer than 520 becomes `[]`.
/// - hidapi's calls block: they run one at a time on a private serial queue, and the caller
///   stops waiting after 3 s (`CableError.noResponse`) without retrying.
/// - `close()` runs on the same queue, so it waits for the call in progress and the handle is
///   never used after it.
/// - A call still queued when its caller gives up is dropped before it reaches hidapi.
/// - Two calls in a row that fail in hidapi (an error, or a call the caller gave up on after
///   3 s while it was inside hidapi), with no successful call between them, mean the handle is dead (a quick replug under
///   the same path, a USB reset): the handle is closed on `queue` once that call has returned,
///   and `onFailure` tells the monitor. One failed call alone changes nothing: the keyboard may
///   refuse one request and be fine. Each failing call still throws to its caller; a frame the
///   gate refuses never reaches hidapi and never counts.
///
/// `@unchecked Sendable`: `closed` and `failures` are only touched on `queue`.
final class HidapiCableTransport: CableTransport, @unchecked Sendable {
    static let timeout: Duration = .seconds(3)
    /// Failed calls in a row that close the handle.
    static let deadAfterFailures = 2

    private let handle: any HidHandle
    private let timeout: Duration
    private let onFailure: @Sendable () -> Void
    private let queue = DispatchQueue(label: "local.tecla.hidapi-cable")
    private var closed = false
    private var failures = 0
    private let inFlight = Atomic(0)

    /// Takes over `handle`, an open cable interface; `close()` closes it. `onFailure` runs once,
    /// after the handle is closed, when it was declared dead.
    init(handle: any HidHandle, timeout: Duration = HidapiCableTransport.timeout,
         onFailure: @escaping @Sendable () -> Void = {}) {
        self.handle = handle
        self.timeout = timeout
        self.onFailure = onFailure
    }

    /// A call is queued or inside hidapi (the monitor does not enumerate meanwhile on Windows).
    var isBusy: Bool { inFlight.load(ordering: .relaxed) > 0 }

    func setFeature(_ bytes: [UInt8]) async throws {
        do {
            try CableSafetyGate.checkShape(bytes)
        } catch {
            throw CableError.blocked(error)
        }
        try await call { try $0.sendFeature(bytes) }
    }

    func getFeature() async throws -> [UInt8] {
        let reply = try await call { try $0.getFeature(reportID: FeatureReport.reportID, length: FeatureReport.length) }
        // Empty: `CableReply` then reports `.unexpectedReply` for the command that was sent.
        return reply.withUnsafeBufferPointer { FeatureReport.normalized($0) } ?? []
    }

    /// Closes the device once any call in progress has finished. Safe to call more than once.
    /// `then` runs once the device is closed.
    func close(then: (@Sendable () -> Void)? = nil) {
        queue.async { [self] in
            if !closed {
                closed = true
                handle.close()
            }
            then?()
        }
    }

    /// Runs `work` on `queue` through `BlockingCall` and keeps the count of failures in a row.
    private func call<T: Sendable>(_ work: @escaping @Sendable (any HidHandle) throws -> T) async throws -> T {
        let queued = ContinuousClock.now
        inFlight.add(1, ordering: .relaxed)
        return try await BlockingCall.run(on: queue, timeout: timeout) { [self] in
            defer { inFlight.subtract(1, ordering: .relaxed) }
            guard !closed else { throw IOKitError.notOpen }
            // Still queued when the caller gave up (behind a hung call): never sent, since
            // nobody waits for it, and not counted, since it says nothing about the device.
            guard ContinuousClock.now - queued < timeout else { throw CableError.noResponse }
            let result = Result { try work(handle) }
            // The caller stopped waiting: a failure, whatever hidapi said in the end.
            let abandoned = ContinuousClock.now - queued >= timeout
            if case .success = result, !abandoned {
                failures = 0
            } else {
                failures += 1
                if failures >= Self.deadAfterFailures {
                    closed = true
                    handle.close()  // on `queue`, after the call returned
                    onFailure()
                }
            }
            return try result.get()
        }
    }
}
