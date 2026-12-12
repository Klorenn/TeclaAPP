import Testing
@testable import TeclaKit

private let f99Pro = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])
private let h108 = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x03, 0x7C])
private let unknown = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x00, 0x65])
private let listed: [ModelCode] = [
    ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x00, 0xCD]),  // F75
    ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x00, 0x8F]),  // F87
    ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x0B]),  // F87 Pro
    ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x03, 0xE3]),  // F87 Pro
    ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x00, 0xA4]),  // F99
    f99Pro,
]
private let block = (0..<128).map { UInt8(truncatingIfNeeded: $0 &* 3 &+ 1) }
private let palette = (0..<483).map { UInt8(truncatingIfNeeded: $0 &* 5 &+ 2) }

/// 520 bytes: 0x06, then `head`, then zeros.
private func frame(_ head: [UInt8]) -> [UInt8] {
    [0x06] + head + [UInt8](repeating: 0, count: 519 - head.count)
}

@Test func cableListsAreFixedLiterals() {
    #expect(CableSafetyGate.allowedCommands == [0x82, 0x87, 0x84, 0x8A, 0x04, 0x0A])
    #expect(CableSafetyGate.commandsWithoutIdentity == [0x82, 0x87])
    #expect(CableSafetyGate.writableModels == [.f75, .f87, .f87Pro, .f99, .f99Pro])
}

/// The six exact shapes pass for every listed model; identity and battery also without identity.
@Test func cableExactShapesPass() throws {
    let all: [CableRequest] = [.identity, .battery, .readLighting, .readPalette, .writeLighting(block), .writePalette(palette)]
    for code in listed {
        for request in all { try CableSafetyGate.check(request.bytes, identity: code) }
    }
    for code in [nil, h108, unknown] {
        try CableSafetyGate.check(CableRequest.identity.bytes, identity: code)
        try CableSafetyGate.check(CableRequest.battery.bytes, identity: code)
    }
    // Literal frames, independent of `CableRequest`.
    try CableSafetyGate.check(frame([0x82, 0x01, 0x00, 0x01, 0x00, 0x06, 0x00]), identity: nil)
    try CableSafetyGate.check(frame([0x87, 0x00, 0x00, 0x01, 0x00, 0x02, 0x00]), identity: nil)
    try CableSafetyGate.check(frame([0x84, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00]), identity: f99Pro)
    try CableSafetyGate.check(frame([0x8A, 0x00, 0x00, 0x01, 0x00, 0xE3, 0x01]), identity: f99Pro)
}

@Test func cableRefusedCommandsLiteral() {
    let refused: [UInt8] = [0x11, 0x08, 0x03, 0x05, 0x06, 0x86, 0x83, 0x85, 0x81, 0x88, 0x89, 0x8B, 0x8E, 0x91,
                            0x9D, 0x9E, 0x9F, 0xA0, 0xA1, 0xA2, 0x0B, 0x0C, 0x0D, 0x02, 0x07, 0x00, 0xFF]
    for command in refused {
        for head in [[command, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00], [command, 0x01, 0x00, 0x01, 0x00, 0x06, 0x00],
                     [command, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01]] {
            #expect(throws: CableSafetyError.cableCommandNotAllowed(command: command)) {
                try CableSafetyGate.check(frame(head), identity: f99Pro)
            }
        }
    }
}

/// Every command byte with each allowed header: only the six listed commands can pass.
@Test(arguments: Array(0...255).map(UInt8.init))
func cableEverythingElseRefused(command: UInt8) {
    let heads: [[UInt8]] = [[0x01, 0x00, 0x01, 0x00, 0x06, 0x00], [0x00, 0x00, 0x01, 0x00, 0x02, 0x00],
                            [0x00, 0x00, 0x01, 0x00, 0x80, 0x00], [0x00, 0x00, 0x01, 0x00, 0xE3, 0x01],
                            [0x00, 0x00, 0x00, 0x00, 0x00, 0x02]]
    let allowed: Set<UInt8> = [0x82, 0x87, 0x84, 0x8A, 0x04, 0x0A]
    for head in heads {
        var bytes = frame([command] + head)
        if command == 0x0A {
            bytes[514] = 0x5A
            bytes[515] = 0xA5
        }
        let passed = (try? CableSafetyGate.check(bytes, identity: f99Pro)) != nil
        if passed { #expect(allowed.contains(command), "0x\(String(command, radix: 16)) pasó") }
    }
    if !allowed.contains(command) {
        #expect(throws: CableSafetyError.cableCommandNotAllowed(command: command)) {
            try CableSafetyGate.check(frame([command] + heads[2]), identity: f99Pro)
        }
    }
}

@Test func cableWrongShapesRefused() {
    var cases: [[UInt8]] = [
        frame([0x82, 0x01, 0x00, 0x01, 0x00, 0x0A, 0x00]),  // the 10-byte identity variant
        frame([0x82, 0x00, 0x00, 0x01, 0x00, 0x06, 0x00]),
        frame([0x82, 0x01, 0x00, 0x01, 0x00, 0x06, 0x00, 0x01]),
        frame([0x87, 0x00, 0x00, 0x01, 0x00, 0x03, 0x00]),
        frame([0x84, 0x00, 0x00, 0x01, 0x00, 0x81, 0x00]),
        frame([0x84, 0x01, 0x00, 0x01, 0x00, 0x80, 0x00]),
        frame([0x84, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00, 0x01]),
        frame([0x8A, 0x00, 0x00, 0x01, 0x00, 0xE3, 0x00]),
        frame([0x04, 0x00, 0x00, 0x00, 0x00, 0x80, 0x00]),
        frame([0x0A, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02]),  // the dead `e3t` variant (total 1)
        frame([0x0A, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02]),  // no 5A A5
    ]
    var lighting = CableRequest.writeLighting(block).bytes
    lighting[136] = 1  // past the 128-byte block
    cases.append(lighting)
    let goodPalette = CableRequest.writePalette(palette).bytes
    for (index, value) in [(491, UInt8(1)), (513, 1), (516, 1), (519, 1), (514, 0xA5), (515, 0x5A)] {
        var bytes = goodPalette
        bytes[index] = value
        cases.append(bytes)
    }
    for bytes in cases {
        #expect(throws: CableSafetyError.frameShapeNotAllowed(command: bytes[1])) {
            try CableSafetyGate.check(bytes, identity: f99Pro)
        }
    }
}

@Test func cableMalformedFrames() {
    let good = CableRequest.identity.bytes
    var wrongID = good
    wrongID[0] = 0x13
    for bytes in [[], Array(good.prefix(519)), good + [0], wrongID, Array(good.dropFirst()) + [0]] {
        #expect(throws: CableSafetyError.malformedFrame) { try CableSafetyGate.check(bytes, identity: f99Pro) }
        #expect(throws: CableSafetyError.malformedFrame) { try CableSafetyGate.checkShape(bytes) }
    }
}

/// Lighting reads and both writes need the cable identity of a model with the HUB effect list.
@Test func cableWritesNeedListedIdentity() {
    for request in [CableRequest.readLighting, .readPalette, .writeLighting(block), .writePalette(palette)] {
        for code in [nil, h108, unknown] {
            #expect(throws: CableSafetyError.modelNotAllowed(command: request.command)) {
                try CableSafetyGate.check(request.bytes, identity: code)
            }
        }
    }
}
