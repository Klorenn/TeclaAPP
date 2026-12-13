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

/// The HUB's last 0x04 chunk says `len` 2 and still carries 14 data bytes (PRE 4.4).
@Test func encodesADeclaredLengthShorterThanThePayload() {
    let data: [UInt8] = [0x5A, 0xA5, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]
    let chunk = ReceiverFrame(command: 0x04, total: 10, index: 9, payload: data, length: 2)
    #expect(chunk.length == 2)
    let bytes = chunk.encoded()
    #expect(Array(bytes[0..<5]) == [0x13, 0x04, 0x0A, 0x09, 0x02])
    #expect(Array(bytes[5..<19]) == data)
    #expect(bytes[19] == ReceiverFrame.checksum(bytes[0..<19]))
    let decoded = ReceiverFrame(decoding: bytes)
    #expect(decoded?.length == 2 && decoded?.payload == data)
    // Without it, `len` is the payload's count, as before.
    #expect(ReceiverFrame(command: 0x04, total: 10, index: 0, payload: data).encoded()[4] == 0x0E)
}
