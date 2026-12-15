import Testing
@testable import TeclaKit

private let blade = BladeCatalog.model(productID: 0x0253)!
private let red = KeyColor(r: 255, g: 0, b: 0)
private let lighting = BladeLighting(brightness: 80, color: red)

private func makeWriter(_ link: any RazerTransport) -> BladeLightingWriter {
    BladeLightingWriter(transport: link, model: blade, idle: FakeIdle(), clock: VirtualClock())
}

@Test func bladeEffectThenBrightnessAndVerification() async throws {
    let device = SimulatedBlade(model: blade)
    let writer = makeWriter(device)
    await #expect(throws: BladeError.notIdentified) { _ = try await writer.apply(lighting) }
    let info = try await writer.identify()
    #expect(info.firmware == "v1.5" && info.layoutID == 1 && info.brightness == 50)
    let receipt = try await writer.apply(lighting)
    #expect(receipt.brightnessRead == 80)
    let expected: [BladeCommand] = [.staticColor(red), .setBrightness(.blade, 204), .readBrightness(.blade)]
    #expect(Array(device.received.dropFirst(3)) == expected.map(\.report))
    #expect(device.shown == .staticColor(red))
    device.brightnessMask = 0xFC
    let masked = try await writer.apply(BladeLighting(brightness: 100))
    #expect(masked.brightnessRead == 99)
    device.statuses = [2, 2, 3]
    let unread = try await writer.apply(lighting)
    #expect(unread.brightnessRead == nil)
}

@Test func bladeCustomUsesLEDVariant() async throws {
    let device = SimulatedBlade(model: blade)
    device.supportsBladeBrightness = false
    let writer = makeWriter(device)
    let identity = try await writer.identify()
    #expect(identity.variant == .led)
    var custom = BladeLighting(effect: .custom)
    custom.perKey[87] = red
    _ = try await writer.apply(custom)
    #expect(device.received.map(\.commandID) == [0x81, 0x86, 0x84, 0x83, 11, 11, 11, 11, 11, 11, 10, 3, 0x83])
    #expect(device.received[4..<10].map { $0.arguments[1] } == [0, 1, 2, 3, 4, 5])
    #expect(device.rows[5][6...8] == [red, red, red])
    #expect(device.shown == .show)
}

@Test func bladeBusyAndRejected() async throws {
    let device = SimulatedBlade(model: blade)
    let writer = makeWriter(device)
    _ = try await writer.identify()
    device.replyTransactionID = 0x3F
    device.corruptReplyChecksum = true
    device.statuses = Array(repeating: 1, count: 6)
    let receipt = try await writer.apply(lighting)
    #expect(receipt.busyReplies == 1)
    #expect(await writer.oddReplies == 8)
    device.statuses = [3]
    await #expect(throws: BladeError.rejected(step: .effect, status: 3)) {
        _ = try await writer.apply(BladeLighting(effect: .off))
    }
    #expect(device.received.count == 7)
    #expect(device.shown == .staticColor(red))
}

@Test func bladeNeverSendsWhileTyping() async {
    let device = SimulatedBlade(model: blade)
    let clock = VirtualClock()
    let writer = BladeLightingWriter(transport: device, model: blade, idle: FakeIdle(anyKeyDown: true), clock: clock)
    await #expect(throws: BladeError.userTyping) { _ = try await writer.identify() }
    #expect(clock.now() == .seconds(10))
    #expect(device.received.isEmpty)
}

@Test func bladeShortReplyRetriesOnce() async {
    let handle = FakeHidHandle()
    handle.state.withLock { $0.featureReplies = Array(repeating: Array(repeating: 0, count: 64), count: 12) }
    let writer = makeWriter(RazerHidTransport(handle: handle, model: blade))
    await #expect(throws: BladeError.noReply(step: .firmware, lastLength: 64)) { _ = try await writer.identify() }
    #expect(handle.features == Array(repeating: BladeCommand.readFirmware.report.wire, count: 2))
}

@Test func bladeIgnoresAnUnrelatedReplyAndWrongReportID() async throws {
    let handle = FakeHidHandle()
    func reply(_ command: BladeCommand, id: UInt8 = 0) -> [UInt8] {
        var bytes = command.report.wire
        bytes[0] = id
        bytes[1] = 2
        return bytes
    }
    handle.state.withLock {
        $0.featureReplies = [reply(.readLayout), reply(.readFirmware, id: 7), reply(.readFirmware),
                             reply(.readLayout), reply(.readBrightness(.blade))]
    }
    let writer = makeWriter(RazerHidTransport(handle: handle, model: blade))
    _ = try await writer.identify()
    #expect(handle.features.count == 3)
    #expect(handle.state.withLock { $0.getFeatureCalls.count } == 5)
}

@Test func bladeSerializesConcurrentSaves() async throws {
    let device = SimulatedBlade(model: blade)
    let writer = makeWriter(device)
    _ = try await writer.identify()
    async let first = writer.apply(lighting)
    async let second = writer.apply(BladeLighting(effect: .off))
    _ = try await (first, second)
    let ids = device.received.dropFirst(3).map(\.commandID)
    #expect(ids == [10, 4, 0x84, 10, 4, 0x84])
}
