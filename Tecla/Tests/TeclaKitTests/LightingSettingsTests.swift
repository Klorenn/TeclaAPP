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
    // The mode's entry would be past the block (c = 58: mode 35 is the last that fits).
    #expect(LightingSettings.parse(syntheticBlock(mode: 36)) == nil)
    #expect(LightingSettings.parse(syntheticBlock(mode: 35, entry: (1, 0x10))) != nil)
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
