import Foundation
import Synchronization

/// Only the serial queue accesses the handle, the failure count and the closed flag.
/// As for the AULA cable, a timeout stops waiting but cannot interrupt an active USB call.
public final class RazerHidTransport: RazerTransport, @unchecked Sendable {
    private let handle: any HidHandle
    private let model: BladeModel
    private let timeout: Duration
    private let onFailure: @Sendable () -> Void
    private let queue = DispatchQueue(label: "local.tecla.blade")
    private let inFlight = Atomic(0)
    private var failures = 0
    private var closed = false

    public init(handle: any HidHandle, model: BladeModel, timeout: Duration = .seconds(3),
                onFailure: @escaping @Sendable () -> Void = {}) {
        self.handle = handle
        self.model = model
        self.timeout = timeout
        self.onFailure = onFailure
    }

    public var isBusy: Bool { inFlight.load(ordering: .relaxed) > 0 }

    public func send(_ wire: [UInt8]) async throws {
        try RazerSafetyGate.check(wire, model: model)
        try await call { try $0.sendFeature(wire) }
    }

    public func receive() async throws -> [UInt8] {
        try await call { try $0.getFeature(reportID: 0, length: RazerReport.wireLength) }
    }

    public func close(then: (@Sendable () -> Void)? = nil) {
        queue.async { [self] in
            if !closed {
                closed = true
                handle.close()
            }
            then?()
        }
    }

    private func call<T: Sendable>(_ work: @escaping @Sendable (any HidHandle) throws -> T) async throws -> T {
        let deadline = ContinuousClock.now + timeout
        inFlight.add(1, ordering: .relaxed)
        return try await BlockingCall.run(on: queue, timeout: timeout) { [self] in
            defer { inFlight.subtract(1, ordering: .relaxed) }
            guard !closed else { throw IOKitError.notOpen }
            // Never start a write the caller has already abandoned.
            guard ContinuousClock.now < deadline else { throw CableError.noResponse }
            let result = Result { try work(handle) }
            if case .success = result, ContinuousClock.now < deadline {
                failures = 0
            } else {
                failures += 1
                if failures == 2 {
                    closed = true
                    handle.close()
                    onFailure()
                }
            }
            return try result.get()
        }
    }
}
