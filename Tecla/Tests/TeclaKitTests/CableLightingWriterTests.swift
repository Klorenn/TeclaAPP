import Foundation
import Testing
@testable import TeclaKit

private let f99ProCode = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])

private func makeWriter(_ transport: FakeCableTransport, _ clock: VirtualClock, root: URL = temporaryBackupRoot(),
                        idle: FakeIdle = FakeIdle()) -> CableLightingWriter {
    CableLightingWriter(transport: transport, idle: idle, backups: BackupStore(root: root), clock: clock)
}

@Test func cableIdentifyThenBattery() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    let writer = makeWriter(transport, clock)
    let identity = try await writer.identify()
    #expect(identity == Identity(code: f99ProCode, firmware: []))
    #expect(await writer.identity == identity)
    #expect(await writer.model == .f99Pro)
    #expect(try await writer.readBattery() == BatteryStatus(percent: 88, isCharging: true))
    #expect(transport.frames == [CableRequest.identity.bytes, CableRequest.battery.bytes])
    #expect(transport.calls == [.set(0x82), .get, .set(0x87), .get])
    // Each GET right after its SET; ≥ 30 ms between SETs.
    #expect(transport.entries.map(\.at) == [.zero, .zero, .milliseconds(30), .milliseconds(30)])
}

@Test func cableBatteryNeedsNoIdentity() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    transport.batteryData = [100, 0x11]
    transport.longReplies = true
    let writer = makeWriter(transport, clock)
    #expect(try await writer.readBattery() == BatteryStatus(percent: 100, isCharging: true))
    #expect(transport.setCommands == [0x87])
}

@Test func cableGapCountsFromTheLastSet() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    transport.latency = .milliseconds(12)
    let writer = makeWriter(transport, clock)
    _ = try await writer.identify()
    _ = try await writer.readBattery()
    clock.advance(by: .milliseconds(500))
    _ = try await writer.readBattery()
    let sets = transport.entries.filter { $0.call != .get }.map(\.at)
    #expect(sets == [.zero, .milliseconds(30), .milliseconds(554)])
    let gets = transport.entries.filter { $0.call == .get }.map(\.at)
    #expect(gets == [.milliseconds(12), .milliseconds(42), .milliseconds(566)])
}

@Test func cableWaitsUntilNoKeyAndIdle() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    let writer = makeWriter(transport, clock, idle: .typing(until: .seconds(1), on: clock))
    _ = try await writer.readBattery()
    let first = try #require(transport.entries.first)
    #expect(first.call == .set(0x87))
    // Not before 0.4 s after the last key; polled every 50 ms.
    #expect(first.at >= .milliseconds(1400) && first.at <= .milliseconds(1450))
}

@Test func cableGivesUpWhileTheUserTypes() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    let writer = makeWriter(transport, clock, idle: FakeIdle(anyKeyDown: true, secondsSinceLastKeyEvent: 0))
    await #expect(throws: CableError.userTyping) { try await writer.identify() }
    #expect(transport.calls.isEmpty)
    #expect(clock.now() >= .seconds(10))
}

@Test func cableWrongReplyIsAnError() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    transport.replyOverride[0x82] = [0x06, 0x84, 0x00, 0x00, 0x01, 0x00, 0x06, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01, 0x58]
    let writer = makeWriter(transport, clock)
    await #expect(throws: CableError.unexpectedReply(command: 0x82)) { try await writer.identify() }
    #expect(await writer.identity == nil)
    transport.replyOverride[0x87] = [0x06, 0x87, 0x00, 0x00, 0x01, 0x00, 0x02, 0x00, 0xC8, 0x00]  // 200 %
    await #expect(throws: CableError.unexpectedReply(command: 0x87)) { try await writer.readBattery() }
    transport.replyOverride[0x87] = [0x06, 0x87, 0x00, 0x00, 0x01, 0x00, 0x02, 0x00, 0x50]  // one byte short
    await #expect(throws: CableError.unexpectedReply(command: 0x87)) { try await writer.readBattery() }
}

@Test func cableUnknownModelIsIdentifiedButNotListed() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    transport.modelCode = [0x03, 0x00, 0x00, 0x00, 0x03, 0x7C]  // H108: known, but not in the HUB list
    let writer = makeWriter(transport, clock)
    _ = try await writer.identify()
    #expect(await writer.model == .h108)
    #expect(await writer.canWriteLighting == false)
    transport.modelCode = [0x03, 0x00, 0x00, 0x00, 0x01, 0x58]
    _ = try await writer.identify()
    #expect(await writer.canWriteLighting == true)
}

@Test func cableTransportErrorsBecomeCableErrors() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    transport.failGet[0x82] = IOKitError.notOpen
    transport.failGet[0x87] = IOKitError(code: Int32(bitPattern: 0xE00002D9))
    let writer = makeWriter(transport, clock)
    await #expect(throws: CableError.disconnected) { try await writer.identify() }
    await #expect(throws: CableError.transport(code: Int32(bitPattern: 0xE00002D9))) { try await writer.readBattery() }
    transport.failGet[0x87] = CableError.noResponse
    await #expect(throws: CableError.noResponse) { try await writer.readBattery() }
}

/// Concurrent callers take turns: a SET is always followed by its own GET.
@Test func cableCallsNeverInterleave() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    let writer = makeWriter(transport, clock)
    async let a = writer.identify()
    async let b = writer.readBattery()
    async let c = writer.readBattery()
    _ = try await (a, b, c)
    #expect(transport.calls.count == 6)
    for (index, call) in transport.calls.enumerated() {
        #expect(call == (index.isMultiple(of: 2) ? transport.calls[index] : .get))
        if index.isMultiple(of: 2) { #expect(call != .get) }
    }
}
