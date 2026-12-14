import Foundation
import Synchronization

/// Link to the receiver's vendor interface through hidapi: output report 0x13 out, input
/// report 0x13 in. Same contract as `IOKitTransport`:
///
/// - hidapi opens it shared, so the keyboard keeps typing for the system.
/// - `send` takes the 20-byte report, 0x13 first, and passes exactly those 20 bytes to
///   `hid_write`; anything else is refused before hidapi sees it.
/// - One reader thread calls `hid_read_timeout` with a short timeout, so it notices `close()`
///   within `readTimeoutMs`. hidapi puts the report ID first, so only buffers that start with
///   0x13 and hold at least 20 bytes are kept, cut to 20 (Windows pads every read to the
///   collection's longest input report) and checked by `InputReport.normalized`; keystrokes
///   and every other report are dropped unread.
/// - `inputReports` supports a single consumer; it finishes when the device goes away (a read
///   or a write fails) or `close()` runs, and when its consumer stops, the device is closed.
///   After a failure, sends fail at once with `IOKitError.notOpen` (as after an unplug on the
///   Mac) and `onFailure` runs once the device is closed, so the monitor can report the removal even
///   when the device comes back under the same path before the next poll.
/// - Writes run one at a time on `writeQueue`, alongside the reader's reads (hidapi allows a read
///   and a write at once). The device is closed once, on `writeQueue` after the reader has left
///   its last `hid_read_timeout`, so no call is ever inside hidapi when `hid_close` runs.
final class HidapiReceiverTransport: HIDTransport, Sendable {
    /// How long each `hid_read_timeout` waits; also how long `close()` may take to stop the reader.
    static let readTimeoutMs = 100

    let inputReports: AsyncStream<[UInt8]>

    private struct State {
        /// `close()` ran, or the reader stopped: no more sends, the reader leaves its loop.
        var stopping = false
        /// A read or a write failed in hidapi (not because of `close()`): `onFailure` runs once
        /// the device is closed.
        var failed = false
        /// `hid_close` has run.
        var closed = false
        /// Run once `hid_close` has run (`close(then:)`).
        var whenClosed: [@Sendable () -> Void] = []
    }

    private let handle: any HidHandle
    private let reports: AsyncStream<[UInt8]>.Continuation
    private let writeQueue = DispatchQueue(label: "local.tecla.hidapi-receiver")
    private let state = Mutex(State())

    /// Takes over `handle`, an open receiver interface, and starts reading. `onFailure` runs
    /// once, after the device is closed, if the transport stopped because a read or a write
    /// failed in hidapi (not because of `close()`).
    static func open(handle: any HidHandle,
                     onFailure: @escaping @Sendable () -> Void = {}) -> HidapiReceiverTransport {
        let transport = HidapiReceiverTransport(handle: handle)
        transport.reports.onTermination = { [weak transport] _ in transport?.close() }
        let reader = Thread { transport.readUntilStopped(onFailure: onFailure) }
        reader.name = "local.tecla.hidapi-reader"
        reader.start()
        return transport
    }

    private init(handle: any HidHandle) {
        self.handle = handle
        // Bounded so reports nobody reads do not pile up without limit.
        (inputReports, reports) = AsyncStream.makeStream(of: [UInt8].self, bufferingPolicy: .bufferingNewest(1024))
    }

    /// Sends one output report (the 20 bytes, 0x13 first) and waits until hidapi has written it.
    /// A failed write ends the transport like a failed read: on Windows `hid_write` gives up after
    /// 1 s with the write still pending in the driver, so nothing more is written on that handle.
    func send(_ report: [UInt8]) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            writeQueue.async { [self] in
                guard !state.withLock({ $0.stopping }) else { return done.resume(throwing: IOKitError.notOpen) }
                guard report.count == 20, report[0] == ReceiverFrame.reportID
                else { return done.resume(throwing: IOKitError.badArgument) }
                do {
                    try handle.write(report)
                    done.resume()
                } catch {
                    state.withLock { state in
                        if !state.stopping { state.failed = true }
                        state.stopping = true
                    }
                    reports.finish()  // the reader leaves within `readTimeoutMs`, then closes
                    done.resume(throwing: error)
                }
            }
        }
    }

    /// Ends `inputReports` and closes the device once the reader has stopped. Safe to call more
    /// than once, from any thread. `then` runs once the device is closed.
    func close(then: (@Sendable () -> Void)? = nil) {
        let closedAlready = state.withLock { state -> Bool in
            state.stopping = true
            if let then, !state.closed { state.whenClosed.append(then) }
            return state.closed
        }
        reports.finish()
        if closedAlready { then?() }
    }

    /// The 20-byte 0x13 report in a buffer `hid_read_timeout` filled, or `nil` for any other report.
    static func frame(fromHidapi raw: [UInt8]) -> [UInt8]? {
        guard raw.count >= 20, raw[0] == ReceiverFrame.reportID else { return nil }
        return raw.withUnsafeBufferPointer { InputReport.normalized(UnsafeBufferPointer(rebasing: $0[0..<20])) }
    }

    // MARK: - On the reader thread

    private func readUntilStopped(onFailure: @escaping @Sendable () -> Void) {
        while !state.withLock({ $0.stopping }) {
            let raw: [UInt8]?
            do {
                raw = try handle.read(timeoutMs: Self.readTimeoutMs)
            } catch {
                // The device is gone or was reset. A read that fails because `close()` already
                // ran is not reported.
                state.withLock { state in
                    if !state.stopping { state.failed = true }
                    state.stopping = true
                }
                break
            }
            if let raw, let frame = Self.frame(fromHidapi: raw) { reports.yield(frame) }
        }
        close()
        // Behind any write in progress; nothing reads any more.
        writeQueue.async { [self] in
            handle.close()
            let (waiting, failed) = state.withLock { state in
                state.closed = true
                defer { state.whenClosed = [] }
                return (state.whenClosed, state.failed)
            }
            waiting.forEach { $0() }
            if failed { onFailure() }
        }
    }
}
