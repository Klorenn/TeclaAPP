import Foundation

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
///
/// `@unchecked Sendable`: `closed` is only touched on `queue`.
final class HidapiCableTransport: CableTransport, @unchecked Sendable {
    static let timeout: Duration = .seconds(3)

    private let handle: any HidHandle
    private let queue = DispatchQueue(label: "local.tecla.hidapi-cable")
    private var closed = false

    /// Takes over `handle`, an open cable interface; `close()` closes it.
    init(handle: any HidHandle) {
        self.handle = handle
    }

    func setFeature(_ bytes: [UInt8]) async throws {
        do {
            try CableSafetyGate.checkShape(bytes)
        } catch {
            throw CableError.blocked(error)
        }
        try await BlockingCall.run(on: queue, timeout: Self.timeout) { [self] in
            guard !closed else { throw IOKitError.notOpen }
            try handle.sendFeature(bytes)
        }
    }

    func getFeature() async throws -> [UInt8] {
        try await BlockingCall.run(on: queue, timeout: Self.timeout) { [self] in
            guard !closed else { throw IOKitError.notOpen }
            let reply = try handle.getFeature(reportID: FeatureReport.reportID, length: FeatureReport.length)
            // Empty: `CableReply` then reports `.unexpectedReply` for the command that was sent.
            return reply.withUnsafeBufferPointer { FeatureReport.normalized($0) } ?? []
        }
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
}
