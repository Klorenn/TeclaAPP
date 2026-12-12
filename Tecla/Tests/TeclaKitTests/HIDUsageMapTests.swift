import Testing
@testable import TeclaKit

/// Carbon `kVK_*` (Events.h), written out here independently of the code under test.
private let letters: [(Character, UInt16)] = [
    ("A", 0x00), ("B", 0x0B), ("C", 0x08), ("D", 0x02), ("E", 0x0E), ("F", 0x03), ("G", 0x05), ("H", 0x04),
    ("I", 0x22), ("J", 0x26), ("K", 0x28), ("L", 0x25), ("M", 0x2E), ("N", 0x2D), ("O", 0x1F), ("P", 0x23),
    ("Q", 0x0C), ("R", 0x0F), ("S", 0x01), ("T", 0x11), ("U", 0x20), ("V", 0x09), ("W", 0x0D), ("X", 0x07),
    ("Y", 0x10), ("Z", 0x06),
]

@Test func hidLettersAndDigits() {
    for (offset, (letter, code)) in letters.enumerated() {
        for physical in PhysicalLayout.allCases {
            #expect(HIDUsageMap.keyCode(forUsage: UInt8(0x04 + offset), physical: physical) == code, "\(letter)")
        }
    }
    // 1…9, 0 are usages 0x1E…0x27.
    let digits: [UInt16] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19, 0x1D]
    for (offset, code) in digits.enumerated() {
        #expect(HIDUsageMap.keyCode(forUsage: UInt8(0x1E + offset), physical: .ansi) == code)
    }
}

@Test func hidControlAndNavigationKeys() {
    let table: [(UInt8, UInt16)] = [
        (0x28, 0x24), (0x29, 0x35), (0x2A, 0x33), (0x2B, 0x30), (0x2C, 0x31), (0x2D, 0x1B), (0x2E, 0x18),
        (0x2F, 0x21), (0x30, 0x1E), (0x31, 0x2A), (0x32, 0x2A), (0x33, 0x29), (0x34, 0x27), (0x36, 0x2B),
        (0x37, 0x2F), (0x38, 0x2C), (0x39, 0x39),
        // F1…F12
        (0x3A, 0x7A), (0x3B, 0x78), (0x3C, 0x63), (0x3D, 0x76), (0x3E, 0x60), (0x3F, 0x61), (0x40, 0x62),
        (0x41, 0x64), (0x42, 0x65), (0x43, 0x6D), (0x44, 0x67), (0x45, 0x6F),
        // Print screen, scroll lock and pause are F13–F15 on a Mac, as are F13–F15 themselves.
        (0x46, 0x69), (0x47, 0x6B), (0x48, 0x71), (0x68, 0x69), (0x69, 0x6B), (0x6A, 0x71),
        // Insert (Help), Home, Page Up, Delete forward, End, Page Down, → ← ↓ ↑
        (0x49, 0x72), (0x4A, 0x73), (0x4B, 0x74), (0x4C, 0x75), (0x4D, 0x77), (0x4E, 0x79),
        (0x4F, 0x7C), (0x50, 0x7B), (0x51, 0x7D), (0x52, 0x7E),
        // Keypad: Num Lock (Clear), / * - + Intro 1…9 0 .
        (0x53, 0x47), (0x54, 0x4B), (0x55, 0x43), (0x56, 0x4E), (0x57, 0x45), (0x58, 0x4C),
        (0x59, 0x53), (0x5A, 0x54), (0x5B, 0x55), (0x5C, 0x56), (0x5D, 0x57), (0x5E, 0x58), (0x5F, 0x59),
        (0x60, 0x5B), (0x61, 0x5C), (0x62, 0x52), (0x63, 0x41), (0x67, 0x51),
        // JIS «ろ» (International 1), present in the F99 Pro's keymap.
        (0x87, 0x5E),
        // Modifier usages, in case a keymap uses them instead of the bits.
        (0xE0, 0x3B), (0xE1, 0x38), (0xE2, 0x3A), (0xE3, 0x37), (0xE4, 0x3E), (0xE5, 0x3C), (0xE6, 0x3D),
        (0xE7, 0x36),
    ]
    for (usage, code) in table {
        for physical in PhysicalLayout.allCases {
            #expect(HIDUsageMap.keyCode(forUsage: usage, physical: physical) == code,
                    "uso 0x\(String(usage, radix: 16)) \(physical)")
        }
    }
}

/// macOS swaps the key left of 1 (0x35) and the ISO key beside the left ⇧ (0x64) on ISO
/// keyboards: `kVK_ISO_Section` (0x0A) and `kVK_ANSI_Grave` (0x32), as the drawing has them.
@Test func hidGraveAndISOKeyFollowThePhysicalLayout() {
    #expect(HIDUsageMap.keyCode(forUsage: 0x35, physical: .ansi) == 0x32)
    #expect(HIDUsageMap.keyCode(forUsage: 0x64, physical: .ansi) == 0x0A)
    #expect(HIDUsageMap.keyCode(forUsage: 0x35, physical: .iso) == 0x0A)
    #expect(HIDUsageMap.keyCode(forUsage: 0x64, physical: .iso) == 0x32)
}

@Test func hidUnknownUsagesMapToNothing() {
    for usage: UInt8 in [0x00, 0x01, 0x02, 0x03, 0x65, 0x66, 0x6B, 0x80, 0xA5, 0xDF, 0xE8, 0xFF] {
        #expect(HIDUsageMap.keyCode(forUsage: usage, physical: .ansi) == nil, "uso 0x\(String(usage, radix: 16))")
        #expect(HIDUsageMap.keyCode(forUsage: usage, physical: .iso) == nil)
    }
}

/// One bit each: 0x01 Ctrl, 0x02 Shift, 0x04 Alt and 0x08 Cmd on the left; 0x10…0x80 on the right.
@Test func hidModifierBits() {
    let table: [(UInt8, UInt16)] = [(0x01, 0x3B), (0x02, 0x38), (0x04, 0x3A), (0x08, 0x37),
                                    (0x10, 0x3E), (0x20, 0x3C), (0x40, 0x3D), (0x80, 0x36)]
    for (bit, code) in table { #expect(HIDUsageMap.keyCode(forModifier: bit) == code) }
    for combination: UInt8 in [0x00, 0x03, 0x11, 0x81, 0xFF] {
        #expect(HIDUsageMap.keyCode(forModifier: combination) == nil)
    }
    #expect(HIDUsageMap.fnKeyCode == 0x3F)
}

/// Every key of both drawings has a key code, and each one is reachable from a HID usage, a
/// modifier bit or Fn (so no key is dimmed for lack of a translation).
@Test func everyDrawnKeyHasACodeReachableFromHID() {
    for physical in PhysicalLayout.allCases {
        let keys = KeyboardLayout.keys(for: .f99Pro, physical: physical)
        #expect(keys.allSatisfy { $0.keyCode != nil }, "\(physical)")
        var reachable: Set<UInt16> = [HIDUsageMap.fnKeyCode]
        for usage in 0...255 {
            if let code = HIDUsageMap.keyCode(forUsage: UInt8(usage), physical: physical) { reachable.insert(code) }
        }
        for bit in 0..<8 {
            if let code = HIDUsageMap.keyCode(forModifier: UInt8(1 << bit)) { reachable.insert(code) }
        }
        for key in keys {
            #expect(key.keyCode.map(reachable.contains) == true, "\(key.label) \(physical)")
        }
    }
}

/// The drawing's own codes agree with the table: letters, digits, F-keys, arrows and modifiers.
@Test func drawingCodesMatchTheHIDTable() throws {
    let keys = KeyboardLayout.keys(for: .f99Pro, physical: .ansi)
    func code(_ label: String, row: Int) throws -> UInt16 {
        try #require(keys.first { $0.label == label && $0.row == row }?.keyCode, "\(label)")
    }
    for (offset, (letter, _)) in letters.enumerated() {
        let row = "QWERTYUIOP".contains(letter) ? 2 : "ASDFGHJKL".contains(letter) ? 3 : 4
        #expect(try code(String(letter), row: row) == HIDUsageMap.keyCode(forUsage: UInt8(0x04 + offset), physical: .ansi))
    }
    for f in 1...12 {
        #expect(try code("F\(f)", row: 0) == HIDUsageMap.keyCode(forUsage: UInt8(0x39 + f), physical: .ansi))
    }
    #expect(try code("Esc", row: 0) == 0x35)
    #expect(try code("←", row: 5) == 0x7B && code("→", row: 5) == 0x7C && code("↓", row: 5) == 0x7D)
    #expect(try code("↑", row: 4) == 0x7E)
    #expect(try code("Fn", row: 5) == 0x3F)
    #expect(try code("Espacio", row: 5) == 0x31)
    let shifts = keys.filter { $0.label == "⇧" }.sorted { $0.x < $1.x }.map(\.keyCode)
    #expect(shifts == [0x38, 0x3C])
    let controls = keys.filter { $0.label == "⌃" }.sorted { $0.x < $1.x }.map(\.keyCode)
    #expect(controls == [0x3B, 0x3E])
    let commands = keys.filter { $0.label == "⌘" }.sorted { $0.x < $1.x }.map(\.keyCode)
    #expect(commands == [0x37, 0x36])
    #expect(try code("⌥", row: 5) == 0x3A)
}
