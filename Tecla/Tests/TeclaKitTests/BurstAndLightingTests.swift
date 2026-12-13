import Testing
@testable import TeclaKit

@Test func assemblesOutOfOrderBurst() {
    var a = BurstAssembler(command: 0x44, expectedLength: 20)
    let p1 = ReceiverFrame(command: 0x44, total: 2, index: 1, payload: Array(14..<20).map(UInt8.init))
    let p0 = ReceiverFrame(command: 0x44, total: 2, index: 0, payload: Array(0..<14).map(UInt8.init))
    #expect(a.add(p1) == .incomplete)
    #expect(a.add(p1) == .incomplete)                 // duplicado
    #expect(a.add(p0) == .complete(Array(0..<20).map(UInt8.init)))
}
@Test func assemblerReportsDeviceError() {
    var a = BurstAssembler(command: 0x44, expectedLength: 128)
    #expect(a.add(ReceiverFrame(command: 0x44, total: 0x81)) == .deviceError)
}
@Test func lightingSummaryFindsTheTableByTheMarker() {
    var block = [UInt8](repeating: 0, count: 128); block[56] = 0xFF; block[57] = 0xFF
    block[10] = 3; block[62] = 7; block[63] = 0x25
    let summary = LightingSummary.parse(block)
    #expect(summary?.effect == 3 && summary?.effectName == "Arcoíris de ensueño")
    #expect(summary?.brightness == 7 && summary?.speed == 2 && summary?.multicolor == false && summary?.color == nil)
    #expect(summary?.levels[3] == EffectLevels(brightness: 7, speed: 2, multicolor: false, color: nil))
    block[57] = 0x00; #expect(LightingSummary.parse(block) == nil)                 // no marker
    block[57] = 0xF0; #expect(LightingSummary.parse(block)?.brightness == 7)       // FF F0 counts too
}
@Test func livePreviewRed() {
    #expect(LivePreview.wholeBoard(red: 0xFF, green: 0, blue: 0).encoded()
            == frame([0x13,0x88,0x01,0x00,0x23,0xFF,0x00,0x00], sum: 0xBE))
}

/// The packets of a real 0x44 read: nine of 14 bytes and the last one, `len` 2, with `tail`
/// after `5A A5`.
func lightingBurst(_ block: [UInt8] = realF99ProBlock, tail: [UInt8] = zeroPadding) -> [[UInt8]] {
    (0..<10).map { index in
        let data = index < 9 ? Array(block[(14 * index)..<(14 * index + 14)]) : Array(block[126...]) + tail
        return ReceiverFrame(command: 0x44, total: 10, index: UInt8(index), payload: data,
                             length: index < 9 ? 14 : 2).encoded()
    }
}

/// The last packet of a 0x44 read as the user's F99 Pro sent it: `len` 2, `5A A5`, twelve zeros.
let realF99ProLastLightingPacket: [UInt8] = [0x13, 0x44, 0x0A, 0x09, 0x02, 0x5A, 0xA5,
                                             0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x6B]

/// The block is cut by each packet's `len`; `raw` keeps the 14 data bytes of every packet, as
/// the HUB does (PRE 2.6): 140 bytes for the LED block, the last 12 after `5A A5`.
@Test func assemblerKeepsEveryPacketsDataBytes() throws {
    #expect(lightingBurst().last == realF99ProLastLightingPacket)
    for tail in [zeroPadding, (1...12).map { UInt8($0) }] {
        var assembler = BurstAssembler(command: 0x44, expectedLength: 128)
        var result = AssemblyResult.incomplete
        // Out of order and with a duplicate: the first packet of each index counts.
        let packets = lightingBurst(tail: tail)
        for raw in [packets[9], packets[9]] + packets[0..<9] {
            result = assembler.add(try #require(ReceiverFrame(decoding: raw)))
        }
        #expect(result == .complete(realF99ProBlock))
        #expect(assembler.raw == realF99ProBlock + tail)
    }
}
