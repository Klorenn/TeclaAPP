import Testing
@testable import TeclaKit

@Test func unidentifiedOnlyIdentity() throws {
    try SafetyGate.check(Request.identity.encoded(), channel: .receiver, model: nil)
    #expect(throws: SafetyError.commandNotAllowed(command: 0x4A, channel: .receiver)) {
        try SafetyGate.check(Request.battery.encoded(), channel: .receiver, model: nil) }
}
@Test func knownModelReadsAndLive() throws {
    for cmd: UInt8 in [0x05,0x4A,0x41,0x42,0x43,0x44,0x49,0x88] {
        try SafetyGate.check(ReceiverFrame(command: cmd).encoded(), channel: .receiver, model: .f99Pro)
    }
}
@Test(arguments: Array(SafetyGate.neverOnReceiver))
func neverOnReceiverIsRejected(cmd: UInt8) {
    #expect(throws: SafetyError.commandNotAllowed(command: cmd, channel: .receiver)) {
        try SafetyGate.check(ReceiverFrame(command: cmd).encoded(), channel: .receiver, model: .f99Pro) }
}
@Test(arguments: Array(0...255).map(UInt8.init))
func everythingElseRejectedOnReceiver(cmd: UInt8) {
    let allowed = SafetyGate.allowedCommands(channel: .receiver, model: .f99Pro)
    let result = Result { try SafetyGate.check(ReceiverFrame(command: cmd).encoded(), channel: .receiver, model: .f99Pro) }
    #expect((try? result.get()) != nil ? allowed.contains(cmd) : !allowed.contains(cmd))
}
@Test(arguments: Array(0...255).map(UInt8.init))
func nothingOnCableInThisPlan(cmd: UInt8) {
    #expect(throws: SafetyError.self) {
        try SafetyGate.check(ReceiverFrame(command: cmd).encoded(), channel: .cable, model: .f99Pro) }
}
@Test func malformed() {
    var bad = Request.identity.encoded(); bad[19] ^= 1
    #expect(throws: SafetyError.malformedFrame) { try SafetyGate.check(bad, channel: .receiver, model: nil) }
    #expect(throws: SafetyError.malformedFrame) { try SafetyGate.check([0x13, 0x05], channel: .receiver, model: nil) }
}
