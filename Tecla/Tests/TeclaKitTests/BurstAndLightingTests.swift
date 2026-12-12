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
