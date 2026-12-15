import Testing
import Synchronization
@testable import TeclaKit

@Test func razerTransportChecksGateAndClosesOnceAfterTwoErrors() async throws {
    let handle = FakeHidHandle()
    let calls = Atomic(0)
    let model = try #require(BladeCatalog.model(productID: 0x0253))
    let link = RazerHidTransport(handle: handle, model: model) { calls.add(1, ordering: .relaxed) }
    var forbidden = BladeCommand.show.report.wire
    forbidden[7] = 0x0D
    await #expect(throws: RazerSafetyError.self) { try await link.send(forbidden) }
    #expect(handle.features.isEmpty)
    try await link.send(BladeCommand.readLayout.report.wire)
    #expect(handle.features == [BladeCommand.readLayout.report.wire])
    handle.state.withLock { $0.featureError = .notOpen }
    for _ in 0..<3 {
        await #expect(throws: IOKitError.self) { _ = try await link.receive() }
    }
    #expect(calls.load(ordering: .relaxed) == 1)
    #expect(handle.closeCount == 1)
    #expect(handle.violations.isEmpty)
    let gets = handle.state.withLock { $0.getFeatureCalls }
    #expect(gets.count == 2)
    #expect(gets.allSatisfy { $0 == (0, 91) })
}
