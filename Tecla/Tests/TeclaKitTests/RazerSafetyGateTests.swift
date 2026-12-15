import Testing
@testable import TeclaKit

private let advanced = BladeCatalog.model(productID: 0x0253)!
private let pro17 = BladeCatalog.model(productID: 0x0256)!
private let base = BladeCatalog.model(productID: 0x0255)!
private let book = BladeCatalog.model(productID: 0x026A)!
private let red = KeyColor(r: 0xFF, g: 0, b: 0)

/// A request built by hand, byte by byte, independent of `RazerReport` and `BladeCommand`:
/// 91 bytes, the header of the spec, the data, then the right checksum (XOR of 90-byte offsets
/// 2…87, wire 3…88).
private func literal(_ commandClass: UInt8, _ commandID: UInt8, size: UInt8, _ data: [UInt8]) -> [UInt8] {
    var wire = [UInt8](repeating: 0, count: 91)
    wire[2] = 0xFF
    wire[6] = size
    wire[7] = commandClass
    wire[8] = commandID
    for (offset, byte) in data.enumerated() { wire[9 + offset] = byte }
    wire[89] = wire[3...88].reduce(0, ^)
    return wire
}

/// Recomputes the checksum after a hand edit.
private func fixed(_ wire: [UInt8]) -> [UInt8] {
    var copy = wire
    copy[89] = copy[3...88].reduce(0, ^)
    return copy
}

private let rowColors: [UInt8] = {
    var bytes: [UInt8] = [0, 0, 0]
    for column in UInt8(1)..<16 {
        bytes.append(column)
        bytes.append(column + 1)
        bytes.append(column + 2)
    }
    return bytes
}()

private func row(_ index: UInt8, last: UInt8 = 0x0F, first: UInt8 = 0x00, size: UInt8 = 0x34,
                 colors: [UInt8] = rowColors)
    -> [UInt8] {
    literal(0x03, 0x0B, size: size, [0xFF, index, first, last] + colors)
}

/// Every row of the spec's table, as bytes written by hand: (label, wire, needs a per-key model,
/// not for 0x0256).
private let table: [(String, [UInt8], perKeyOnly: Bool, notPro17: Bool)] = [
    ("firmware", literal(0x00, 0x81, size: 2, []), false, false),
    ("layout", literal(0x00, 0x86, size: 2, []), false, false),
    ("read brightness A", literal(0x0E, 0x84, size: 2, [0x01]), false, false),
    ("set brightness A", literal(0x0E, 0x04, size: 2, [0x01, 0xFF]), false, false),
    ("read brightness B", literal(0x03, 0x83, size: 3, [0x00, 0x05]), false, false),
    ("set brightness B", literal(0x03, 0x03, size: 3, [0x00, 0x05, 0x80]), false, false),
    ("off", literal(0x03, 0x0A, size: 1, [0x00]), false, false),
    ("static", literal(0x03, 0x0A, size: 4, [0x06, 0x12, 0x34, 0x56]), false, false),
    ("spectrum", literal(0x03, 0x0A, size: 1, [0x04]), false, false),
    ("breathing", literal(0x03, 0x0A, size: 8, [0x03, 0x01, 0x12, 0x34, 0x56]), false, true),
    ("breathing random", literal(0x03, 0x0A, size: 8, [0x03, 0x03]), false, true),
    ("wave 1", literal(0x03, 0x0A, size: 2, [0x01, 0x01]), true, false),
    ("wave 2", literal(0x03, 0x0A, size: 2, [0x01, 0x02]), true, false),
    ("reactive 1", literal(0x03, 0x0A, size: 5, [0x02, 0x01, 0x12, 0x34, 0x56]), false, false),
    ("reactive 3", literal(0x03, 0x0A, size: 5, [0x02, 0x03, 0x12, 0x34, 0x56]), false, false),
    ("row 0", row(0), true, false),
    ("row 5", row(5), true, false),
    ("show", literal(0x03, 0x0A, size: 2, [0x05, 0x00]), true, false),
]

@Test func allowedIsExactlyTheSpecsTable() {
    #expect(RazerSafetyGate.allowed == [0x0081, 0x0086, 0x0E84, 0x0E04, 0x0383, 0x0303, 0x030A, 0x030B])
}

@Test func everyRowOfTheTablePassesForTheModelsThatHaveIt() throws {
    for (label, wire, perKeyOnly, notPro17) in table {
        try RazerSafetyGate.check(wire, model: advanced)
        if !notPro17 { try RazerSafetyGate.check(wire, model: pro17) } else {
            #expect(throws: RazerSafetyError.modelNotAllowed(commandClass: wire[7], commandID: wire[8]), "\(label)") {
                try RazerSafetyGate.check(wire, model: pro17)
            }
        }
        for model in [base, book] + BladeCatalog.models.filter({ !$0.perKey }) {
            if perKeyOnly {
                #expect(throws: RazerSafetyError.modelNotAllowed(commandClass: wire[7], commandID: wire[8]), "\(label)") {
                    try RazerSafetyGate.check(wire, model: model)
                }
            } else {
                try RazerSafetyGate.check(wire, model: model)
            }
        }
    }
}

@Test func everyCommandTeclaBuildsPassesForAPerKeyModel() throws {
    let colors = (0..<16).map { KeyColor(r: UInt8($0), g: 2, b: 3) }
    var commands: [BladeCommand] = [.readFirmware, .readLayout, .off, .spectrum, .staticColor(red), .breathing(red),
                                    .breathingRandom, .wave(direction: 1), .wave(direction: 2), .show]
    for variant in [BrightnessVariant.blade, .led] {
        commands += [.readBrightness(variant), .setBrightness(variant, 0), .setBrightness(variant, 255)]
    }
    for speed: UInt8 in 1...3 { commands.append(.reactive(speed: speed, color: red)) }
    for index in 0..<6 { commands.append(.row(index, colors)) }
    for command in commands {
        try RazerSafetyGate.check(command.report.wire, model: advanced)
        // The builder and the gate agree: the bytes the builder writes are in the hand-written table.
        #expect(table.contains { $0.1[7] == command.report.wire[7] && $0.1[8] == command.report.wire[8] })
    }
}

// MARK: - What the gate rejects

@Test func theNeverListIsForbiddenWhateverTheRest() {
    for commandClass: UInt8 in [0x0D, 0x07, 0x02, 0x0F] {
        for commandID: UInt8 in [0x00, 0x01, 0x02, 0x04, 0x06, 0x07, 0x12, 0x15, 0x80, 0x82, 0x87, 0x92, 0xFF] {
            for size: UInt8 in [0, 1, 3, 4, 0x34] {
                let wire = literal(commandClass, commandID, size: size, [0x00, 0x01, 0x02])
                #expect(throws: RazerSafetyError.forbidden(commandClass: commandClass, commandID: commandID)) {
                    try RazerSafetyGate.check(wire, model: advanced)
                }
            }
        }
    }
    // Also with a bad checksum or padding: forbidden wins.
    var wire = literal(0x0D, 0x01, size: 3, [0x00, 0x01, 0x20])
    wire[89] ^= 0xFF
    #expect(throws: RazerSafetyError.forbidden(commandClass: 0x0D, commandID: 0x01)) { try RazerSafetyGate.check(wire, model: advanced) }
}

@Test func deviceModeAndLogoAreForbidden() {
    let cases: [[UInt8]] = [
        literal(0x00, 0x04, size: 2, [0x03, 0x00]),
        literal(0x00, 0x04, size: 2, [0x00, 0x00]),
        literal(0x00, 0x04, size: 2, [0x02, 0x00]),
        literal(0x03, 0x00, size: 3, [0x01, 0x04, 0x01]),
        literal(0x03, 0x00, size: 3, [0x01, 0x04, 0x00]),
        literal(0x03, 0x02, size: 3, [0x01, 0x04, 0x02]),
    ]
    for wire in cases {
        #expect(throws: RazerSafetyError.forbidden(commandClass: wire[7], commandID: wire[8])) {
            try RazerSafetyGate.check(wire, model: advanced)
        }
    }
}

@Test func commandsNotInTheTableAreNotAllowed() {
    // Reads that are harmless but not listed, and the logo reads.
    for (commandClass, commandID) in [(0x00, 0x82), (0x00, 0x84), (0x00, 0x05), (0x03, 0x80), (0x03, 0x8A), (0x03, 0x0C),
                                      (0x0E, 0x05), (0x0E, 0x85), (0x03, 0x04), (0x0D, 0x82)] as [(UInt8, UInt8)] {
        let wire = literal(commandClass, commandID, size: 2, [0x01])
        #expect(throws: RazerSafetyError.self) { try RazerSafetyGate.check(wire, model: advanced) }
    }
}

/// Everything below is one edit away from a shape of the table.
@Test func showWithStorageIsRejected() {
    #expect(throws: RazerSafetyError.shapeNotAllowed(commandClass: 0x03, commandID: 0x0A)) {
        try RazerSafetyGate.check(literal(0x03, 0x0A, size: 2, [0x05, 0x01]), model: advanced)
    }
    for arg1 in 2...255 {
        #expect(throws: RazerSafetyError.self) {
            try RazerSafetyGate.check(literal(0x03, 0x0A, size: 2, [0x05, UInt8(arg1)]), model: advanced)
        }
    }
}

@Test func rowsOutsideTheShapeAreRejected() {
    let shape = RazerSafetyError.shapeNotAllowed(commandClass: 0x03, commandID: 0x0B)
    #expect(throws: shape) { try RazerSafetyGate.check(row(6), model: advanced) }
    #expect(throws: shape) { try RazerSafetyGate.check(row(0xFF), model: advanced) }
    #expect(throws: shape) { try RazerSafetyGate.check(row(0, last: 0x10), model: advanced) }
    #expect(throws: shape) { try RazerSafetyGate.check(row(0, last: 0x0E), model: advanced) }
    #expect(throws: shape) { try RazerSafetyGate.check(row(0, first: 0x01), model: advanced) }
    #expect(throws: shape) { try RazerSafetyGate.check(row(0, size: 0x46), model: advanced) }
    #expect(throws: shape) { try RazerSafetyGate.check(row(0, size: 0x31), model: advanced) }
    // Column 0 must be black.
    var lit = row(2)
    lit[13] = 0x01
    #expect(throws: shape) { try RazerSafetyGate.check(fixed(lit), model: advanced) }
    lit = row(2)
    lit[15] = 0x01
    #expect(throws: shape) { try RazerSafetyGate.check(fixed(lit), model: advanced) }
    // Not the frame id of the spec.
    var frame = row(2)
    frame[9] = 0x00
    #expect(throws: shape) { try RazerSafetyGate.check(fixed(frame), model: advanced) }
    for index in 0..<6 { try? RazerSafetyGate.check(row(UInt8(index)), model: advanced) }
}

@Test func reactiveSpeedsOutsideOneToThreeAreRejected() {
    for speed: UInt8 in [0x00, 0x04, 0x05, 0xFF] {
        #expect(throws: RazerSafetyError.shapeNotAllowed(commandClass: 0x03, commandID: 0x0A)) {
            try RazerSafetyGate.check(literal(0x03, 0x0A, size: 5, [0x02, speed, 1, 2, 3]), model: advanced)
        }
    }
}

@Test func waveDirectionsOutsideOneAndTwoAreRejected() {
    for direction: UInt8 in [0x00, 0x03, 0x04, 0xFF] {
        #expect(throws: RazerSafetyError.shapeNotAllowed(commandClass: 0x03, commandID: 0x0A)) {
            try RazerSafetyGate.check(literal(0x03, 0x0A, size: 2, [0x01, direction]), model: advanced)
        }
    }
}

@Test func otherEffectShapesAreRejected() {
    let shape = RazerSafetyError.shapeNotAllowed(commandClass: 0x03, commandID: 0x0A)
    let bad: [[UInt8]] = [
        literal(0x03, 0x0A, size: 1, [0x19]),                          // starlight
        literal(0x03, 0x0A, size: 1, [0x01]),
        literal(0x03, 0x0A, size: 1, [0x06]),
        literal(0x03, 0x0A, size: 0, []),
        literal(0x03, 0x0A, size: 3, [0x06, 1, 2]),                    // static with a short size
        literal(0x03, 0x0A, size: 4, [0x05, 1, 2, 3]),
        literal(0x03, 0x0A, size: 8, [0x03, 0x02, 1, 2, 3, 4, 5, 6]),  // dual breathing
        literal(0x03, 0x0A, size: 8, [0x03, 0x00]),
        literal(0x03, 0x0A, size: 8, [0x03, 0x03, 1]),                 // random with colour bytes
        literal(0x03, 0x0A, size: 8, [0x03, 0x01, 1, 2, 3, 4]),        // single with a second colour
        literal(0x03, 0x0A, size: 5, [0x03, 0x01, 1, 2, 3]),
        literal(0x03, 0x0A, size: 2, [0x02, 0x01]),
        literal(0x03, 0x0A, size: 6, [0x02, 0x01, 1, 2, 3, 4]),
        literal(0x03, 0x0A, size: 0x50, [0x06, 1, 2, 3]),
    ]
    for wire in bad { #expect(throws: shape) { try RazerSafetyGate.check(wire, model: advanced) } }
}

@Test func brightnessShapesAreExact() {
    let bad: [[UInt8]] = [
        literal(0x0E, 0x04, size: 2, [0x00, 0x80]),
        literal(0x0E, 0x04, size: 2, [0x02, 0x80]),
        literal(0x0E, 0x04, size: 3, [0x01, 0x80]),
        literal(0x0E, 0x04, size: 1, [0x01]),
        literal(0x0E, 0x84, size: 2, [0x00]),
        literal(0x0E, 0x84, size: 2, [0x01, 0x01]),
        literal(0x03, 0x03, size: 3, [0x01, 0x05, 0x80]),   // flash storage
        literal(0x03, 0x03, size: 3, [0x00, 0x04, 0x80]),   // the logo LED
        literal(0x03, 0x03, size: 3, [0x00, 0x00, 0x80]),
        literal(0x03, 0x03, size: 2, [0x00, 0x05]),
        literal(0x03, 0x83, size: 3, [0x01, 0x05]),
        literal(0x03, 0x83, size: 3, [0x00, 0x04]),
        literal(0x03, 0x83, size: 3, [0x00, 0x05, 0x01]),
        literal(0x00, 0x81, size: 2, [0x01]),
        literal(0x00, 0x81, size: 0, []),
        literal(0x00, 0x86, size: 0, []),
        literal(0x00, 0x86, size: 3, []),
    ]
    for wire in bad { #expect(throws: RazerSafetyError.self) { try RazerSafetyGate.check(wire, model: advanced) } }
}

@Test func aByteAfterTheDataIsRejected() {
    for (_, wire, _, _) in table {
        let size = Int(wire[6])
        for offset in [size, size + 1, 79] where offset < 80 {
            var dirty = wire
            dirty[9 + offset] = 0x01
            #expect(throws: RazerSafetyError.paddingNotZero) { try RazerSafetyGate.check(fixed(dirty), model: advanced) }
        }
    }
}

@Test func aWrongChecksumIsRejected() {
    for (_, wire, _, _) in table {
        var bad = wire
        bad[89] ^= 0x01
        #expect(throws: RazerSafetyError.checksumMismatch) { try RazerSafetyGate.check(bad, model: advanced) }
    }
}

@Test func theHeaderIsExact() {
    let base = literal(0x03, 0x0A, size: 4, [0x06, 1, 2, 3])
    var transaction = base
    transaction[2] = 0x3F
    #expect(throws: RazerSafetyError.headerNotAllowed) { try RazerSafetyGate.check(fixed(transaction), model: advanced) }
    for transactionID: UInt8 in [0x00, 0x1F, 0xFE] {
        var other = base
        other[2] = transactionID
        #expect(throws: RazerSafetyError.headerNotAllowed) { try RazerSafetyGate.check(fixed(other), model: advanced) }
    }
    for (index, value) in [(1, UInt8(0x02)), (1, 0x01), (3, 0x01), (4, 0x01), (5, 0x01)] {
        var other = base
        other[index] = value
        #expect(throws: RazerSafetyError.headerNotAllowed, "byte \(index)") { try RazerSafetyGate.check(fixed(other), model: advanced) }
    }
    var first = base
    first[0] = 0x01
    #expect(throws: RazerSafetyError.wrongLength) { try RazerSafetyGate.check(fixed(first), model: advanced) }
    var last = base
    last[90] = 0x01
    #expect(throws: RazerSafetyError.paddingNotZero) { try RazerSafetyGate.check(last, model: advanced) }
}

@Test func onlyNinetyOneBytesPass() {
    let wire = literal(0x03, 0x0A, size: 4, [0x06, 1, 2, 3])
    #expect(throws: RazerSafetyError.wrongLength) { try RazerSafetyGate.check(Array(wire.dropLast()), model: advanced) }
    #expect(throws: RazerSafetyError.wrongLength) { try RazerSafetyGate.check(wire + [0], model: advanced) }
    #expect(throws: RazerSafetyError.wrongLength) { try RazerSafetyGate.check([], model: advanced) }
    // The 90 bytes without the report id.
    #expect(throws: RazerSafetyError.wrongLength) { try RazerSafetyGate.check(Array(wire.dropFirst()), model: advanced) }
}

// MARK: - Models

@Test func singleZoneModelsHaveNoWaveRowsOrShow() {
    for model in BladeCatalog.models where !model.perKey {
        for (_, wire, perKeyOnly, _) in table where perKeyOnly {
            #expect(throws: RazerSafetyError.modelNotAllowed(commandClass: wire[7], commandID: wire[8])) {
                try RazerSafetyGate.check(wire, model: model)
            }
        }
    }
}

@Test func breathingIsRejectedForThe0256() {
    for wire in [literal(0x03, 0x0A, size: 8, [0x03, 0x01, 1, 2, 3]), literal(0x03, 0x0A, size: 8, [0x03, 0x03])] {
        #expect(throws: RazerSafetyError.modelNotAllowed(commandClass: 0x03, commandID: 0x0A)) {
            try RazerSafetyGate.check(wire, model: pro17)
        }
        for model in BladeCatalog.models where model.productID != 0x0256 {
            #expect(throws: Never.self) { try RazerSafetyGate.check(wire, model: model) }
        }
    }
}

/// Every (class, command, size) with no data: only a row of the table passes, and with zero data
/// only the shapes whose data may be zero.
@Test func noOtherClassAndCommandPasses() {
    var passing = Set<UInt16>()
    for commandClass in 0...255 {
        for commandID in 0...255 {
            for size: UInt8 in [0x01, 0x02, 0x03, 0x34] {
                let wire = literal(UInt8(commandClass), UInt8(commandID), size: size, [])
                if (try? RazerSafetyGate.check(wire, model: advanced)) != nil {
                    passing.insert(UInt16(commandClass) << 8 | UInt16(commandID))
                }
            }
        }
    }
    // All-zero data: off (03 0A, 1), the reads (00 81, 00 86 with size 2), read A needs `01`: no.
    #expect(passing == [0x030A, 0x0081, 0x0086])
}

/// 03 0A over its first two data bytes and every size: exactly the shapes of the table.
@Test func effectShapesAreExactlyTheTables() {
    func passing(_ model: BladeModel) -> Set<[UInt8]> {
        var result = Set<[UInt8]>()
        for size: UInt8 in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9] {
            for arg0 in 0...255 {
                for arg1 in 0...255 {
                    let wire = literal(0x03, 0x0A, size: size, [UInt8(arg0), UInt8(arg1)])
                    if (try? RazerSafetyGate.check(wire, model: model)) != nil { result.insert([size, UInt8(arg0), UInt8(arg1)]) }
                }
            }
        }
        return result
    }
    // With zero colour bytes: off, spectrum, static (the first colour byte is arg1 of size 4),
    // breathing (single: arg1 == 1; random: arg1 == 3), wave, reactive (speed is arg1), show.
    var perKey: Set<[UInt8]> = [[1, 0, 0], [1, 4, 0], [4, 6, 0], [4, 6, 1], [8, 3, 1], [8, 3, 3], [2, 1, 1], [2, 1, 2], [2, 5, 0]]
    // Static with arg1 as red, 0…255.
    for red in 0...255 { perKey.insert([4, 6, UInt8(red)]) }
    perKey.formUnion([[5, 2, 1], [5, 2, 2], [5, 2, 3]])
    #expect(passing(advanced) == perKey)
    #expect(passing(pro17) == perKey.subtracting([[8, 3, 1], [8, 3, 3]]))
    let single = perKey.subtracting([[2, 1, 1], [2, 1, 2], [2, 5, 0]])
    #expect(passing(base) == single)
    #expect(passing(book) == single)
}
