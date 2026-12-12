import Testing
@testable import TeclaKit

@Test func checksumVectors() {
    #expect(ReceiverFrame.checksum([0x13, 0x05, 0x01]) == 0x19)
    #expect(ReceiverFrame.checksum([0x13, 0x4A, 0x01]) == 0x5E)
    #expect(ReceiverFrame.checksum([0x13, 0x44, 0x01]) == 0x58)
}
@Test func encodesIdentityRequest() {
    #expect(ReceiverFrame(command: 0x05).encoded() == frame([0x13, 0x05, 0x01, 0x00, 0x00], sum: 0x19))
}
@Test func encodesSubAndLength() {
    let f = ReceiverFrame(command: 0x88, sub: 2, payload: [0xFF, 0x00, 0x00])
    #expect(f.encoded() == frame([0x13, 0x88, 0x01, 0x00, 0x23, 0xFF, 0x00, 0x00], sum: 0xBE))
}
@Test func decodesBothForms() {
    let raw = frame([0x13, 0x4A, 0x01, 0x00, 0x02, 0x5F, 0x01], sum: 0xC0)
    let a = ReceiverFrame(decoding: raw), b = ReceiverFrame(decoding: Array(raw.dropFirst()))
    #expect(a != nil && a == b)
    #expect(a?.command == 0x4A && a?.length == 2 && a?.payload[0] == 0x5F)
}
@Test func rejectsBadInput() {
    var raw = frame([0x13, 0x4A, 0x01, 0x00, 0x02, 0x5F, 0x01], sum: 0xC0); raw[19] = 0xC1
    #expect(ReceiverFrame(decoding: raw) == nil)                  // suma
    #expect(ReceiverFrame(decoding: [0x04] + Array(repeating: 0, count: 19)) == nil) // otro ID
    #expect(ReceiverFrame(decoding: [0x13, 0x05]) == nil)          // longitud
}
@Test func errorBit() {
    #expect(ReceiverFrame(decoding: frame([0x13, 0x44, 0x81], sum: 0xD8))?.isError == true)
}
