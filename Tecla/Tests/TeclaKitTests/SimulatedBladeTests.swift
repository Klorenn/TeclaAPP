import Testing
@testable import TeclaKit

@Test func simulatedBladeRefusesDamagedReports() async throws {
    let model = try #require(BladeCatalog.model(productID: 0x0255))
    let link = SimulatedBlade(model: model)
    var bad = BladeCommand.off.report.wire
    bad[89] ^= 1
    await #expect(throws: RazerSafetyError.checksumMismatch) { try await link.send(bad) }
    await #expect(throws: RazerSafetyError.self) { try await link.send(BladeCommand.show.report.wire) }
    #expect(link.received.isEmpty)
    #expect(link.shown == nil)
}
