import Foundation
import Testing
@testable import TeclaKit

/// The F99 Pro's lighting block, read over the 2.4G receiver (docs/datos-reales/f99pro-receptor-lighting.bin).
let realF99ProBlock = bytes(fromHex: """
    000303020000040407000d200100010000000100020100ff0200010101000301000000000000000000000000000000000000\
    000000000000ffff09370937093709370937093709370937093709370937093709370937093709370937093709370937\
    074707470744074407440744074407440744040904040404040404045aa5
    """)

/// The same keyboard's palettes over the receiver: 23 groups of 7 RGB slots, then a 7-byte trailer.
let realF99ProReceiverPalettes: [UInt8] = {
    let group: [UInt8] = [0xFF, 0x00, 0x00, 0x00, 0xFF, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0x00,
                          0xFF, 0x00, 0xFF, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]
    return Array(repeating: group, count: 23).flatMap { $0 } + [0x03, 0x00, 0x00, 0x00, 0x01, 0x58, 0x01]
}()

func bytes(fromHex hex: String) -> [UInt8] {
    let digits = Array(hex.filter(\.isHexDigit))
    return stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...$0 + 1]), radix: 16)! }
}

/// 128 zeros with `FF FF` at `marker`…`marker+1` and, for mode `mode`, `entry` at its two bytes.
func syntheticBlock(marker: Int = 56, second: Int? = nil, mode: Int = 5, entry: (UInt8, UInt8) = (7, 0x37)) -> [UInt8] {
    var block = [UInt8](repeating: 0, count: 128)
    block[marker] = 0xFF
    block[marker + 1] = 0xFF
    if let second {
        block[second] = 0xFF
        block[second + 1] = 0xF0
    }
    block[9] = UInt8(mode >> 8)
    block[10] = UInt8(mode & 0xFF)
    let c = marker + 2
    if c + 2 * mode - 1 < 128, mode > 0 {
        block[c + 2 * mode - 2] = entry.0
        block[c + 2 * mode - 1] = entry.1
    }
    for i in 0..<9 { block[i] = UInt8(i + 1) }  // other settings that must survive
    block[24] = 0x0F
    block[126] = 0x5A
    block[127] = 0xA5
    return block
}

@Test func realBlockFromTheKeyboard() throws {
    let block = realF99ProBlock
    #expect(block.count == 128)
    #expect(try Data(contentsOf: realBlockFile()) == Data(block))
    #expect(LightingSettings.marker(in: block) == 58)
    let settings = try #require(LightingSettings.parse(block))
    #expect(settings == LightingSettings(mode: 13, brightness: 9, speed: 3, multicolor: true))
    #expect(LightingSettings.colorSlot(in: block) == 7)
    let summary = try #require(LightingSummary.parse(block))
    #expect(summary.effect == 13)
    #expect(summary.effectName == "Onda brillante")
    #expect(summary.brightness == 9)
    #expect(summary.speed == 3)
    #expect(summary.multicolor)
    #expect(summary.color == nil)
}

/// `effectName` goes into a backup's `settings.json`: Spanish whatever the language; the name
/// shown comes from `name(for:)`.
@Test func effectNameIsStoredInSpanish() throws {
    let summary = try #require(Localization.withLanguage(.ja) { LightingSummary.parse(realF99ProBlock) })
    #expect(summary.effectName == "Onda brillante")
    #expect(Localization.withLanguage(.ja) { LightingSummary.name(for: summary.effect) } == "シャイニングウェーブ")
}

/// PCH §5.4: the first `FF FF` or `FF F0`; the table starts two bytes later.
@Test func markerIsSearchedNotFixed() {
    #expect(LightingSettings.marker(in: syntheticBlock(marker: 56)) == 58)
    var only80 = [UInt8](repeating: 0, count: 128)
    only80[80] = 0xFF
    only80[81] = 0xF0
    #expect(LightingSettings.marker(in: only80) == 82)
    #expect(LightingSettings.marker(in: syntheticBlock(marker: 56, second: 80)) == 58)
    var lone = [UInt8](repeating: 0, count: 128)
    lone[40] = 0xFF
    lone[41] = 0x0F
    lone[127] = 0xFF
    #expect(LightingSettings.marker(in: lone) == nil)
    #expect(LightingSettings.marker(in: []) == nil)
}

/// Byte 23 is always 0xFF and byte 24 is the sleep time: with a sleep time of 0xFF or 0xF0 the
/// pair 23–24 looks like the marker. The search starts at byte 25.
@Test func markerSearchStartsAfterTheSleepTime() throws {
    for sleep: UInt8 in [0xFF, 0xF0] {
        var block = realF99ProBlock
        #expect(block[23] == 0xFF)
        block[24] = sleep
        #expect(LightingSettings.marker(in: block) == 58, "byte 24 = \(sleep)")
        let settings = try #require(LightingSettings.parse(block))
        #expect(settings == LightingSettings(mode: 13, brightness: 9, speed: 3, multicolor: true))
        // A write keeps byte 24 and goes to the entry after the real marker.
        let written = try LightingSettings(mode: 1, brightness: 5, speed: 0, multicolor: false).applied(to: block)
        #expect(written[24] == sleep && written[58] == 5 && written[59] == 0x00)
    }
    // A pair that starts at 24 or before never counts; one at 25 does.
    var early = [UInt8](repeating: 0, count: 128)
    early[0] = 0xFF
    early[1] = 0xFF
    early[24] = 0xFF
    early[25] = 0xF0
    #expect(LightingSettings.marker(in: early) == nil)
    early[25] = 0xFF  // 24–25 is FF FF too, and still does not count
    #expect(LightingSettings.marker(in: early) == nil)
    early[26] = 0xF0  // 25–26 is FF F0
    #expect(LightingSettings.marker(in: early) == 27)
}

@Test func parseSyntheticBlocks() throws {
    let five = try #require(LightingSettings.parse(syntheticBlock(mode: 5, entry: (7, 0x37))))
    #expect(five == LightingSettings(mode: 5, brightness: 7, speed: 3, multicolor: true))
    let single = try #require(LightingSettings.parse(syntheticBlock(mode: 2, entry: (4, 0x23))))
    #expect(single == LightingSettings(mode: 2, brightness: 4, speed: 2, multicolor: false))
    #expect(LightingSettings.colorSlot(in: syntheticBlock(mode: 2, entry: (4, 0x23))) == 3)
    // Found by the marker, wherever it is.
    let moved = try #require(LightingSettings.parse(syntheticBlock(marker: 80, mode: 3, entry: (2, 0x40))))
    #expect(moved == LightingSettings(mode: 3, brightness: 2, speed: 4, multicolor: false))
    // Modes without levels (PCH §5.5): brightness, speed and multicolour read as 0.
    for mode in [0, 19, 275, 277] {
        let settings = try #require(LightingSettings.parse(syntheticBlock(mode: mode, entry: (9, 0x47))))
        #expect(settings == LightingSettings(mode: mode, brightness: 0, speed: 0, multicolor: false), "modo \(mode)")
        #expect(LightingSettings.colorSlot(in: syntheticBlock(mode: mode)) == nil)
    }
    // Read as stored, whatever the value: display clamps.
    let wild = try #require(LightingSettings.parse(syntheticBlock(mode: 4, entry: (0x30, 0xF2))))
    #expect(wild == LightingSettings(mode: 4, brightness: 0x30, speed: 15, multicolor: false))
}

@Test func parseRefusesBadBlocks() {
    var noMarker = syntheticBlock()
    noMarker[56] = 0
    #expect(LightingSettings.parse(noMarker) == nil)
    #expect(LightingSettings.parse(Array(syntheticBlock().prefix(127))) == nil)
    #expect(LightingSettings.parse(syntheticBlock() + [0]) == nil)
    // The mode's entry would be past the block or on its `5A A5` tail (126–127): with c = 58,
    // mode 34 (124–125) is the last that fits.
    #expect(LightingSettings.parse(syntheticBlock(mode: 36)) == nil)
    #expect(LightingSettings.parse(syntheticBlock(mode: 35, entry: (1, 0x10))) == nil)
    #expect(LightingSettings.parse(syntheticBlock(mode: 34, entry: (1, 0x10))) != nil)
    #expect(LightingSettings.parse(syntheticBlock(mode: 0x0105)) == nil)
}

@Test func summaryClampsForDisplay() throws {
    let wild = try #require(LightingSummary.parse(syntheticBlock(mode: 4, entry: (0x30, 0xF2))))
    #expect(wild.brightness == 9)
    #expect(wild.speed == 4)
    #expect(!wild.multicolor)
    // No 5A A5 needed any more.
    var plain = syntheticBlock(mode: 1, entry: (6, 0x20))
    plain[126] = 0
    plain[127] = 0
    let summary = try #require(LightingSummary.parse(plain))
    #expect(summary.effect == 1 && summary.effectName == "Estático" && summary.brightness == 6 && summary.speed == 2)
}

/// Over the receiver, a single colour is slot `nibble` of the mode's group in the palettes.
@Test func storedColourIsTheSlotOfTheGroup() throws {
    let palettes = realF99ProReceiverPalettes
    #expect(palettes.count == 490)
    #expect(try Data(contentsOf: realBlockFile().deletingLastPathComponent()
        .appendingPathComponent("f99pro-receptor-palettes.bin")) == Data(palettes))
    let slots: [KeyColor] = [KeyColor(r: 255, g: 0, b: 0), KeyColor(r: 0, g: 255, b: 0), KeyColor(r: 0, g: 0, b: 255),
                             KeyColor(r: 255, g: 255, b: 0), KeyColor(r: 255, g: 0, b: 255),
                             KeyColor(r: 0, g: 255, b: 255), KeyColor(r: 255, g: 255, b: 255)]
    for (slot, colour) in slots.enumerated() {
        let block = syntheticBlock(mode: 2, entry: (5, UInt8(0x20 | slot)))
        let summary = try #require(LightingSummary.parse(block, palette: palettes))
        #expect(summary.color == colour, "ranura \(slot)")
        #expect(!summary.multicolor)
    }
    var custom = palettes
    custom.replaceSubrange(21 * 5..<21 * 5 + 3, with: [0x12, 0x34, 0x56])
    let five = try #require(LightingSummary.parse(syntheticBlock(mode: 5, entry: (5, 0x20)), palette: custom))
    #expect(five.color == KeyColor(r: 0x12, g: 0x34, b: 0x56))
    #expect(LightingSettings.storedColor(in: custom, mode: 22, slot: 6) == KeyColor(r: 255, g: 255, b: 255))
    #expect(LightingSettings.storedColor(in: custom, mode: 23, slot: 0) == nil)  // past the 483 bytes
    #expect(LightingSettings.storedColor(in: custom, mode: 1, slot: 7) == nil)
    #expect(try #require(LightingSummary.parse(realF99ProBlock, palette: palettes)).color == nil)  // multicolour
}

/// The F99 Pro list (PCH §7.2), in menu order, then «Apagado»; one table for the view and the simulator.
@Test func f99ProEffectTable() {
    #expect(LightingSummary.knownEffects == [277, 1, 2, 3, 4, 5, 7, 8, 10, 11, 12, 13, 15, 16, 17, 0])
    let names = LightingSummary.knownEffects.map(LightingSummary.name(for:))
    #expect(names == ["Personalizado", "Estático", "Respiración", "Arcoíris de ensueño", "Disparo instantáneo",
                      "Lluvia", "Ondas al pulsar", "Cielo estrellado", "Corriente", "A la deriva",
                      "Sombra que sigue", "Onda brillante", "Molino giratorio", "Cascada de colores",
                      "Flor que se abre", "Apagado"])
    #expect(LightingSummary.name(for: 6) == "Efecto 6")
    #expect(LightingSummary.name(for: 32) == "Efecto 32")
    #expect(LightingSettings.maxBrightness == 9)
    #expect(LightingSettings.maxSpeed == 4)
    #expect(EffectSimulator.maxBrightness == LightingSettings.maxBrightness)
    #expect(EffectSimulator.maxSpeed == LightingSettings.maxSpeed)
    #expect(LightingSummary.colorHiddenEffects == [3, 15, 16, 17])
}

private func realBlockFile() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("docs/datos-reales/f99pro-receptor-lighting.bin")
}

// MARK: - Writing (PCH §6.2–6.3, §7.9.4)

@Test func realBlockRoundTrips() throws {
    let settings = try #require(LightingSettings.parse(realF99ProBlock))
    #expect(try settings.applied(to: realF99ProBlock) == realF99ProBlock)
}

@Test func applyChangesOnlyModeAndItsEntry() throws {
    let block = realF99ProBlock
    let settings = LightingSettings(mode: 1, brightness: 5, speed: 2, multicolor: false)
    let written = try settings.applied(to: block)
    var expected = block
    expected[9] = 0x00
    expected[10] = 0x01
    expected[58] = 0x05  // c + 2·1 − 2
    expected[59] = 0x20  // speed 2 << 4 | colour nibble 0 (single colour)
    #expect(written == expected)
    for index in 0..<128 where ![9, 10, 58, 59].contains(index) { #expect(written[index] == block[index], "byte \(index)") }
    // Back to effect 13 with its own values: only byte 10 moves; effect 1 keeps what was written.
    var back = written
    back[10] = 0x0D
    #expect(try LightingSettings(mode: 13, brightness: 9, speed: 3, multicolor: true).applied(to: written) == back)
    // 16-bit mode, big-endian; the table found by the marker wherever it is.
    let moved = syntheticBlock(marker: 80, mode: 2, entry: (1, 0x10))
    let three = try LightingSettings(mode: 3, brightness: 9, speed: 4, multicolor: true).applied(to: moved)
    #expect(three[86] == 9 && three[87] == 0x47 && three[10] == 3 && three[9] == 0)
    #expect(three.enumerated().allSatisfy { [9, 10, 86, 87].contains($0.offset) || $0.element == moved[$0.offset] })
}

/// Modes 0, 19, 275 and 277 only change bytes 9–10.
@Test func modesWithoutLevelsOnlyChangeTheMode() throws {
    for mode in [0, 19, 275, 277] {
        let written = try LightingSettings(mode: mode, brightness: 9, speed: 4, multicolor: true).applied(to: realF99ProBlock)
        #expect(written[9] == UInt8(mode >> 8) && written[10] == UInt8(mode & 0xFF), "modo \(mode)")
        for index in 0..<128 where index != 9 && index != 10 {
            #expect(written[index] == realF99ProBlock[index], "modo \(mode) byte \(index)")
        }
    }
}

@Test func applyRefusesBadInput() throws {
    var noMarker = realF99ProBlock
    noMarker[56] = 0
    let fine = LightingSettings(mode: 1, brightness: 9, speed: 4, multicolor: false)
    #expect(throws: LightingSettingsError.noMarker) { try fine.applied(to: noMarker) }
    #expect(throws: LightingSettingsError.wrongBlockLength(127)) { try fine.applied(to: Array(realF99ProBlock.prefix(127))) }
    #expect(throws: LightingSettingsError.wrongBlockLength(129)) { try fine.applied(to: realF99ProBlock + [0]) }
    for bad in [LightingSettings(mode: 1, brightness: 10, speed: 0, multicolor: false),
                LightingSettings(mode: 1, brightness: 20, speed: 0, multicolor: false),
                LightingSettings(mode: 1, brightness: 0, speed: 5, multicolor: false),
                LightingSettings(mode: 1, brightness: 0, speed: 15, multicolor: false),
                LightingSettings(mode: 1, brightness: -1, speed: 0, multicolor: false),
                LightingSettings(mode: 1, brightness: 0, speed: -1, multicolor: false),
                LightingSettings(mode: -1, brightness: 0, speed: 0, multicolor: false),
                LightingSettings(mode: 0x10000, brightness: 0, speed: 0, multicolor: false)] {
        #expect(throws: LightingSettingsError.outOfRange) { try bad.applied(to: realF99ProBlock) }
    }
    // Brightness and speed are checked even when the mode does not use them.
    #expect(throws: LightingSettingsError.outOfRange) {
        try LightingSettings(mode: 277, brightness: 10, speed: 0, multicolor: false).applied(to: realF99ProBlock)
    }
    // c = 58: mode 36's entry would be at 128–129, mode 35's on the `5A A5` tail at 126–127.
    for mode in [36, 35] {
        #expect(throws: LightingSettingsError.entryOutsideBlock(mode: mode)) {
            try LightingSettings(mode: mode, brightness: 1, speed: 1, multicolor: false).applied(to: realF99ProBlock)
        }
    }
    #expect(try LightingSettings(mode: 34, brightness: 1, speed: 1, multicolor: false).applied(to: realF99ProBlock)[124...125]
            == [0x01, 0x10])
}

/// With the marker at c ≥ 93, mode 17's entry reaches byte 126: never read as levels, never written.
@Test func theTailIsNeverAnEntry() throws {
    for marker in [91, 100, 124] {  // c = 93, 102, 126
        let block = syntheticBlock(marker: marker, mode: 17)
        #expect(LightingSettings.parse(block) == nil, "c = \(marker + 2)")
        #expect(throws: LightingSettingsError.entryOutsideBlock(mode: 17)) {
            try LightingSettings(mode: 17, brightness: 9, speed: 4, multicolor: true).applied(to: block)
        }
        #expect(LightingSummary.parse(syntheticBlock(marker: marker, mode: 1))?.levels[17] == nil)
    }
    // c = 92: mode 17 at 124–125, just before the tail.
    let fits = syntheticBlock(marker: 90, mode: 17, entry: (3, 0x21))
    #expect(LightingSettings.parse(fits) == LightingSettings(mode: 17, brightness: 3, speed: 2, multicolor: false))
    let written = try LightingSettings(mode: 17, brightness: 9, speed: 4, multicolor: true).applied(to: fits)
    #expect(written[124] == 9 && written[125] == 0x47 && written[126] == 0x5A && written[127] == 0xA5)
}

/// Only `21·mode … 21·mode + 2` change, and only while `21·mode + 2 < 483`.
@Test func paletteSlotZeroOfTheMode() {
    let palette = Array(realF99ProReceiverPalettes.prefix(483))
    for mode in [1, 5, 17, 22] {
        let written = LightingSettings.palette(palette, settingColor: (0x12, 0x34, 0x56), mode: mode)
        #expect(written.count == 483)
        for index in 0..<483 {
            switch index - 21 * mode {
            case 0: #expect(written[index] == 0x12)
            case 1: #expect(written[index] == 0x34)
            case 2: #expect(written[index] == 0x56)
            default: #expect(written[index] == palette[index], "modo \(mode) byte \(index)")
            }
        }
    }
    for mode in [23, 24, 277, -1] {
        #expect(LightingSettings.palette(palette, settingColor: (1, 2, 3), mode: mode) == palette, "modo \(mode)")
    }
    #expect(LightingSettings.palette(palette, settingColor: (1, 2, 3), mode: 1)[21...23] == [1, 2, 3])
}

/// `LightingChange`: a level left `nil` keeps the byte stored for the mode, even out of range; the
/// colour nibble follows `multicolor`; modes without levels write only bytes 9–10.
@Test func lightingChangeKeepsUntouchedBytes() throws {
    var block = realF99ProBlock
    block[58] = 12    // effect 1: brightness 12
    block[59] = 0x63  // speed 6, colour slot 3
    let keep = try LightingChange(mode: 1, brightness: nil, speed: nil, multicolor: false).applied(to: block)
    #expect(keep[9] == 0x00 && keep[10] == 0x01 && keep[58] == 12 && keep[59] == 0x60)
    for index in 0..<128 where ![9, 10, 59].contains(index) { #expect(keep[index] == block[index]) }
    let multi = try LightingChange(mode: 1, brightness: nil, speed: nil, multicolor: true).applied(to: block)
    #expect(multi[58] == 12 && multi[59] == 0x67)
    let given = try LightingChange(mode: 1, brightness: 3, speed: 2, multicolor: false).applied(to: block)
    #expect(given[58] == 3 && given[59] == 0x20)
    #expect(throws: LightingSettingsError.outOfRange) {
        try LightingChange(mode: 1, brightness: 10, speed: nil, multicolor: false).applied(to: block)
    }
    #expect(throws: LightingSettingsError.outOfRange) {
        try LightingChange(mode: 1, brightness: nil, speed: 5, multicolor: false).applied(to: block)
    }
    let off = try LightingChange(mode: 0, brightness: nil, speed: nil, multicolor: false).applied(to: block)
    #expect(off == { var b = block; b[10] = 0x00; return b }())
    // `LightingSettings` gives every level.
    let settings = LightingSettings(mode: 2, brightness: 4, speed: 1, multicolor: true)
    #expect(LightingChange(settings) == LightingChange(mode: 2, brightness: 4, speed: 1, multicolor: true))
    #expect(try settings.applied(to: block) == LightingChange(settings).applied(to: block))
}
