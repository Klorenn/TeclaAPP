import Testing
@testable import TeclaKit

/// 504 bytes: `values` big-endian from index 0, zeros after.
private func keymap(_ values: [UInt32]) -> [UInt8] {
    var bytes = values.flatMap { [UInt8($0 >> 24), UInt8(($0 >> 16) & 0xFF), UInt8(($0 >> 8) & 0xFF), UInt8($0 & 0xFF)] }
    bytes += [UInt8](repeating: 0, count: 504 - bytes.count)
    return bytes
}

/// The real vector (layer 0 of the user's F99 Pro): the indices the brief names.
@Test func keymapRealVector() throws {
    #expect(realF99ProKeymap.count == 504)
    let iso = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: .iso))
    #expect(iso.keyCodes[0] == 0x35)   // Esc
    #expect(iso.keyCodes[9] == 0x00)   // A
    #expect(iso.keyCodes[76] == 0x32)  // the ISO key beside the left ⇧ (usage 0x64), «<» in the drawing
    #expect(iso.keyCodes[59] == 0x3F)  // Fn (0x0D000000)
    #expect(iso.keyCodes[4] == 0x38)   // left ⇧ (bit 0x02)
    #expect(iso.keyCodes[83] == 0x7B)  // ←
    #expect(iso.keyCodes[1] == 0x0A)   // left of 1 on ISO

    let ansi = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: .ansi))
    #expect(ansi.keyCodes[0] == 0x35 && ansi.keyCodes[9] == 0x00 && ansi.keyCodes[59] == 0x3F)
    #expect(ansi.keyCodes[4] == 0x38 && ansi.keyCodes[83] == 0x7B)
    #expect(ansi.keyCodes[1] == 0x32)  // `
    #expect(ansi.keyCodes[76] == 0x0A) // kVK_ISO_Section: no such key in the ANSI drawing
}

/// The bottom-row modifiers go by slot, not by function: the keymap is in PC order (⌃ GUI Alt …
/// Alt Fn ⌃), the drawing in Mac order (⌃ ⌥ ⌘ … ⌘ Fn ⌃), and each colour index lights the key in
/// its place. Right ⇧ and the space bar still go by function.
@Test func keymapModifiersBySlot() throws {
    for physical in PhysicalLayout.allCases {
        let map = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: physical))
        #expect(map.keyCodes[5] == 0x3B, "\(physical)")   // ⌃ (LCtrl, 0x00010000)
        #expect(map.keyCodes[11] == 0x3A, "\(physical)")  // ⌥ (LGUI, 0x00080000, in the second place)
        #expect(map.keyCodes[17] == 0x37, "\(physical)")  // ⌘ (LAlt, 0x00040000, in the third place)
        #expect(map.keyCodes[53] == 0x36, "\(physical)")  // right ⌘ (RAlt, 0x00400000)
        #expect(map.keyCodes[59] == 0x3F, "\(physical)")  // Fn (0x0D000000)
        #expect(map.keyCodes[77] == 0x3E, "\(physical)")  // right ⌃ (RCtrl, 0x00100000)
        #expect(map.keyCodes[82] == 0x3C, "\(physical)")  // right ⇧
        #expect(map.keyCodes[35] == 0x31, "\(physical)")  // space
    }
}

/// The drawn bottom row, left to right, on the real vector: ⌃ ⌥ ⌘ Espacio ⌘ Fn ⌃ ← ↓ → 0 ,.
@Test func keymapDrawnBottomRow() throws {
    for physical in PhysicalLayout.allCases {
        let map = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: physical))
        let row = KeyboardLayout.keys(for: .f99Pro, physical: physical).filter { $0.row == 5 }.sorted { $0.x < $1.x }
        #expect(row.map { $0.keyCode.flatMap(map.index(of:)) } == [5, 11, 17, 35, 53, 59, 77, 83, 89, 95, 101, 107],
                "\(physical)")
    }
}

/// By slot only when each side has exactly three of its values; otherwise by function.
@Test func keymapModifierSlotsNeedThreeOnEachSide() throws {
    // Left: GUI, Alt, Ctrl at 0, 1, 2 → ⌃ ⌥ ⌘ by place. Right: Fn, RCtrl, RAlt at 3, 4, 5.
    let bySlot = try #require(KeyIndexMap.parse(
        keymap([0x0008_0000, 0x0004_0000, 0x0001_0000, 0x0D00_0000, 0x0010_0000, 0x0040_0000]), physical: .ansi))
    #expect(bySlot.keyCodes == [0: 0x3B, 1: 0x3A, 2: 0x37, 3: 0x36, 4: 0x3F, 5: 0x3E])
    // Two on the left, four on the right: by function on both sides.
    let byFunction = try #require(KeyIndexMap.parse(
        keymap([0x0008_0000, 0x0001_0000, 0x0D00_0000, 0x0010_0000, 0x0040_0000, 0x0080_0000]), physical: .ansi))
    #expect(byFunction.keyCodes == [0: 0x37, 1: 0x3B, 2: 0x3F, 3: 0x3E, 4: 0x3D, 5: 0x36])
    // Each side on its own: three on the left by slot, two on the right by function.
    let mixed = try #require(KeyIndexMap.parse(
        keymap([0x0004_0000, 0x0008_0000, 0x0001_0000, 0x0040_0000, 0x0D00_0000]), physical: .ansi))
    #expect(mixed.keyCodes == [0: 0x3B, 1: 0x3A, 2: 0x37, 3: 0x3D, 4: 0x3F])
}

/// 0, consumer (0x02000192), macro or layer (0x0700001D) and the backslash not drawn map to nothing.
@Test func keymapUnmappedIndices() throws {
    for physical in PhysicalLayout.allCases {
        let map = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: physical))
        let empty = [6, 23, 29, 41, 47, 65, 71, 102, 111] + Array(113...125)
        // The backslash given twice lights the index on the drawn key's row (`keymapBackslash…`).
        let droppedBackslash = physical == .ansi ? 75 : 80
        for index in empty + [96, 108, droppedBackslash] {
            #expect(map.keyCodes[index] == nil, "índice \(index) \(physical)")
        }
        #expect(map.keyCodes.count == 101, "\(physical)")
        // One index per key.
        #expect(Set(map.keyCodes.values).count == map.keyCodes.count)
    }
}

/// Usage 0x31 (backslash) is at 75 (row 3) and 80 (row 2): ANSI draws it on row 2, beside «]»,
/// and ISO on row 3, beside Intro («Ç»). The keymap's index `i` lies on row `i % 6`.
@Test func keymapBackslashFollowsTheDrawnRow() throws {
    let ansi = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: .ansi))
    #expect(ansi.keyCodes[80] == 0x2A && ansi.keyCodes[75] == nil)
    #expect(ansi.index(of: 0x2A) == 80)
    #expect(ansi.duplicates == [KeyIndexMap.Duplicate(keyCode: 0x2A, kept: 80, dropped: [75])])
    let iso = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: .iso))
    #expect(iso.keyCodes[75] == 0x2A && iso.keyCodes[80] == nil)
    #expect(iso.index(of: 0x2A) == 75)
    #expect(iso.duplicates == [KeyIndexMap.Duplicate(keyCode: 0x2A, kept: 75, dropped: [80])])

    // On the drawing: ANSI «\\» → 80, ISO «Ç» → 75.
    let ansiKey = try #require(KeyboardLayout.keys(for: .f99Pro, physical: .ansi).first { $0.label == "\\" })
    #expect(ansiKey.keyCode.flatMap(ansi.index(of:)) == 80)
    let isoKey = try #require(KeyboardLayout.keys(for: .f99Pro, physical: .iso).first { $0.label == "Ç" })
    #expect(isoKey.keyCode.flatMap(iso.index(of:)) == 75)
}

/// Any other key given twice: the lowest index keeps it, whatever the layout. A backslash with no
/// index on the drawn row, or two on it, also falls back to the lowest.
@Test func keymapOtherDuplicatesKeepTheLowestIndex() throws {
    for physical in PhysicalLayout.allCases {
        let three = try #require(KeyIndexMap.parse(keymap([0x04, 0x29, 0x04, 0x00, 0x04]), physical: physical))
        #expect(three.keyCodes == [0: 0x00, 1: 0x35])
        #expect(three.duplicates == [KeyIndexMap.Duplicate(keyCode: 0x00, kept: 0, dropped: [2, 4])])
    }
    // Backslash at 0 (row 0) and 7 (row 1): neither on row 2 or 3.
    for physical in PhysicalLayout.allCases {
        var values = [UInt32](repeating: 0, count: 8)
        values[0] = 0x31
        values[7] = 0x31
        let map = try #require(KeyIndexMap.parse(keymap(values), physical: physical))
        #expect(map.index(of: 0x2A) == 0, "\(physical)")
    }
    // Backslash at 2 and 8, both on row 2: on ANSI the lowest of them.
    var values = [UInt32](repeating: 0, count: 9)
    values[2] = 0x31
    values[8] = 0x31
    #expect(KeyIndexMap.parse(keymap(values), physical: .ansi)?.index(of: 0x2A) == 2)
}

/// `estado.txt`: «leído», and each key given twice with the index painted in each layout.
@Test func keymapNote() {
    #expect(KeyIndexMap.note(for: realF99ProKeymap)
            == "leído; los índices 75 y 80 son la misma tecla (código 0x2A); se pinta el 80 en ANSI y el 75 en ISO")
    #expect(KeyIndexMap.note(for: keymap([0x04, 0x29, 0x04]))
            == "leído; los índices 0 y 2 son la misma tecla (código 0x00); se pinta el 0")
    #expect(KeyIndexMap.note(for: keymap([0x04, 0x29])) == "leído")
    #expect(KeyIndexMap.note(for: [0x00]) == nil)
}

@Test func keymapIndexOfKeyCode() throws {
    let map = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: .iso))
    #expect(map.index(of: 0x7B) == 83)
    #expect(map.index(of: 0x3F) == 59)
    #expect(map.index(of: 0x36) == 53)  // right ⌘: the right Alt in that place
    #expect(map.index(of: 0x3D) == nil)  // no right ⌥ is drawn
}

/// Only exact shapes map: a usage alone, one modifier bit alone, or Fn exactly.
@Test func keymapValueRules() {
    let cases: [(UInt32, UInt16?)] = [
        (0x0000_0004, 0x00),
        (0x0002_0000, 0x38),
        (0x0D00_0000, 0x3F),
        (0x0000_0000, nil),
        (0x0001_0006, nil),  // Ctrl+C: a combination is no single key
        (0x0003_0000, nil),  // two modifier bits
        (0x0D00_0001, nil),
        (0x0D01_0000, nil),
        (0x0200_0192, nil),  // consumer (calculator)
        (0x0700_001D, nil),  // macro or layer
        (0x0300_0001, nil),  // macro
        (0x2000_0004, nil),  // SOCD
        (0x0000_0104, nil),  // a byte 1 the table does not use
        (0x0000_00A5, nil),  // unknown usage
    ]
    for (value, code) in cases {
        #expect(KeyIndexMap.keyCode(for: value, physical: .ansi) == code, "0x\(String(value, radix: 16))")
    }
}

@Test func keymapNeedsExactly504Bytes() {
    for count in [0, 378, 503, 505, 512, 520] {
        #expect(KeyIndexMap.parse([UInt8](repeating: 0, count: count), physical: .ansi) == nil, "\(count)")
    }
    #expect(KeyIndexMap.parse(keymap([]), physical: .ansi)?.keyCodes.isEmpty == true)
}

/// With the drawing: WASD and the arrows of the real vector land on the keys the drawing shows,
/// and every drawn key has an index (none is dimmed).
@Test func keymapAgainstTheDrawing() throws {
    let blueKeys: [(String, Int, Int)] = [("A", 3, 9), ("W", 2, 14), ("S", 3, 15), ("D", 3, 21),
                                          ("←", 5, 83), ("↑", 4, 88), ("↓", 5, 89), ("→", 5, 95)]
    for physical in PhysicalLayout.allCases {
        let map = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: physical))
        let keys = KeyboardLayout.keys(for: .f99Pro, physical: physical)
        for (label, row, index) in blueKeys {
            let key = try #require(keys.first { $0.label == label && $0.row == row })
            #expect(key.keyCode.flatMap(map.index(of:)) == index, "\(label) \(physical)")
        }
        let unmapped = keys.filter { $0.keyCode.flatMap(map.index(of:)) == nil }
        #expect(unmapped.isEmpty, "\(unmapped.map(\.label)) \(physical)")
        // One index per drawn key.
        let indices = keys.compactMap { $0.keyCode.flatMap(map.index(of:)) }
        #expect(Set(indices).count == keys.count, "\(physical)")
    }
    let iso = KeyboardLayout.keys(for: .f99Pro, physical: .iso)
    let isoMap = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: .iso))
    #expect(iso.first { $0.label == "<" }?.keyCode.flatMap(isoMap.index(of:)) == 76)
}
