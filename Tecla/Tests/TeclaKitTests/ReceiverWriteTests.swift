import Testing
@testable import TeclaKit

/// A frame written out as in docs/protocolo-receptor-escritura.md (PRE), spaces between bytes.
private func hex(_ text: String) -> [UInt8] {
    text.split(separator: " ").map { UInt8($0, radix: 16)! }
}

/// The real block on «Estático», single colour, levels untouched (PRE §9.1): b[10] = 01, b[59] = 30.
private func staticBlock() throws -> [UInt8] {
    try LightingChange(mode: 1, brightness: nil, speed: nil, multicolor: false).applied(to: realF99ProBlock)
}

/// PRE §9.1: the ten 0x04 chunks of the real block on «Estático», byte for byte.
@Test func lightingChunksMatchTheHUB() throws {
    let chunks = try #require(ReceiverWrite.lighting(try staticBlock(), padding: zeroPadding).chunks).map { $0.encoded() }
    #expect(chunks == [
        hex("13 04 0A 00 0E 00 03 03 02 00 00 04 04 07 00 01 20 01 00 68"),
        hex("13 04 0A 01 0E 01 00 00 00 01 00 02 01 00 FF 02 00 01 01 38"),
        hex("13 04 0A 02 0E 01 00 03 01 00 00 00 00 00 00 00 00 00 00 36"),
        hex("13 04 0A 03 0E 00 00 00 00 00 00 00 00 00 00 00 00 00 00 32"),
        hex("13 04 0A 04 0E FF FF 09 30 09 37 09 37 09 37 09 37 09 37 AA"),
        hex("13 04 0A 05 0E 09 37 09 37 09 37 09 37 09 37 09 37 09 37 F4"),
        hex("13 04 0A 06 0E 09 37 09 37 09 37 09 37 09 37 09 37 09 37 F5"),
        hex("13 04 0A 07 0E 07 47 07 47 07 44 07 44 07 44 07 44 07 44 49"),
        hex("13 04 0A 08 0E 07 44 07 44 04 09 04 04 04 04 04 04 04 04 FA"),
        hex("13 04 0A 09 02 5A A5 00 00 00 00 00 00 00 00 00 00 00 00 2B"),
    ])
    #expect(ReceiverWrite.lighting(realF99ProBlock, padding: zeroPadding).command == 0x04)
}

/// PRE §9.1: 37 chunks of 0x09; the 490 bytes read, a chunk of zeros, and `00 00 5A A5` in the last.
@Test func paletteChunksMatchTheHUB() throws {
    let chunks = try #require(ReceiverWrite.palettes(realF99ProReceiverPalettes).chunks).map { $0.encoded() }
    #expect(chunks.count == 37)
    #expect(chunks[0] == hex("13 09 25 00 0E FF 00 00 00 FF 00 00 00 FF FF FF 00 FF 00 49"))
    #expect(chunks[1] == hex("13 09 25 01 0E FF 00 FF FF FF FF FF FF 00 00 00 FF 00 00 48"))
    #expect(chunks[34] == hex("13 09 25 22 0E FF 00 FF FF FF FF FF 03 00 00 00 01 58 01 C8"))
    #expect(chunks[35] == hex("13 09 25 23 0E 00 00 00 00 00 00 00 00 00 00 00 00 00 00 72"))
    #expect(chunks[36] == hex("13 09 25 24 08 00 00 5A A5 00 00 00 00 00 00 00 00 00 00 6C"))
    // Chunks 0…34 carry the palettes as given, in order.
    #expect(chunks[0..<35].flatMap { Array($0[5..<19]) } == realF99ProReceiverPalettes)
    for (index, chunk) in chunks.enumerated() {
        #expect(chunk[1] == 0x09 && chunk[2] == 0x25 && chunk[3] == UInt8(index))
        #expect(chunk[4] == (index == 36 ? 0x08 : 0x0E))
    }
}

/// PRE §9.2: Esc red; 37 chunks of 0x02, zeros after the 378 bytes, `len 2` in the last, no `5A A5`.
@Test func perKeyChunksMatchTheHUB() throws {
    var colors = realF99ProPerKey
    colors[0] = 0xFF
    let chunks = try #require(ReceiverWrite.perKey(colors).chunks).map { $0.encoded() }
    #expect(chunks.count == 37)
    #expect(chunks[0] == hex("13 02 25 00 0E FF 00 00 00 00 00 00 00 00 00 00 00 00 00 47"))
    #expect(chunks[26] == hex("13 02 25 1A 0E 00 00 00 00 00 00 00 00 00 00 00 00 00 00 62"))
    #expect(chunks[27] == hex("13 02 25 1B 0E 00 00 00 00 00 00 00 00 00 00 00 00 00 00 63"))
    #expect(chunks[35] == hex("13 02 25 23 0E 00 00 00 00 00 00 00 00 00 00 00 00 00 00 6B"))
    #expect(chunks[36] == hex("13 02 25 24 02 00 00 00 00 00 00 00 00 00 00 00 00 00 00 60"))
    #expect(chunks[0..<27].flatMap { Array($0[5..<19]) } == colors)
    #expect(chunks[27...].allSatisfy { $0[5..<19].allSatisfy { $0 == 0 } })
}

/// PRE 4.4: the last 0x04 chunk carries, after `5A A5`, the 12 bytes the keyboard's last 0x44
/// packet had there, whatever they are; `len` stays 2 and no other chunk changes.
@Test func lightingLastChunkCarriesThePaddingAsRead() throws {
    let block = try staticBlock()
    let zeros = try #require(ReceiverWrite.lighting(block, padding: zeroPadding).chunks).map { $0.encoded() }
    let padding: [UInt8] = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xAA, 0xBB, 0xCC]
    let chunks = try #require(ReceiverWrite.lighting(block, padding: padding).chunks).map { $0.encoded() }
    #expect(chunks.count == 10)
    #expect(Array(chunks[0..<9]) == Array(zeros[0..<9]))
    #expect(chunks[9] == hex("13 04 0A 09 02 5A A5 11 22 33 44 55 66 77 88 99 AA BB CC 59"))
    // Not 12 bytes: nothing to send.
    #expect(ReceiverWrite.lighting(block, padding: []).chunks == nil)
    #expect(ReceiverWrite.lighting(block, padding: Array(padding.prefix(11))).chunks == nil)
    #expect(ReceiverWrite.lighting(block, padding: padding + [0]).chunks == nil)
}

/// Wrong lengths give no chunks; a lighting block without `5A A5` at 126–127 neither.
@Test func writesRefuseWrongData() {
    var noSignature = realF99ProBlock
    noSignature[127] = 0x00
    #expect(ReceiverWrite.lighting(noSignature, padding: zeroPadding).chunks == nil)
    #expect(ReceiverWrite.lighting(Array(realF99ProBlock.prefix(127)), padding: zeroPadding).chunks == nil)
    #expect(ReceiverWrite.lighting(realF99ProBlock + [0], padding: zeroPadding).chunks == nil)
    #expect(ReceiverWrite.palettes(Array(realF99ProReceiverPalettes.prefix(483))).chunks == nil)
    #expect(ReceiverWrite.palettes(realF99ProReceiverPalettes + [0]).chunks == nil)
    #expect(ReceiverWrite.perKey(Array(realF99ProPerKey.prefix(377))).chunks == nil)
    #expect(ReceiverWrite.perKey([UInt8](repeating: 0, count: 504)).chunks == nil)
}

/// Every chunk Tecla can build passes the gate for a writable model, and none for the H108.
@Test func builtChunksPassTheGateOnlyForWritableModels() throws {
    let writes: [ReceiverWrite] = [.lighting(realF99ProBlock, padding: zeroPadding),
                                   .lighting(realF99ProBlock, padding: (0..<12).map { 0xFF - $0 }),
                                   .palettes(realF99ProReceiverPalettes),
                                   .perKey(realF99ProPerKey)]
    for write in writes {
        for chunk in try #require(write.chunks) {
            for model: KeyboardModel in [.f75, .f87, .f87Pro, .f99, .f99Pro] {
                try SafetyGate.check(chunk.encoded(), channel: .receiver, model: model)
            }
            #expect(throws: SafetyError.commandNotAllowed(command: write.command, channel: .receiver)) {
                try SafetyGate.check(chunk.encoded(), channel: .receiver, model: .h108)
            }
            #expect(throws: SafetyError.commandNotAllowed(command: write.command, channel: .receiver)) {
                try SafetyGate.check(chunk.encoded(), channel: .receiver, model: nil)
            }
        }
    }
}
