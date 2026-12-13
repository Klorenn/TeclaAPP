import Testing
@testable import TeclaKit

/// Key `code` pressed (`down`) or released, then `delay`.
private func key(_ code: UInt8, _ down: Bool, _ delay: UInt32 = 10) -> MacroEvent {
    MacroEvent(kind: .key, down: down, code: code, delay: delay)
}

private func modifier(_ code: UInt8, _ down: Bool, _ delay: UInt32 = 10) -> MacroEvent {
    MacroEvent(kind: .modifier, down: down, code: code, delay: delay)
}

/// PTM §H.2: «M1» = a↓10, a↑50, b↓10, b↑10.
private func m1() throws -> Macro {
    try Macro(name: "M1", events: [key(0x04, true), key(0x04, false, 50), key(0x05, true), key(0x05, false)])
}

private let m1Page: [UInt8] = [0x04, 0x00, 0x13, 0x00, 0x02, 0x4D, 0x31, 0x00, 0x00, 0x0A, 0x04, 0x80, 0x00, 0x32, 0x04,
                               0x00, 0x00, 0x0A, 0x05, 0x80, 0x00, 0x0A, 0x05]
    + [UInt8](repeating: 0, count: 512 - 23)

// MARK: - Bytes

/// The page of PTM §H.2 step 4, byte for byte.
@Test func macroPageMatchesTheProtocolExample() throws {
    let page = try MacroPage(macros: [try m1()])
    #expect(page.bytes == m1Page)
    #expect(page.bytes.count == MacroPage.byteCount)
    #expect(page.usedBytes == 23)
    #expect(MacroPage.parse(m1Page) == page)
}

/// Two macros: offsets 8 and 8 + the size of the first, u16 LE; each body `[L][name][events]`.
@Test func macroPageTwoMacros() throws {
    let second = try Macro(name: "Copiar", events: [modifier(0xE3, true), key(0x06, true), key(0x06, false),
                                                    modifier(0xE3, false, 0xFFFFF)])
    let page = try MacroPage(macros: [try m1(), second])
    let bytes = page.bytes
    #expect(Array(bytes[0..<8]) == [0x08, 0x00, 0x13, 0x00, 0x1B, 0x00, 0x17, 0x00])
    #expect(Array(bytes[8..<27]) == Array(m1Page[4..<23]))
    #expect(Array(bytes[27..<50]) == [0x06, 0x43, 0x6F, 0x70, 0x69, 0x61, 0x72,
                                      0x10, 0x00, 0x0A, 0xE3, 0x00, 0x00, 0x0A, 0x06, 0x80, 0x00, 0x0A, 0x06,
                                      0x9F, 0xFF, 0xFF, 0xE3])
    #expect(bytes[50...].allSatisfy { $0 == 0 })
    #expect(page.usedBytes == 50)
    #expect(MacroPage.parse(bytes) == page)
    #expect(MacroPage.parse(bytes)?.macros.map(\.name) == ["M1", "Copiar"])
}

/// `[(F << 4) | delay >> 16, delay >> 8, delay, code]`, F = 0/8 key, 1/9 modifier (PTM §D.4).
@Test func macroEventEncoding() {
    #expect(key(0x04, true).bytes == [0x00, 0x00, 0x0A, 0x04])
    #expect(key(0x04, false, 50).bytes == [0x80, 0x00, 0x32, 0x04])
    #expect(modifier(0xE1, true, 0x12345).bytes == [0x11, 0x23, 0x45, 0xE1])
    #expect(modifier(0xE1, false, 0xFFFFF).bytes == [0x9F, 0xFF, 0xFF, 0xE1])
}

/// 512 zeros: empty, and an empty page; `MacroPage(macros: [])` is those zeros.
@Test func macroPageEmpty() throws {
    let zeros = [UInt8](repeating: 0, count: 512)
    #expect(MacroPage.isEmpty(zeros))
    #expect(MacroPage.parse(zeros) == (try MacroPage(macros: [])))
    #expect(try MacroPage(macros: []).bytes == zeros)
    #expect(try MacroPage(macros: []).usedBytes == 0)
    #expect(!MacroPage.isEmpty(m1Page))
    #expect(!MacroPage.isEmpty(Array(zeros.prefix(511))))
    #expect(!MacroPage.isEmpty(zeros + [0]))
}

/// Anything Tecla would not have written is `nil`: garbage, other sizes, a valid but
/// non-canonical layout (offsets the HUB wrote with one byte, bytes after the last macro,
/// unknown event types, a name with a zero), and pages that break the limits.
@Test func macroPageParseIsStrict() throws {
    let zeros = [UInt8](repeating: 0, count: 512)
    var cases: [[UInt8]] = [
        [UInt8](repeating: 0xFF, count: 512),
        (0..<512).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 1) },
        Array(m1Page.prefix(511)), m1Page + [0], [],
    ]
    func changed(_ index: Int, to value: UInt8, in page: [UInt8] = m1Page) -> [UInt8] {
        var copy = page
        copy[index] = value
        return copy
    }
    cases.append(changed(0, to: 0x05))           // directory size not a multiple of 4
    cases.append(changed(1, to: 0x01))           // offset 260
    cases.append(changed(2, to: 0x12))           // size one short
    cases.append(changed(2, to: 0x14))           // size one long
    cases.append(changed(4, to: 0x03))           // name length
    cases.append(changed(5, to: 0x00))           // a zero in the name
    cases.append(changed(5, to: 0xC3))           // not ASCII
    cases.append(changed(7, to: 0x20))           // event type 2 (mouse)
    cases.append(changed(7, to: 0x30))           // event type 3
    cases.append(changed(10, to: 0x00))          // key code 0 (MetaRight in the HUB)
    cases.append(changed(10, to: 0xE7))          // a key event with a code outside the table
    cases.append(changed(9, to: 0x09))           // delay 9
    cases.append(changed(23, to: 0x01))          // a byte after the last macro
    cases.append(changed(511, to: 0x01))
    cases.append(changed(126, to: 0x5A, in: changed(127, to: 0xA5)))  // firmware marker (PTM §D.14)
    // Unbalanced: b↑ turned into b↓.
    cases.append(changed(19, to: 0x00))
    // Two macros with the second's offset written with one byte (the HUB's carry bug, PTM §D.11).
    let two = try MacroPage(macros: [try m1(), try Macro(name: "M2", events: [key(0x06, true), key(0x06, false)])]).bytes
    #expect(MacroPage.parse(two) != nil)
    cases.append(changed(5, to: 0x01, in: two))
    // Five directory entries.
    var five = zeros
    five[0] = 20
    cases.append(five)
    for bytes in cases {
        #expect(MacroPage.parse(bytes) == nil, "\(Array(bytes.prefix(12)))")
    }
}

/// Every page that parses writes back the very same bytes.
@Test func macroPageRoundTrips() throws {
    let macros = [
        try m1(),
        try Macro(name: "x", events: [modifier(0xE0, true), modifier(0xE6, true), key(0x65, true),
                                      key(0x65, false), modifier(0xE6, false), modifier(0xE0, false)]),
        try Macro(name: "12345678", events: [key(0x29, true, 0xFFFFF), key(0x29, false, 10)]),
    ]
    for count in 0...macros.count {
        let page = try MacroPage(macros: Array(macros.prefix(count)))
        #expect(MacroPage.parse(page.bytes) == page)
        #expect(page.macros == Array(macros.prefix(count)))
    }
}

// MARK: - Limits

@Test func macroLimits() throws {
    let tap = [key(0x04, true), key(0x04, false)]
    let small = try Macro(name: "A", events: tap)
    #expect(throws: MacroError.tooManyMacros) {
        try MacroPage(macros: (1...5).map { try Macro(name: "M\($0)", events: tap) })
    }
    _ = try MacroPage(macros: (1...4).map { try Macro(name: "M\($0)", events: tap) })
    // 4 + 1 + 1 + 4·30 = 126 fits; 4·31 more does not.
    let fits = try Macro(name: "A", events: Array(repeating: tap, count: 15).flatMap { $0 })
    #expect(try MacroPage(macros: [fits]).usedBytes == 126)
    let long = try Macro(name: "AB", events: Array(repeating: tap, count: 15).flatMap { $0 })
    #expect(throws: MacroError.tooLong(used: 127)) { try MacroPage(macros: [long]) }
    #expect(throws: MacroError.tooLong(used: 8 + 10 + 122)) {
        try MacroPage(macros: [small, try Macro(name: "B", events: Array(repeating: tap, count: 15).flatMap { $0 })])
    }
    #expect(MacroPage.safeCapacity == 126 && MacroPage.maxMacros == 4 && MacroPage.byteCount == 512)

    for name in ["", "123456789", "Mañana", "M\u{0}", "M\n", "😀"] {
        #expect(throws: MacroError.badName, "\(name)") { try Macro(name: name, events: tap) }
    }
    for name in ["M", "12345678", "a b", "~!"] { _ = try Macro(name: name, events: tap) }
    // Two macros with the same name: the HUB finds macros by name (PTM §D.7).
    #expect(throws: MacroError.badName) { try MacroPage(macros: [small, small]) }

    #expect(throws: MacroError.badEvent(index: 1)) { try Macro(name: "A", events: [key(0x04, true), key(0x04, false, 9)]) }
    #expect(throws: MacroError.badEvent(index: 0)) { try Macro(name: "A", events: [key(0x04, true, 0x100000), key(0x04, false)]) }
    #expect(throws: MacroError.badEvent(index: 0)) { try Macro(name: "A", events: [key(0x00, true), key(0x00, false)]) }
    #expect(throws: MacroError.badEvent(index: 0)) { try Macro(name: "A", events: []) }
    // Codes outside the HUB's table: 0x32, 0x64, modifiers as keys, a modifier code out of E0…E6.
    for code: UInt8 in [0x01, 0x03, 0x32, 0x64, 0x66, 0xE0, 0xE7, 0xFF] {
        #expect(throws: MacroError.badEvent(index: 0), "\(code)") { try Macro(name: "A", events: [key(code, true), key(code, false)]) }
    }
    for code: UInt8 in [0x04, 0xDF, 0xE7, 0x00] {
        #expect(throws: MacroError.badEvent(index: 0), "\(code)") {
            try Macro(name: "A", events: [modifier(code, true), modifier(code, false)])
        }
    }
    _ = try Macro(name: "A", events: [key(0x04, true, 10), key(0x04, false, 0xFFFFF)])

    #expect(throws: MacroError.unbalanced) { try Macro(name: "A", events: [key(0x04, true)]) }
    #expect(throws: MacroError.unbalanced) { try Macro(name: "A", events: [key(0x04, false)]) }
    #expect(throws: MacroError.unbalanced) { try Macro(name: "A", events: [key(0x04, false), key(0x04, true)]) }
    #expect(throws: MacroError.unbalanced) {
        try Macro(name: "A", events: [key(0x04, true), key(0x04, true), key(0x04, false), key(0x04, false)])
    }
    #expect(throws: MacroError.unbalanced) { try Macro(name: "A", events: [modifier(0xE1, true), key(0x04, true), key(0x04, false)]) }
    // A key and a modifier event are different things to balance.
    #expect(throws: MacroError.badEvent(index: 0)) { try Macro(name: "A", events: [key(0xE1, true), modifier(0xE1, false)]) }
}

/// The modifier codes of macro events are the HUB's table `Ti`: HID order, E0…E6, no E7.
@Test func macroModifierCodes() {
    #expect(MacroEvent.modifierCodes == [0xE0, 0xE1, 0xE2, 0xE3, 0xE4, 0xE5, 0xE6])
    #expect(MacroEvent.keyCodes.count == 96)
    #expect(MacroEvent.keyCodes == Set((0x04...0x63).map(UInt8.init)).subtracting([0x32]).union([0x65]))
}

// MARK: - Plan

/// Key entries pointing at macro `index`: `03 01 01 II` (mode 1, once).
private func pointing(_ keymap: [UInt8], key: Int, at index: UInt8, mode: UInt8 = 1) -> [UInt8] {
    var copy = keymap
    copy.replaceSubrange(4 * key ..< 4 * key + 4, with: [0x03, mode, 0x01, index])
    return copy
}

@Test func macroPlanReferences() throws {
    var map = pointing(realF99ProKeymap, key: 60, at: 1)
    map = pointing(map, key: 3, at: 0, mode: 4)
    let block = try #require(KeymapBlock(map))
    #expect(MacroPlan.references(in: block).map { [$0.key, $0.macro] } == [[3, 0], [60, 1]])
}

@Test func macroPlanCheck() throws {
    let tap = [key(0x04, true), key(0x04, false)]
    let a = try Macro(name: "A", events: tap)
    let b = try Macro(name: "B", events: tap)
    let c = try Macro(name: "C", events: tap)
    let a2 = try Macro(name: "A", events: tap + tap)
    let x = try Macro(name: "X", events: tap)
    let plain = try #require(KeymapBlock(realF99ProKeymap))
    let onB = try #require(KeymapBlock(pointing(realF99ProKeymap, key: 60, at: 1)))
    let onC = try #require(KeymapBlock(pointing(realF99ProKeymap, key: 60, at: 2)))
    func page(_ macros: [Macro]) throws -> MacroPage { try MacroPage(macros: macros) }

    // Free edits: add at the end, edit or rename in place, delete the last.
    try MacroPlan.check(try page([a, b, c]), replacing: try page([a, b]), keymap: onB)
    try MacroPlan.check(try page([a2, b]), replacing: try page([a, b]), keymap: onB)
    try MacroPlan.check(try page([a, x]), replacing: try page([a, b]), keymap: onB)
    try MacroPlan.check(try page([a, b]), replacing: try page([a, b, c]), keymap: onB)
    try MacroPlan.check(try page([]), replacing: try page([a]), keymap: plain)
    // A referenced macro that would disappear.
    #expect(throws: MacroError.inUse(index: 1)) { try MacroPlan.check(try page([a]), replacing: try page([a, b]), keymap: onB) }
    #expect(throws: MacroError.inUse(index: 1)) { try MacroPlan.check(try page([]), replacing: try page([a, b]), keymap: onB) }
    // ... or move.
    #expect(throws: MacroError.inUse(index: 1)) { try MacroPlan.check(try page([b, a]), replacing: try page([a, b]), keymap: onB) }
    // A key pointing at a macro that does not exist would start running a new one.
    #expect(throws: MacroError.inUse(index: 1)) { try MacroPlan.check(try page([a, b]), replacing: try page([a]), keymap: onB) }
    // Only the last can be deleted.
    #expect(throws: MacroError.notLast) { try MacroPlan.check(try page([a, c]), replacing: try page([a, b, c]), keymap: plain) }
    #expect(throws: MacroError.notLast) { try MacroPlan.check(try page([b]), replacing: try page([a, b]), keymap: plain) }
    // A moved macro that a key uses is reported as in use first.
    #expect(throws: MacroError.inUse(index: 2)) { try MacroPlan.check(try page([a, c]), replacing: try page([a, b, c]), keymap: onC) }
}

// MARK: - Frames

/// PTM §D.1 and §D.9: `06 85 00 00 01 00 00 02` + zeros; `06 05 00 00 01 00 00 00` + the 512 bytes
/// (length field 0, no `5A A5`). A page of another size gives 520 zeros.
@Test func macroFrames() throws {
    #expect(CableRequest.readMacros.bytes == [0x06, 0x85, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02] + [UInt8](repeating: 0, count: 512))
    #expect(CableRequest.readMacros.command == 0x85)
    #expect(CableRequest.writeMacros(m1Page).bytes == [0x06, 0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00] + m1Page)
    #expect(CableRequest.writeMacros(m1Page).command == 0x05)
    #expect(CableRequest.macroPageLength == 512)
    for wrong in [Array(m1Page.prefix(511)), m1Page + [0], []] {
        #expect(!CableRequest.writeMacros(wrong).hasValidPayload)
        #expect(CableRequest.writeMacros(wrong).bytes == [UInt8](repeating: 0, count: 520))
    }
}

// MARK: - Capacity and the firmware's marker

/// Directory + one macro, laid out as Tecla would, whatever its size (bypasses `safeCapacity`).
func rawPage(_ macro: Macro) -> [UInt8] {
    let body = macro.bytes
    let used = [4, 0, UInt8(body.count & 0xFF), UInt8(body.count >> 8)] + body
    return used + [UInt8](repeating: 0, count: 512 - used.count)
}

private func taps(_ count: Int) -> [MacroEvent] {
    Array(repeating: [key(0x04, true), key(0x04, false)], count: count).flatMap { $0 }
}

/// 126 bytes parse and round-trip; the same layout at 127 bytes is not a page Tecla writes.
@Test func macroPageParseAtTheCapacity() throws {
    let fits = rawPage(try Macro(name: "A", events: taps(15)))
    #expect(fits[125] != 0 && fits[126...].allSatisfy { $0 == 0 })
    #expect(MacroPage.parse(fits)?.usedBytes == 126 && MacroPage.parse(fits)?.bytes == fits)
    let over = rawPage(try Macro(name: "AB", events: taps(15)))
    #expect(over[126] != 0)
    #expect(MacroPage.parse(over) == nil && MacroPage.read(over) == nil)
}

/// A page whose bytes 126–127 are `5A A5` and that is Tecla's once they are zeroed counts as that
/// page when read (`read`, `isEmpty`); `parse` (what may be written) stays strict.
@Test func macroPageReadToleratesTheMarker() throws {
    func stamped(_ page: [UInt8]) -> [UInt8] {
        var copy = page
        copy[126] = 0x5A
        copy[127] = 0xA5
        return copy
    }
    let m1 = try MacroPage(macros: [try m1()])
    #expect(MacroPage.read(stamped(m1.bytes)) == m1)
    #expect(MacroPage.read(m1.bytes) == m1)
    #expect(MacroPage.parse(stamped(m1.bytes)) == nil)
    #expect(MacroPage.withoutMarker(stamped(m1.bytes)) == m1.bytes)
    let zeros = [UInt8](repeating: 0, count: 512)
    let none = try MacroPage(macros: [])
    #expect(MacroPage.isEmpty(stamped(zeros)) && MacroPage.read(stamped(zeros)) == none)
    // Only exactly `5A A5`, only there.
    var other = m1.bytes
    other[126] = 0xA5
    other[127] = 0x5A
    #expect(MacroPage.read(other) == nil && MacroPage.withoutMarker(other) == other)
    var half = m1.bytes
    half[126] = 0x5A
    var halfZeros = zeros
    halfZeros[126] = 0x5A
    #expect(MacroPage.read(half) == nil && !MacroPage.isEmpty(halfZeros))
    var elsewhere = m1.bytes
    elsewhere[200] = 0x5A
    elsewhere[201] = 0xA5
    #expect(MacroPage.read(elsewhere) == nil)
    // A 126-byte page has its last byte at 125: the marker never hides a byte of it.
    let full = rawPage(try Macro(name: "A", events: taps(15)))
    #expect(MacroPage.read(stamped(full))?.bytes == full)
    #expect(MacroPage.read(Array(stamped(zeros).prefix(511))) == nil)
}
