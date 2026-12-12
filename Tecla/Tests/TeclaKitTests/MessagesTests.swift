import Testing
@testable import TeclaKit

@Test func identifiesF99FromRealCapture() {
    let f = ReceiverFrame(decoding: frame([0x13,0x05,0x01,0x00,0x0A,0x03,0,0,0,0,0xA4,0x01], sum: 0xCB))!
    let id = Identity.parse(f)!
    #expect(id.code.hex == "03 00 00 00 00 A4")
    #expect(ModelCatalog.model(for: id.code) == .f99)
}
@Test func identifiesF99Pro() {
    let f = ReceiverFrame(decoding: frame([0x13,0x05,0x01,0x00,0x0A,0x03,0,0,0,0x01,0x58,0x01], sum: 0x80))!
    #expect(ModelCatalog.model(for: Identity.parse(f)!.code) == .f99Pro)
}
@Test func bothF87ProCodes() {
    #expect(ModelCatalog.model(for: ModelCode(bytes: [3,0,0,0,0x01,0x0B])) == .f87Pro)
    #expect(ModelCatalog.model(for: ModelCode(bytes: [3,0,0,0,0x03,0xE3])) == .f87Pro)
}
@Test func otherBrandsAreUnknown() {
    #expect(ModelCatalog.model(for: ModelCode(bytes: [3,0,0,0,0,0x65])) == nil)
    #expect(ModelCatalog.model(for: ModelCode(bytes: [2,0,0,0,0,0x37])) == nil)
    #expect(ModelCatalog.model(for: ModelCode(bytes: [9,0,0,0,0,0xA4])) == nil)
}
@Test func batteryReplies() {
    let a = ReceiverFrame(decoding: frame([0x13,0x4A,0x01,0x00,0x02,0x5F,0x01], sum: 0xC0))!
    let b = ReceiverFrame(decoding: frame([0x13,0x4A,0x01,0x00,0x02,0x64,0x10], sum: 0xD4))!
    #expect(BatteryStatus.fromBatteryReply(a) == BatteryStatus(percent: 95, isCharging: false))
    #expect(BatteryStatus.fromBatteryReply(b) == BatteryStatus(percent: 100, isCharging: true))
}
@Test func batteryNotices() {
    let a = ReceiverFrame(decoding: frame([0x13,0x0A,0x01,0x00,0x04,0x05,0x49,0x01], sum: 0x71))!
    let b = ReceiverFrame(decoding: frame([0x13,0x0A,0x01,0x00,0x04,0x05,0x50,0x10], sum: 0x87))!
    #expect(BatteryStatus.fromNotice(a) == BatteryStatus(percent: 73, isCharging: false))
    #expect(BatteryStatus.fromNotice(b) == BatteryStatus(percent: 80, isCharging: true))
}
@Test func requests() {
    #expect(Request.identity.encoded() == frame([0x13,0x05,0x01,0x00,0x00], sum: 0x19))
    #expect(Request.battery.encoded()  == frame([0x13,0x4A,0x01,0x00,0x00], sum: 0x5E))
    #expect(Request.read(.lighting).encoded() == frame([0x13,0x44,0x01,0x00,0x00], sum: 0x58))
    #expect(Request.read(.keymap, layer: 1).encoded()[4] == 0x10)
}
