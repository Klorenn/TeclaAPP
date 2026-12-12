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

/// Modifiers by their bits, left and right; the other indices of the bottom row.
@Test func keymapModifiers() throws {
    let map = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: .ansi))
    #expect(map.keyCodes[5] == 0x3B)   // left ⌃
    #expect(map.keyCodes[11] == 0x37)  // left ⌘ (GUI)
    #expect(map.keyCodes[17] == 0x3A)  // left ⌥
    #expect(map.keyCodes[53] == 0x3D)  // right ⌥
    #expect(map.keyCodes[77] == 0x3E)  // right ⌃
    #expect(map.keyCodes[82] == 0x3C)  // right ⇧
    #expect(map.keyCodes[35] == 0x31)  // space
}

/// 0, consumer (0x02000192), macro or layer (0x0700001D) and the duplicate backslash map to nothing.
@Test func keymapUnmappedIndices() throws {
    for physical in PhysicalLayout.allCases {
        let map = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: physical))
        let empty = [6, 23, 29, 41, 47, 65, 71, 102, 111] + Array(113...125)
        for index in empty + [96, 108, 80] {
            #expect(map.keyCodes[index] == nil, "índice \(index) \(physical)")
        }
        #expect(map.keyCodes.count == 101, "\(physical)")
        // One index per key.
        #expect(Set(map.keyCodes.values).count == map.keyCodes.count)
    }
}

/// Usage 0x31 (backslash) is at 75 and 80: the lowest index wins and the other is reported once.
@Test func keymapDuplicateKeepsTheLowestIndex() throws {
    let map = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: .iso))
    #expect(map.keyCodes[75] == 0x2A)
    #expect(map.keyCodes[80] == nil)
    #expect(map.index(of: 0x2A) == 75)
    #expect(map.duplicates == [KeyIndexMap.Duplicate(keyCode: 0x2A, kept: 75, dropped: [80])])
    // The layouts only swap two codes, so the duplicates are the same for both.
    #expect(KeyIndexMap.parse(realF99ProKeymap, physical: .ansi)?.duplicates == map.duplicates)

    let three = try #require(KeyIndexMap.parse(keymap([0x04, 0x29, 0x04, 0x00, 0x04]), physical: .ansi))
    #expect(three.keyCodes == [0: 0x00, 1: 0x35])
    #expect(three.duplicates == [KeyIndexMap.Duplicate(keyCode: 0x00, kept: 0, dropped: [2, 4])])
}

@Test func keymapIndexOfKeyCode() throws {
    let map = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: .iso))
    #expect(map.index(of: 0x7B) == 83)
    #expect(map.index(of: 0x3F) == 59)
    #expect(map.index(of: 0x36) == nil)  // no right ⌘ on this keyboard (it has right ⌥ there)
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
/// and the only drawn key without an index is the right ⌘ (the F99 Pro has a right ⌥ there).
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
        #expect(unmapped.map(\.label) == ["⌘"], "\(physical)")
        #expect(unmapped.first?.keyCode == 0x36)
    }
    let iso = KeyboardLayout.keys(for: .f99Pro, physical: .iso)
    let isoMap = try #require(KeyIndexMap.parse(realF99ProKeymap, physical: .iso))
    #expect(iso.first { $0.label == "<" }?.keyCode.flatMap(isoMap.index(of:)) == 76)
}
