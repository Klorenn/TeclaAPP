import Testing
@testable import TeclaKit

private let advanced = BladeCatalog.model(productID: 0x0253)!
private let pro17 = BladeCatalog.model(productID: 0x0256)!
private let base = BladeCatalog.model(productID: 0x0255)!
private let red = KeyColor(r: 0xFF, g: 0, b: 0)

/// The 91 bytes of a request written by hand: class, command, size, data, then the checksum.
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

// MARK: - Percent and byte

@Test func percentAndByteRoundTrip() {
    for percent in 0...100 {
        #expect(BladeLighting.percent(forByte: BladeLighting.byte(forPercent: percent)) == percent, "\(percent)")
    }
    #expect(BladeLighting.byte(forPercent: 0) == 0)
    #expect(BladeLighting.byte(forPercent: 100) == 255)
    #expect(BladeLighting.byte(forPercent: 50) == 128)
    #expect(BladeLighting.percent(forByte: 255) == 100)
    #expect(BladeLighting.percent(forByte: 0) == 0)
    #expect(BladeLighting.byte(forPercent: -5) == 0)
    #expect(BladeLighting.byte(forPercent: 400) == 255)
    #expect(BladeLighting.rows == 6 && BladeLighting.columns == 16)
    #expect(BladeLighting.maxBrightness == 100 && BladeLighting.maxSpeed == 2)
}

@Test func lightingFlagsFollowTheEffect() {
    func lighting(_ effect: BladeEffect, random: Bool = false) -> BladeLighting {
        BladeLighting(effect: effect, random: random)
    }
    for effect in BladeEffect.allCases {
        #expect(lighting(effect).usesSpeed == (effect == .reactive), "\(effect)")
        #expect(lighting(effect).showsRandom == (effect == .breathing), "\(effect)")
        let colour = effect == .staticColor || effect == .breathing || effect == .reactive
        #expect(lighting(effect).showsColor == colour, "\(effect)")
    }
    #expect(lighting(.breathing, random: true).showsColor == false)
    #expect(lighting(.staticColor, random: true).showsColor)
}

@Test func lightingDefaultsAreAnEmptyBoard() {
    let lighting = BladeLighting()
    #expect(lighting.perKey.count == 96)
    #expect(lighting.perKey.allSatisfy { $0 == .black })
    #expect((0...BladeLighting.maxSpeed).contains(lighting.speed))
    #expect((0...BladeLighting.maxBrightness).contains(lighting.brightness))
}

// MARK: - The bytes of each command (spec's table, written by hand)

@Test func effectCommandsAreTheSpecsRows() throws {
    #expect(BladeCommand.off.report.wire == literal(0x03, 0x0A, size: 0x01, [0x00]))
    #expect(BladeCommand.staticColor(KeyColor(r: 1, g: 2, b: 3)).report.wire == literal(0x03, 0x0A, size: 0x04, [0x06, 1, 2, 3]))
    #expect(BladeCommand.spectrum.report.wire == literal(0x03, 0x0A, size: 0x01, [0x04]))
    #expect(BladeCommand.breathing(KeyColor(r: 9, g: 8, b: 7)).report.wire == literal(0x03, 0x0A, size: 0x08, [0x03, 0x01, 9, 8, 7]))
    #expect(BladeCommand.breathingRandom.report.wire == literal(0x03, 0x0A, size: 0x08, [0x03, 0x03]))
    #expect(BladeCommand.wave(direction: 1).report.wire == literal(0x03, 0x0A, size: 0x02, [0x01, 0x01]))
    #expect(BladeCommand.wave(direction: 2).report.wire == literal(0x03, 0x0A, size: 0x02, [0x01, 0x02]))
    for speed: UInt8 in 1...3 {
        #expect(BladeCommand.reactive(speed: speed, color: red).report.wire == literal(0x03, 0x0A, size: 0x05, [0x02, speed, 0xFF, 0, 0]))
    }
    #expect(BladeCommand.show.report.wire == literal(0x03, 0x0A, size: 0x02, [0x05, 0x00]))
}

@Test func brightnessAndReadCommandsAreTheSpecsRows() {
    #expect(BladeCommand.readFirmware.report.wire == literal(0x00, 0x81, size: 0x02, []))
    #expect(BladeCommand.readLayout.report.wire == literal(0x00, 0x86, size: 0x02, []))
    #expect(BladeCommand.readBrightness(.blade).report.wire == literal(0x0E, 0x84, size: 0x02, [0x01]))
    #expect(BladeCommand.setBrightness(.blade, 0xC8).report.wire == literal(0x0E, 0x04, size: 0x02, [0x01, 0xC8]))
    #expect(BladeCommand.readBrightness(.led).report.wire == literal(0x03, 0x83, size: 0x03, [0x00, 0x05]))
    #expect(BladeCommand.setBrightness(.led, 0x40).report.wire == literal(0x03, 0x03, size: 0x03, [0x00, 0x05, 0x40]))
}

@Test func rowCommandIsTheFullRowWithColumnZeroBlack() {
    let colors = (UInt8(0)..<16).map { KeyColor(r: $0 + 1, g: $0 + 17, b: $0 + 33) }
    let wire = BladeCommand.row(3, colors).report.wire
    var data: [UInt8] = [0xFF, 3, 0x00, 0x0F, 0, 0, 0]  // column 0: black, whatever was given
    for color in colors.dropFirst() { data += [color.r, color.g, color.b] }
    #expect(wire == literal(0x03, 0x0B, size: 0x34, data))
    #expect(wire[6] == 0x34)
    #expect(wire[9...12] == [0xFF, 3, 0x00, 0x0F])
    #expect(Array(wire[13..<16]) == [0, 0, 0])
    #expect(Array(wire[16..<19]) == [2, 18, 34])
    #expect(wire[9 + 52..<89].allSatisfy { $0 == 0 })
}

// MARK: - From a lighting value to commands

private func wires(_ lighting: BladeLighting, _ model: BladeModel = advanced) throws -> [[UInt8]] {
    try BladeCommand.effectCommands(for: lighting, model: model).map(\.report.wire)
}

@Test func eachEffectBecomesItsCommands() throws {
    let colour = KeyColor(r: 10, g: 20, b: 30)
    #expect(try wires(BladeLighting(effect: .off)) == [literal(0x03, 0x0A, size: 1, [0])])
    #expect(try wires(BladeLighting(effect: .staticColor, color: colour)) == [literal(0x03, 0x0A, size: 4, [6, 10, 20, 30])])
    #expect(try wires(BladeLighting(effect: .breathing, color: colour)) == [literal(0x03, 0x0A, size: 8, [3, 1, 10, 20, 30])])
    #expect(try wires(BladeLighting(effect: .breathing, color: colour, random: true)) == [literal(0x03, 0x0A, size: 8, [3, 3])])
    #expect(try wires(BladeLighting(effect: .spectrum)) == [literal(0x03, 0x0A, size: 1, [4])])
    #expect(try wires(BladeLighting(effect: .waveRight)) == [literal(0x03, 0x0A, size: 2, [1, 1])])
    #expect(try wires(BladeLighting(effect: .waveLeft)) == [literal(0x03, 0x0A, size: 2, [1, 2])])
    // The brightness is the writer's: never in this list.
    #expect(try wires(BladeLighting(effect: .staticColor, brightness: 37)).count == 1)
}

@Test func reactiveSpeedIsThreeMinusTheSlider() throws {
    for (speed, byte) in [(0, 3), (1, 2), (2, 1)] as [(Int, UInt8)] {
        #expect(try wires(BladeLighting(effect: .reactive, speed: speed, color: red))
                == [literal(0x03, 0x0A, size: 5, [2, byte, 0xFF, 0, 0])], "speed \(speed)")
    }
    #expect(throws: RazerSafetyError.valueOutOfRange) { try wires(BladeLighting(effect: .reactive, speed: 3, color: red)) }
    #expect(throws: RazerSafetyError.valueOutOfRange) { try wires(BladeLighting(effect: .reactive, speed: -1, color: red)) }
}

@Test func customIsSixRowsThenShow() throws {
    var perKey = (0..<96).map { KeyColor(r: UInt8($0 + 1), g: UInt8(255 - $0), b: 7) }
    perKey[87] = KeyColor(r: 0xAA, g: 0xBB, b: 0xCC)
    let result = try wires(BladeLighting(effect: .custom, perKey: perKey))
    #expect(result.count == 7)
    for row in 0..<6 {
        let wire = result[row]
        #expect(Array(wire[7...8]) == [0x03, 0x0B])
        #expect(wire[6] == 0x34)
        #expect(Array(wire[9...12]) == [0xFF, UInt8(row), 0x00, 0x0F])
        #expect(Array(wire[13..<16]) == [0, 0, 0], "column 0 of row \(row) is black")
        for column in 1..<16 {
            var expected = perKey[row * 16 + column]
            if row * 16 + column == 86 || row * 16 + column == 88 { expected = perKey[87] }
            let at = 13 + column * 3
            #expect(Array(wire[at..<at + 3]) == [expected.r, expected.g, expected.b], "cell \(row * 16 + column)")
        }
    }
    #expect(result[6] == literal(0x03, 0x0A, size: 2, [5, 0]))
    // Cells 86 and 88 carry the colour of 87.
    #expect(Array(result[5][13 + 6 * 3..<13 + 6 * 3 + 3]) == [0xAA, 0xBB, 0xCC])
    #expect(Array(result[5][13 + 8 * 3..<13 + 8 * 3 + 3]) == [0xAA, 0xBB, 0xCC])
    #expect(Array(result[5][13 + 7 * 3..<13 + 7 * 3 + 3]) == [0xAA, 0xBB, 0xCC])
}

@Test func customNeedsExactly96Colours() {
    #expect(throws: RazerSafetyError.valueOutOfRange) {
        try BladeCommand.effectCommands(for: BladeLighting(effect: .custom, perKey: [.black]), model: advanced)
    }
}

@Test func anEffectTheModelLacksThrowsInsteadOfBeingReplaced() {
    for effect in [BladeEffect.waveRight, .waveLeft, .custom] {
        #expect(throws: RazerSafetyError.effectNotAvailable(effect)) {
            try BladeCommand.effectCommands(for: BladeLighting(effect: effect), model: base)
        }
    }
    #expect(throws: RazerSafetyError.effectNotAvailable(.breathing)) {
        try BladeCommand.effectCommands(for: BladeLighting(effect: .breathing), model: pro17)
    }
    // And whatever the model has is accepted.
    for model in BladeCatalog.models {
        for effect in model.effects {
            #expect(throws: Never.self) { try BladeCommand.effectCommands(for: BladeLighting(effect: effect), model: model) }
        }
    }
}

@Test func everyCommandOfALightingPassesTheGateOfItsModel() throws {
    for model in BladeCatalog.models {
        for effect in model.effects {
            for random in [false, true] {
                let lighting = BladeLighting(effect: effect, speed: 2, color: red, random: random,
                                             perKey: (0..<96).map { KeyColor(r: UInt8($0), g: 1, b: 2) })
                for command in try BladeCommand.effectCommands(for: lighting, model: model) {
                    try RazerSafetyGate.check(command.report.wire, model: model)
                }
            }
        }
    }
}

// MARK: - Reading replies

@Test func repliesAreReadFromTheirDataBytes() throws {
    func reply(_ commandClass: UInt8, _ commandID: UInt8, _ data: [UInt8]) throws -> RazerReport {
        var wire = literal(commandClass, commandID, size: UInt8(data.count), data)
        wire[1] = 0x02
        return try #require(RazerReport.parse(wire))
    }
    let firmware = BladeCommand.firmware(from: try reply(0x00, 0x81, [1, 9]))
    #expect(firmware.0 == 1 && firmware.1 == 9)
    #expect(BladeCommand.layoutID(from: try reply(0x00, 0x86, [6, 0x80])) == 6)
    // Variant A: second data byte; variant B: third.
    #expect(BladeCommand.brightness(from: try reply(0x0E, 0x84, [0x01, 0xB3]), variant: .blade) == 0xB3)
    #expect(BladeCommand.brightness(from: try reply(0x03, 0x83, [0x00, 0x05, 0x7F]), variant: .led) == 0x7F)
}
