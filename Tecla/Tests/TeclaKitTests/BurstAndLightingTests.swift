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
@Test func lightingSummaryF75Layout() {
    var block = [UInt8](repeating: 0, count: 128); block[126] = 0x5A; block[127] = 0xA5
    block[10] = 3; block[62] = 7; block[63] = 0x25
    #expect(LightingSummary.parse(block) == LightingSummary(effect: 3, effectName: "Espectro", brightness: 7, speed: 2))
    block[127] = 0; #expect(LightingSummary.parse(block) == nil)
}
@Test func livePreviewRed() {
    #expect(LivePreview.wholeBoard(red: 0xFF, green: 0, blue: 0).encoded()
            == frame([0x13,0x88,0x01,0x00,0x23,0xFF,0x00,0x00], sum: 0xBE))
}
