import Foundation
import Testing
@testable import TeclaKit

private func realBlock() throws -> KeymapBlock { try #require(KeymapBlock(realF99ProKeymap)) }

/// `block` with entry `index` set to `raw` (big-endian), for building test maps.
func keymap(_ bytes: [UInt8], setting index: Int, to raw: UInt32) -> [UInt8] {
    var bytes = bytes
    for i in 0..<4 { bytes[4 * index + i] = UInt8((raw >> (24 - 8 * UInt32(i))) & 0xFF) }
    return bytes
}

// MARK: - KeymapBlock

@Test func keymapBlockIsExactly504Bytes() throws {
    #expect(KeymapBlock.entryCount == 126 && KeymapBlock.byteCount == 504)
    #expect(KeymapBlock(Array(realF99ProKeymap.prefix(503))) == nil)
    #expect(KeymapBlock(realF99ProKeymap + [0]) == nil)
    #expect(KeymapBlock([]) == nil)
    let block = try realBlock()
    #expect(block.bytes == realF99ProKeymap)
    #expect((0..<126).map { block[$0].raw } == (0..<126).map { i in
        realF99ProKeymap[4 * i ..< 4 * i + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    })
}

@Test func keymapBlockChangedIndices() throws {
    let block = try realBlock()
    #expect(block.changedIndices(from: block).isEmpty)
    let other = try #require(KeymapBlock(keymap(keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000), setting: 60, to: 0x0301_0100)))
    #expect(other.changedIndices(from: block) == [3, 60])
    #expect(block.changedIndices(from: other) == [3, 60])
}

// MARK: - KeymapPlan

/// PTM §H.1: Caps Lock → Left Control changes only bytes 12–15 of the block, to `00 01 00 00`.
@Test func keymapPlanCapsLockToLeftControl() throws {
    let fresh = try realBlock()
    let planned = try KeymapPlan.apply([KeymapChange(index: 3, action: .modifier(bits: 0x01), expected: .key(usage: 0x39))],
                                       to: fresh, reference: fresh, macroCount: 0)
    var expected = realF99ProKeymap
    expected.replaceSubrange(12..<16, with: [0x00, 0x01, 0x00, 0x00])
    #expect(planned.bytes == expected)
    #expect(planned.changedIndices(from: fresh) == [3])
}

/// Several keys at once, each from the catalog; without `expected` the fresh value is not checked.
@Test func keymapPlanSeveralKeys() throws {
    let fresh = try realBlock()
    let planned = try KeymapPlan.apply([
        KeymapChange(index: 3, action: .modifier(bits: 0x01), expected: nil),
        KeymapChange(index: 60, action: .consumer(usage: 0x00CD), expected: .key(usage: 0x42)),
        KeymapChange(index: 0, action: .combo(modifiers: 0x01, usage: 0x29, usageInLowByte: true), expected: nil),
    ], to: fresh, reference: fresh, macroCount: 0)
    #expect(planned.changedIndices(from: fresh) == [0, 3, 60])
    #expect(planned[60] == .consumer(usage: 0x00CD))
}

/// `.other`, `.fn` and `.empty` only as the reference's own value at that index.
@Test func keymapPlanRefusesWhatIsNotAssignable() throws {
    let fresh = try realBlock()
    for action: KeyAction in [.other(raw: 0x0700_0004), .other(raw: 0x0803_0200), .other(raw: 0x0101_0100), .fn, .empty,
                              .other(raw: 0x2000_0000), .combo(modifiers: 0x04, usage: 0x2B, usageInLowByte: true),
                              .key(usage: 0x00), .key(usage: 0xE0), .modifier(bits: 0x03), .consumer(usage: 0x0001)] {
        #expect(throws: KeymapError.notAssignable(index: 3), "\(action)") {
            try KeymapPlan.apply([KeymapChange(index: 3, action: action, expected: nil)], to: fresh, reference: fresh,
                                 macroCount: 0)
        }
    }
    // Index 108 holds `07 00 00 1D` in the reference: after a remap it may be put back, and only to that.
    let remapped = try #require(KeymapBlock(keymap(realF99ProKeymap, setting: 108, to: 0x0000_0004)))
    let restored = try KeymapPlan.apply([KeymapChange(index: 108, action: .other(raw: 0x0700_001D), expected: nil)],
                                        to: remapped, reference: fresh, macroCount: 0)
    #expect(restored == fresh)
    #expect(throws: KeymapError.notAssignable(index: 108)) {
        try KeymapPlan.apply([KeymapChange(index: 108, action: .other(raw: 0x0700_0004), expected: nil)],
                             to: remapped, reference: fresh, macroCount: 0)
    }
    // A combination in the low-byte form, as the reference holds it at that index.
    let reference = try #require(KeymapBlock(keymap(realF99ProKeymap, setting: 3, to: 0x0004_002B)))
    let back = try KeymapPlan.apply([KeymapChange(index: 3, action: .combo(modifiers: 0x04, usage: 0x2B, usageInLowByte: true),
                                                  expected: nil)], to: fresh, reference: reference, macroCount: 0)
    #expect(back[3].raw == 0x0004_002B)
}

/// Fn (now or in the reference) and the positions empty in the reference are never changed.
@Test func keymapPlanLockedPositions() throws {
    let fresh = try realBlock()
    #expect(throws: KeymapError.locked(index: 59)) {
        try KeymapPlan.apply([KeymapChange(index: 59, action: .key(usage: 0x04), expected: nil)], to: fresh,
                             reference: fresh, macroCount: 0)
    }
    // Fn moved on the keyboard (not by Tecla) to index 3: index 3 is locked, and so is 59.
    let fnMoved = try #require(KeymapBlock(keymap(keymap(realF99ProKeymap, setting: 3, to: 0x0D00_0000), setting: 59,
                                                  to: 0x0000_0004)))
    for index in [3, 59] {
        #expect(throws: KeymapError.locked(index: index)) {
            try KeymapPlan.apply([KeymapChange(index: index, action: .key(usage: 0x05), expected: nil)], to: fnMoved,
                                 reference: fresh, macroCount: 0)
        }
    }
    // Empty in the reference: never changed, not even to a catalog value.
    let emptyIndex = try #require((0..<126).first { fresh[$0] == .empty })
    #expect(throws: KeymapError.locked(index: emptyIndex)) {
        try KeymapPlan.apply([KeymapChange(index: emptyIndex, action: .key(usage: 0x04), expected: nil)], to: fresh,
                             reference: fresh, macroCount: 0)
    }
}

@Test func keymapPlanOutOfRange() throws {
    let fresh = try realBlock()
    for index in [-1, 126, 127, 1000] {
        #expect(throws: KeymapError.outOfRange(index: index)) {
            try KeymapPlan.apply([KeymapChange(index: index, action: .key(usage: 0x04), expected: nil)], to: fresh,
                                 reference: fresh, macroCount: 0)
        }
    }
}

/// A draft made on an older read: every position whose fresh value differs from what the draft
/// saw is reported, and nothing is planned.
@Test func keymapPlanChangedMeanwhile() throws {
    let reference = try realBlock()
    let fresh = try #require(KeymapBlock(keymap(keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000), setting: 60,
                                                to: 0x0000_0043)))
    #expect(throws: KeymapError.changedMeanwhile(indices: [3, 60])) {
        try KeymapPlan.apply([
            KeymapChange(index: 60, action: .key(usage: 0x44), expected: .key(usage: 0x42)),
            KeymapChange(index: 0, action: .key(usage: 0x35), expected: .key(usage: 0x29)),
            KeymapChange(index: 3, action: .key(usage: 0x39), expected: .key(usage: 0x39)),
        ], to: fresh, reference: reference, macroCount: 0)
    }
}

/// A key pointing at a macro: only in mode 1, with a count of 1…255, at an index the page has.
@Test func keymapPlanMacros() throws {
    let fresh = try realBlock()
    #expect(throws: KeymapError.macroMissing(index: 60)) {
        try KeymapPlan.apply([KeymapChange(index: 60, action: .macro(index: 0, count: 1), expected: nil)], to: fresh,
                             reference: fresh, macroCount: 0)
    }
    #expect(throws: KeymapError.macroMissing(index: 60)) {
        try KeymapPlan.apply([KeymapChange(index: 60, action: .macro(index: 2, count: 1), expected: nil)], to: fresh,
                             reference: fresh, macroCount: 2)
    }
    #expect(throws: KeymapError.notAssignable(index: 60)) {
        try KeymapPlan.apply([KeymapChange(index: 60, action: .macro(index: 0, count: 0), expected: nil)], to: fresh,
                             reference: fresh, macroCount: 1)
    }
    let planned = try KeymapPlan.apply([KeymapChange(index: 60, action: .macro(index: 1, count: 3), expected: nil)],
                                       to: fresh, reference: fresh, macroCount: 2)
    #expect(Array(planned.bytes[240..<244]) == [0x03, 0x01, 0x03, 0x01])
}

@Test func keymapPlanNothingToChange() throws {
    let fresh = try realBlock()
    #expect(throws: KeymapError.nothingToChange) {
        try KeymapPlan.apply([], to: fresh, reference: fresh, macroCount: 0)
    }
    #expect(throws: KeymapError.nothingToChange) {
        try KeymapPlan.apply([KeymapChange(index: 3, action: .key(usage: 0x39), expected: .key(usage: 0x39))], to: fresh,
                             reference: fresh, macroCount: 0)
    }
}

// MARK: - The 0x03 frame

/// PTM §H.1 step 2: header `03 00 00 01 00 F8 01`, the block at 8–511, the tail at 512–517 and
/// `5A A5` at 518–519.
@Test func keymapWriteFrame() throws {
    var block = realF99ProKeymap
    block.replaceSubrange(12..<16, with: [0x00, 0x01, 0x00, 0x00])
    let tail: [UInt8] = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66]
    let frame = CableRequest.writeKeymap(block: block, tail: tail).bytes
    #expect(frame.count == 520)
    #expect(Array(frame[0..<8]) == [0x06, 0x03, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01])
    #expect(Array(frame[8..<512]) == block)
    #expect(Array(frame[20..<24]) == [0x00, 0x01, 0x00, 0x00])
    #expect(Array(frame[512..<518]) == tail)
    #expect(frame[518] == 0x5A && frame[519] == 0xA5)
    #expect(CableRequest.writeKeymap(block: block, tail: tail).command == 0x03)
    let zeros = CableRequest.writeKeymap(block: block, tail: [0, 0, 0, 0, 0, 0]).bytes
    #expect(Array(zeros[512..<518]) == [0, 0, 0, 0, 0, 0] && zeros[518] == 0x5A && zeros[519] == 0xA5)
    // Wrong sizes give 520 zeros, which no gate passes.
    for request in [CableRequest.writeKeymap(block: Array(block.prefix(503)), tail: tail),
                    .writeKeymap(block: block + [0], tail: tail), .writeKeymap(block: block, tail: [0, 0, 0, 0, 0]),
                    .writeKeymap(block: block, tail: [0, 0, 0, 0, 0, 0, 0])] {
        #expect(!request.hasValidPayload)
        #expect(request.bytes == [UInt8](repeating: 0, count: 520))
    }
}

// MARK: - KeymapReference

@Test func keymapReferenceIsNeverOverwritten() throws {
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let reference = KeymapReference(root: root)
    let code = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])
    #expect(reference.load(code: code) == nil)
    let first = try realBlock()
    try reference.saveIfAbsent(first, code: code)
    #expect(reference.load(code: code) == first)
    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("keymap-0-030000000158.bin").path))
    let remapped = try #require(KeymapBlock(keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000)))
    try reference.saveIfAbsent(remapped, code: code)
    #expect(reference.load(code: code) == first)
    // One per model code.
    let other = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x00, 0xCD])
    #expect(reference.load(code: other) == nil)
    try reference.saveIfAbsent(remapped, code: other)
    #expect(reference.load(code: other) == remapped && reference.load(code: code) == first)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
            == ["keymap-0-0300000000CD.bin", "keymap-0-030000000158.bin"])
    // A file that is not 504 bytes is not a reference, and is left as it is.
    let broken = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x00, 0xA4])
    let brokenURL = root.appendingPathComponent("keymap-0-0300000000A4.bin")
    try Data([1, 2, 3]).write(to: brokenURL)
    #expect(reference.load(code: broken) == nil)
    try reference.saveIfAbsent(first, code: broken)
    #expect(try Data(contentsOf: brokenURL) == Data([1, 2, 3]))
}

@Test func keymapReferenceDefaultRoot() {
    #expect(KeymapReference.defaultRoot.path.hasSuffix("Library/Application Support/Tecla/Referencias"))
}

// MARK: - Texts

/// Every refusal says nothing was written, in each language.
@Test func keymapErrorTexts() {
    let errors: [KeymapError] = [.notAssignable(index: 3), .locked(index: 59), .outOfRange(index: 126),
                                 .changedMeanwhile(indices: [3, 60]), .macroMissing(index: 60), .nothingToChange]
    #expect(ErrorText.message(for: KeymapError.notAssignable(index: 3))
            == "Esa función no se puede asignar a una tecla. No se ha escrito nada.")
    #expect(ErrorText.message(for: KeymapError.locked(index: 59))
            == "La tecla Fn y las teclas vacías del mapa original no se cambian. No se ha escrito nada.")
    #expect(ErrorText.message(for: KeymapError.outOfRange(index: 126))
            == "Esa tecla no está en el mapa del teclado. No se ha escrito nada.")
    #expect(ErrorText.message(for: KeymapError.changedMeanwhile(indices: [3, 60]))
            == "El mapa de teclas cambió en el teclado desde que se leyó. Revisa los cambios y vuelve a guardar. No se ha escrito nada.")
    #expect(ErrorText.message(for: KeymapError.macroMissing(index: 60))
            == "La macro elegida no está en el teclado. No se ha escrito nada.")
    #expect(ErrorText.message(for: KeymapError.nothingToChange) == "Ya estaba así; no se envió nada")
    Localization.withLanguage(.en) {
        #expect(ErrorText.message(for: KeymapError.locked(index: 59))
                == "The Fn key and keys that are empty in the original map aren’t changed. Nothing was written.")
    }
    for language in [AppLanguage.en, .pt, .zhHans, .ja] {
        Localization.withLanguage(language) {
            for error in errors {
                let text = ErrorText.message(for: error)
                #expect(!text.isEmpty && !text.hasPrefix("Error:"), "\(language) \(error)")
                if error != .nothingToChange {
                    #expect(text != Localization.withLanguage(.es) { ErrorText.message(for: error) }, "\(language) \(error)")
                }
            }
        }
    }
}
