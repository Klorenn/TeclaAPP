import Testing
@testable import TeclaKit

/// The spec's example: static red, `00 FF 00 00 00 04 03 0A 06 FF 00 00`, zeros, checksum `F4`, `00`.
@Test func staticRedReportIsTheSpecsExample() {
    let wire = RazerReport(commandClass: 0x03, commandID: 0x0A, dataSize: 0x04, arguments: [0x06, 0xFF, 0x00, 0x00]).wire
    #expect(wire.count == 91)
    #expect(wire[0] == 0x00)
    #expect(Array(wire[1...12]) == [0x00, 0xFF, 0, 0, 0, 0x04, 0x03, 0x0A, 0x06, 0xFF, 0, 0])
    #expect(wire[13..<89].allSatisfy { $0 == 0 })
    #expect(wire[89] == 0xF4)
    #expect(wire[90] == 0x00)
}

@Test func checksumIsTheXorOfBytes2To87() {
    var ninety = [UInt8](repeating: 0, count: 90)
    #expect(RazerReport.checksum(ninety) == 0)
    // Bytes 0, 1, 88 and 89 are outside the range.
    ninety[0] = 0x55
    ninety[1] = 0xAA
    ninety[88] = 0x33
    ninety[89] = 0x44
    #expect(RazerReport.checksum(ninety) == 0)
    ninety[2] = 0x01
    ninety[87] = 0x10
    ninety[40] = 0x04
    #expect(RazerReport.checksum(ninety) == 0x15)
}

@Test func reportInitialisesLikeARequest() {
    let report = RazerReport(commandClass: 0x00, commandID: 0x81, dataSize: 0x02, arguments: [])
    #expect(report.status == 0x00)
    #expect(report.transactionID == 0xFF)
    #expect(report.arguments == [UInt8](repeating: 0, count: 80))
    #expect(report.checksumIsValid)
    #expect(report.wire.count == 91)
}

@Test func parseRoundTrips() throws {
    let report = RazerReport(commandClass: 0x03, commandID: 0x0B, dataSize: 0x34, arguments: (0..<52).map { UInt8($0 &+ 1) })
    let parsed = try #require(RazerReport.parse(report.wire))
    #expect(parsed == report)
    #expect(parsed.wire == report.wire)
    #expect(parsed.checksumIsValid)
    #expect(parsed.commandClass == 0x03 && parsed.commandID == 0x0B && parsed.dataSize == 0x34)
    #expect(parsed.arguments.count == 80)
}

@Test func parseNeedsExactly91BytesStartingWithZero() {
    let wire = RazerReport(commandClass: 0x00, commandID: 0x81, dataSize: 2, arguments: []).wire
    #expect(RazerReport.parse(Array(wire.dropLast())) == nil)
    #expect(RazerReport.parse(wire + [0]) == nil)
    #expect(RazerReport.parse([]) == nil)
    var other = wire
    other[0] = 0x01
    #expect(RazerReport.parse(other) == nil)
    other[0] = 0x02
    #expect(RazerReport.parse(other) == nil)
}

/// A reply is read as it comes: a wrong checksum or another transaction id is reported, not rejected.
@Test func parseIsLenientWithReplies() throws {
    var wire = RazerReport(commandClass: 0x0E, commandID: 0x84, dataSize: 2, arguments: [0x01, 0x80]).wire
    wire[1] = 0x02  // status ok
    wire[2] = 0x3F  // another transaction id
    wire[89] ^= 0xFF
    let reply = try #require(RazerReport.parse(wire))
    #expect(reply.status == 0x02)
    #expect(reply.transactionID == 0x3F)
    #expect(reply.checksumIsValid == false)
    #expect(reply.arguments[1] == 0x80)
    #expect(reply.wire == wire)
}

@Test func replyWithGoodChecksumAndOtherHeaderBytesIsValid() throws {
    var wire = RazerReport(commandClass: 0x00, commandID: 0x81, dataSize: 2, arguments: [1, 2]).wire
    wire[3] = 0x00
    wire[4] = 0x07  // remaining packets: part of the checksummed range
    wire[89] = RazerReport.checksum(Array(wire[1..<91]))
    let reply = try #require(RazerReport.parse(wire))
    #expect(reply.checksumIsValid)
    #expect(reply.wire == wire)
    wire[4] = 0x08
    #expect(try #require(RazerReport.parse(wire)).checksumIsValid == false)
}

@Test func everyStatusOfTheSpecHasItsValue() {
    #expect(RazerReport.Status.new.rawValue == 0)
    #expect(RazerReport.Status.busy.rawValue == 1)
    #expect(RazerReport.Status.ok.rawValue == 2)
    #expect(RazerReport.Status.failed.rawValue == 3)
    #expect(RazerReport.Status.noResponse.rawValue == 4)
    #expect(RazerReport.Status.notSupported.rawValue == 5)
    var wire = RazerReport(commandClass: 0, commandID: 0x81, dataSize: 2, arguments: []).wire
    wire[1] = 0x05
    #expect(RazerReport.parse(wire)?.knownStatus == .notSupported)
    wire[1] = 0x09
    #expect(RazerReport.parse(wire)?.knownStatus == nil)
    #expect(RazerReport.parse(wire)?.status == 0x09)
}
