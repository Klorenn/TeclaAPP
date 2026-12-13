import Foundation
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
private func notice(_ head: [UInt8]) -> ReceiverFrame {
    var raw = head + Array(repeating: 0, count: 19 - head.count)
    raw.append(ReceiverFrame.checksum(raw[0..<19]))
    return ReceiverFrame(decoding: raw)!
}
@Test func batteryNotices() {
    let a = notice([0x13,0x0A,0x01,0x00,0x04,0x02,0x58,0x10])
    let b = notice([0x13,0x0A,0x01,0x00,0x04,0x02,0x64,0x11])
    #expect(BatteryStatus.fromNotice(a) == BatteryStatus(percent: 88, isCharging: true, isFull: false))
    #expect(BatteryStatus.fromNotice(b) == BatteryStatus(percent: 100, isCharging: true, isFull: true))
}
@Test func otherNoticesAreNotBattery() {
    #expect(BatteryStatus.fromNotice(notice([0x13,0x0A,0x01,0x00,0x04,0x05,0x49,0x01])) == nil)
    #expect(BatteryStatus.fromNotice(notice([0x13,0x0A,0x01,0x00,0x04,0x07,0x49,0x01])) == nil)
    #expect(BatteryStatus.fromNotice(notice([0x13,0x0A,0x01,0x00,0x04,0x02,0xC8,0x00])) == nil)
    #expect(BatteryStatus.fromNotice(notice([0x13,0x0A,0x02,0x00,0x04,0x02,0x58,0x10])) == nil)
    #expect(BatteryStatus.fromNotice(notice([0x13,0x0A,0x01,0x00,0x03,0x02,0x58,0x10])) == nil)
}
/// Real frames from the F99 Pro: with type 02 the keyboard also says whether it is connected to the
/// receiver (01) or not (00). That is not a battery level of 1 % or 0 %.
@Test func connectionNoticesAreNotBattery() {
    #expect(BatteryStatus.fromNotice(notice([0x13,0x0A,0x01,0x00,0x04,0x02,0x01,0x00])) == nil)
    #expect(BatteryStatus.fromNotice(notice([0x13,0x0A,0x01,0x00,0x04,0x02,0x00,0x00])) == nil)
    // A real low level still counts: it carries flags, or is above 1.
    #expect(BatteryStatus.fromNotice(notice([0x13,0x0A,0x01,0x00,0x04,0x02,0x01,0x10]))
            == BatteryStatus(percent: 1, isCharging: true, isFull: false))
    #expect(BatteryStatus.fromNotice(notice([0x13,0x0A,0x01,0x00,0x04,0x02,0x02,0x00]))
            == BatteryStatus(percent: 2, isCharging: false, isFull: false))
}
/// The type-02 notice as the keyboard's connection to the receiver (the HUB's «online»).
@Test func connectionNotices() {
    func raw(_ head: [UInt8]) -> [UInt8] {
        var raw = head + Array(repeating: 0, count: 19 - head.count)
        raw.append(ReceiverFrame.checksum(raw[0..<19]))
        return raw
    }
    #expect(ConnectionNotice(raw([0x13,0x0A,0x01,0x00,0x04,0x02,0x01,0x00])) == .online)
    #expect(ConnectionNotice(raw([0x13,0x0A,0x01,0x00,0x04,0x02,0x00,0x00])) == .offline)
    #expect(ConnectionNotice(raw([0x13,0x0A,0x01,0x00,0x04,0x02,0x58,0x10])) == nil)   // a battery level
    #expect(ConnectionNotice(raw([0x13,0x0A,0x01,0x00,0x04,0x05,0x5F,0x01])) == nil)   // another type
    #expect(ConnectionNotice(raw([0x13,0x05,0x01,0x00,0x0A,0x03,0x00,0x00])) == nil)   // a reply
    #expect(ConnectionNotice([0x13, 0x0A]) == nil)
}
/// A wake notice inside the cooldown is answered once the cooldown has passed, not dropped.
@Test func wakeNoticeRetriesAfterTheCooldown() {
    let attempt = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(AsleepRetry.wakeRetryDelay(lastAttempt: attempt, now: attempt.addingTimeInterval(1)) == 4)
    #expect(AsleepRetry.wakeRetryDelay(lastAttempt: attempt, now: attempt.addingTimeInterval(5)) == 0)
    #expect(AsleepRetry.wakeRetryDelay(lastAttempt: attempt, now: attempt.addingTimeInterval(60)) == 0)
}
@Test func requests() {
    #expect(Request.identity.encoded() == frame([0x13,0x05,0x01,0x00,0x00], sum: 0x19))
    #expect(Request.battery.encoded()  == frame([0x13,0x4A,0x01,0x00,0x00], sum: 0x5E))
    #expect(Request.read(.lighting).encoded() == frame([0x13,0x44,0x01,0x00,0x00], sum: 0x58))
    #expect(Request.read(.keymap, layer: 1).encoded()[4] == 0x10)
}
