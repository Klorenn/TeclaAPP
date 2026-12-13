import Testing
@testable import TeclaKit

private let f99Pro = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])
private let h108 = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x03, 0x7C])
private let unknown = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x00, 0x65])
private let listed: [ModelCode] = [
    ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x00, 0xCD]),  // F75
    ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x00, 0x8F]),  // F87
    ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x0B]),  // F87 Pro
    ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x03, 0xE3]),  // F87 Pro
    ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x00, 0xA4]),  // F99
    f99Pro,
]
private let block = (0..<128).map { UInt8(truncatingIfNeeded: $0 &* 3 &+ 1) }
private let palette = (0..<483).map { UInt8(truncatingIfNeeded: $0 &* 5 &+ 2) }
private let perKey = (0..<378).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 9) }
/// Any bytes, with Fn (`0D 00 00 00`) at entry 59 as on the real F99 Pro.
private let keymapBlock: [UInt8] = {
    var block = (0..<504).map { UInt8(truncatingIfNeeded: $0 &* 11 &+ 3) }
    block.replaceSubrange(236..<240, with: [0x0D, 0x00, 0x00, 0x00])
    return block
}()
/// 504 bytes of `fill` with Fn at entry `entry` (or none).
private func keymapFilled(_ fill: UInt8, fnAt entry: Int?) -> [UInt8] {
    var block = [UInt8](repeating: fill, count: 504)
    if let entry { block.replaceSubrange(4 * entry ..< 4 * entry + 4, with: [0x0D, 0x00, 0x00, 0x00]) }
    return block
}
private let keymapTail: [UInt8] = [0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6]
/// PTM §H.2 step 4, literal: «M1» = a↓10, a↑50, b↓10, b↑10, then zeros to 512.
private let h2Page: [UInt8] = [0x04, 0x00, 0x13, 0x00, 0x02, 0x4D, 0x31, 0x00, 0x00, 0x0A, 0x04, 0x80, 0x00, 0x32, 0x04,
                               0x00, 0x00, 0x0A, 0x05, 0x80, 0x00, 0x0A, 0x05] + [UInt8](repeating: 0, count: 489)
private let macroPage = h2Page
/// «M1» of §H.2 and «Copiar» (LMeta↓, c↓, c↑, LMeta↑ 0xFFFFF): directory `08 00 13 00 1B 00 17 00`.
private let twoMacroPage: [UInt8] = [0x08, 0x00, 0x13, 0x00, 0x1B, 0x00, 0x17, 0x00] + Array(h2Page[4..<23])
    + [0x06, 0x43, 0x6F, 0x70, 0x69, 0x61, 0x72, 0x10, 0x00, 0x0A, 0xE3, 0x00, 0x00, 0x0A, 0x06, 0x80, 0x00, 0x0A, 0x06,
       0x9F, 0xFF, 0xFF, 0xE3] + [UInt8](repeating: 0, count: 462)
/// One macro «A» of 15 taps of `a`: 4 + 1 + 1 + 120 = 126 bytes.
private let fullPage: [UInt8] = [0x04, 0x00, 0x7A, 0x00, 0x01, 0x41]
    + Array(repeating: [0x00, 0x00, 0x0A, 0x04, 0x80, 0x00, 0x0A, 0x04], count: 15).flatMap { $0 }
    + [UInt8](repeating: 0, count: 386)
/// The same with the name «AB»: 127 bytes, canonical in every other way.
private let overPage: [UInt8] = [0x04, 0x00, 0x7B, 0x00, 0x02, 0x41, 0x42]
    + Array(repeating: [0x00, 0x00, 0x0A, 0x04, 0x80, 0x00, 0x0A, 0x04], count: 15).flatMap { $0 }
    + [UInt8](repeating: 0, count: 385)
private let emptyMacroPage = [UInt8](repeating: 0, count: 512)

/// 520 bytes: 0x06, then `head`, then zeros.
private func frame(_ head: [UInt8]) -> [UInt8] {
    [0x06] + head + [UInt8](repeating: 0, count: 519 - head.count)
}

@Test func cableListsAreFixedLiterals() {
    #expect(CableSafetyGate.allowedCommands == [0x82, 0x87, 0x84, 0x8A, 0x04, 0x0A, 0x86, 0x83, 0x06, 0x03, 0x85, 0x05])
    #expect(CableSafetyGate.commandsWithoutIdentity == [0x82])
    #expect(CableSafetyGate.commandsForAnyKnownModel == [0x87])
    #expect(CableSafetyGate.writableModels == [.f75, .f87, .f87Pro, .f99, .f99Pro])
}

/// The twelve exact shapes pass for every listed model; identity also without identity, and the
/// battery for any model in the catalog.
@Test func cableExactShapesPass() throws {
    let all: [CableRequest] = [.identity, .battery, .readLighting, .readPalette, .writeLighting(block), .writePalette(palette),
                               .readPerKey, .readKeymap, .writePerKey(perKey),
                               .writeKeymap(block: keymapBlock, tail: keymapTail), .readMacros,
                               .writeMacros(macroPage), .writeMacros(emptyMacroPage)]
    for code in listed {
        for request in all { try CableSafetyGate.check(request.bytes, identity: code) }
    }
    for code in [nil, h108, unknown] {
        try CableSafetyGate.check(CableRequest.identity.bytes, identity: code)
    }
    try CableSafetyGate.check(CableRequest.battery.bytes, identity: h108)
    // Literal frames, independent of `CableRequest`.
    try CableSafetyGate.check(frame([0x82, 0x01, 0x00, 0x01, 0x00, 0x06, 0x00]), identity: nil)
    try CableSafetyGate.check(frame([0x87, 0x00, 0x00, 0x01, 0x00, 0x02, 0x00]), identity: h108)
    try CableSafetyGate.check(frame([0x84, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00]), identity: f99Pro)
    try CableSafetyGate.check(frame([0x8A, 0x00, 0x00, 0x01, 0x00, 0xE3, 0x01]), identity: f99Pro)
    try CableSafetyGate.check(frame([0x86, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01]), identity: f99Pro)
    try CableSafetyGate.check(frame([0x83, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01]), identity: f99Pro)
    try CableSafetyGate.check(frame([0x06, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01] + perKey), identity: f99Pro)
    // The keymap write of PTM §H.1: any 504 + 6 bytes at 8…517, then `5A A5`.
    try CableSafetyGate.check(frame([0x03, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01] + keymapBlock + keymapTail + [0x5A, 0xA5]),
                              identity: f99Pro)
    // Any bytes around one Fn entry, at any 4-byte boundary of the block.
    for entry in [0, 59, 125] {
        for fill: UInt8 in [0x00, 0xFF] {
            try CableSafetyGate.check(frame([0x03, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01] + keymapFilled(fill, fnAt: entry)
                                            + [UInt8](repeating: fill, count: 6) + [0x5A, 0xA5]), identity: f99Pro)
        }
    }
    // The macro read and write of PTM §D.1, §D.9 and §H.2: a canonical page, or 512 zeros.
    try CableSafetyGate.check(frame([0x85, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02]), identity: f99Pro)
    try CableSafetyGate.check(frame([0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00] + macroPage), identity: f99Pro)
    try CableSafetyGate.check(frame([0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00] + h2Page), identity: f99Pro)
    try CableSafetyGate.check(frame([0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00]), identity: f99Pro)
    // Two macros (offsets 8 and 27), and a page of exactly 126 bytes.
    try CableSafetyGate.check(frame([0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00] + twoMacroPage), identity: f99Pro)
    try CableSafetyGate.check(frame([0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00] + fullPage), identity: f99Pro)
    // Any value in the 378 colour bytes, 8…385.
    try CableSafetyGate.check(frame([0x06, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01] + [UInt8](repeating: 0xFF, count: 378)),
                              identity: f99Pro)
}

@Test func cableRefusedCommandsLiteral() {
    let refused: [UInt8] = [0x11, 0x08, 0x81, 0x88, 0x89, 0x8B, 0x8E, 0x91,
                            0x9D, 0x9E, 0x9F, 0xA0, 0xA1, 0xA2, 0x0B, 0x0C, 0x0D, 0x02, 0x07, 0x00, 0xFF]
    for command in refused {
        for head in [[command, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00], [command, 0x01, 0x00, 0x01, 0x00, 0x06, 0x00],
                     [command, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01]] {
            #expect(throws: CableSafetyError.cableCommandNotAllowed(command: command)) {
                try CableSafetyGate.check(frame(head), identity: f99Pro)
            }
        }
    }
}

/// Every command byte with each allowed header: only the twelve listed commands can pass, each
/// only with its own header.
@Test(arguments: Array(0...255).map(UInt8.init))
func cableEverythingElseRefused(command: UInt8) {
    let heads: [[UInt8]] = [[0x01, 0x00, 0x01, 0x00, 0x06, 0x00], [0x00, 0x00, 0x01, 0x00, 0x02, 0x00],
                            [0x00, 0x00, 0x01, 0x00, 0x80, 0x00], [0x00, 0x00, 0x01, 0x00, 0xE3, 0x01],
                            [0x00, 0x00, 0x00, 0x00, 0x00, 0x02], [0x00, 0x00, 0x01, 0x00, 0x7A, 0x01],
                            [0x00, 0x00, 0x01, 0x00, 0xF8, 0x01], [0x00, 0x00, 0x01, 0x00, 0x00, 0x02],
                            [0x00, 0x00, 0x01, 0x00, 0x00, 0x00]]
    let allowed: Set<UInt8> = [0x82, 0x87, 0x84, 0x8A, 0x04, 0x0A, 0x86, 0x83, 0x06, 0x03, 0x85, 0x05]
    let ownHead: [UInt8: [UInt8]] = [0x82: heads[0], 0x87: heads[1], 0x84: heads[2], 0x04: heads[2], 0x8A: heads[3],
                                     0x0A: heads[4], 0x86: heads[5], 0x06: heads[5], 0x83: heads[6], 0x03: heads[6],
                                     0x85: heads[7], 0x05: heads[8]]
    for head in heads {
        var bytes = frame([command] + head)
        if command == 0x0A {
            bytes[514] = 0x5A
            bytes[515] = 0xA5
        }
        if command == 0x03 {
            bytes[8] = 0x0D  // an Fn entry
            bytes[518] = 0x5A
            bytes[519] = 0xA5
        }
        let passed = (try? CableSafetyGate.check(bytes, identity: f99Pro)) != nil
        if passed {
            #expect(allowed.contains(command), "0x\(String(command, radix: 16)) pasó")
            #expect(ownHead[command] == head, "0x\(String(command, radix: 16)) pasó con otra cabecera")
        }
    }
    if !allowed.contains(command) {
        #expect(throws: CableSafetyError.cableCommandNotAllowed(command: command)) {
            try CableSafetyGate.check(frame([command] + heads[2]), identity: f99Pro)
        }
    }
}

/// The battery (0x87) only after the keyboard has identified as a model in the catalog: never
/// before the identity, nor for a code Tecla does not know.
@Test func cableGateBatteryNeedsAKnownIdentity() {
    for code in [nil, unknown] {
        #expect(throws: CableSafetyError.modelNotAllowed(command: 0x87)) {
            try CableSafetyGate.check(CableRequest.battery.bytes, identity: code)
        }
    }
}

/// Every command byte with every allowed header, before the identity and with a code Tecla does
/// not know: only the identity request (0x82, with its own header) passes.
@Test(arguments: Array(0...255).map(UInt8.init))
func cableUnidentifiedSweepOnlyIdentityPasses(command: UInt8) {
    let heads: [[UInt8]] = [[0x01, 0x00, 0x01, 0x00, 0x06, 0x00], [0x00, 0x00, 0x01, 0x00, 0x02, 0x00],
                            [0x00, 0x00, 0x01, 0x00, 0x80, 0x00], [0x00, 0x00, 0x01, 0x00, 0xE3, 0x01],
                            [0x00, 0x00, 0x00, 0x00, 0x00, 0x02], [0x00, 0x00, 0x01, 0x00, 0x7A, 0x01],
                            [0x00, 0x00, 0x01, 0x00, 0xF8, 0x01], [0x00, 0x00, 0x01, 0x00, 0x00, 0x02],
                            [0x00, 0x00, 0x01, 0x00, 0x00, 0x00]]
    for code in [nil, unknown] {
        for (index, head) in heads.enumerated() {
            var bytes = frame([command] + head)
            if command == 0x0A {
                bytes[514] = 0x5A
                bytes[515] = 0xA5
            }
            if command == 0x03 {
                bytes[8] = 0x0D
                bytes[518] = 0x5A
                bytes[519] = 0xA5
            }
            let passed = (try? CableSafetyGate.check(bytes, identity: code)) != nil
            #expect(passed == (command == 0x82 && index == 0), "0x\(String(command, radix: 16)) \(String(describing: code))")
        }
    }
}

@Test func cableWrongShapesRefused() {
    var cases: [[UInt8]] = [
        frame([0x82, 0x01, 0x00, 0x01, 0x00, 0x0A, 0x00]),  // the 10-byte identity variant
        frame([0x82, 0x00, 0x00, 0x01, 0x00, 0x06, 0x00]),
        frame([0x82, 0x01, 0x00, 0x01, 0x00, 0x06, 0x00, 0x01]),
        frame([0x87, 0x00, 0x00, 0x01, 0x00, 0x03, 0x00]),
        frame([0x84, 0x00, 0x00, 0x01, 0x00, 0x81, 0x00]),
        frame([0x84, 0x01, 0x00, 0x01, 0x00, 0x80, 0x00]),
        frame([0x84, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00, 0x01]),
        frame([0x8A, 0x00, 0x00, 0x01, 0x00, 0xE3, 0x00]),
        frame([0x04, 0x00, 0x00, 0x00, 0x00, 0x80, 0x00]),
        frame([0x0A, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02]),  // the dead `e3t` variant (total 1)
        frame([0x0A, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02]),  // no 5A A5
        // Per-key read: another length, sub, total, or anything after the header.
        frame([0x86, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x00]),
        frame([0x86, 0x00, 0x00, 0x01, 0x00, 0x79, 0x01]),
        frame([0x86, 0x01, 0x00, 0x01, 0x00, 0x7A, 0x01]),
        frame([0x86, 0x00, 0x00, 0x00, 0x00, 0x7A, 0x01]),
        frame([0x86, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01, 0x01]),
        frame([0x86, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00]),
        // Keymap read: only layer 0 of the normal system (CPT §2.4: LL = layer | system << 2).
        frame([0x83, 0x01, 0x00, 0x01, 0x00, 0xF8, 0x01]),
        frame([0x83, 0x02, 0x00, 0x01, 0x00, 0xF8, 0x01]),
        frame([0x83, 0x04, 0x00, 0x01, 0x00, 0xF8, 0x01]),
        frame([0x83, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x00]),
        frame([0x83, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01]),
        frame([0x83, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01, 0x01]),
        // Per-key write: another length, sub or total.
        frame([0x06, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x00] + perKey),
        frame([0x06, 0x00, 0x00, 0x01, 0x00, 0x7B, 0x01] + perKey),
        frame([0x06, 0x00, 0x00, 0x00, 0x00, 0x7A, 0x01] + perKey),
        frame([0x06, 0x01, 0x00, 0x01, 0x00, 0x7A, 0x01] + perKey),
        frame([0x06, 0x00, 0x00, 0x01, 0x01, 0x7A, 0x01] + perKey),
        frame([0x06, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00] + perKey),
    ]
    var lighting = CableRequest.writeLighting(block).bytes
    lighting[136] = 1  // past the 128-byte block
    cases.append(lighting)
    // Past the 378 colour bytes, up to the end of the frame (no `5A A5`, no trailer).
    let goodPerKey = CableRequest.writePerKey(perKey).bytes
    for index in [386, 387, 450, 514, 515, 519] {
        var bytes = goodPerKey
        bytes[index] = index == 514 ? 0x5A : index == 515 ? 0xA5 : 1
        cases.append(bytes)
    }
    let goodPalette = CableRequest.writePalette(palette).bytes
    for (index, value) in [(491, UInt8(1)), (513, 1), (516, 1), (519, 1), (514, 0xA5), (515, 0x5A)] {
        var bytes = goodPalette
        bytes[index] = value
        cases.append(bytes)
    }
    // Keymap write: base layer of the normal system only (LL = 0), the HUB's exact header, and
    // `5A A5` at 518–519.
    let goodKeymap = CableRequest.writeKeymap(block: keymapBlock, tail: keymapTail).bytes
    for (index, value) in [(2, UInt8(0x01)), (2, 0x02), (2, 0x04), (2, 0x05), (3, 0x01), (4, 0x00), (4, 0x02), (5, 0x01),
                           (6, 0x00), (6, 0x7A), (7, 0x00), (7, 0x02), (518, 0x00), (519, 0x00), (518, 0xA5),
                           (519, 0x5A), (518, 0x5B)] {
        var bytes = goodKeymap
        bytes[index] = value
        cases.append(bytes)
    }
    // The advanced-keys variant of 0x03 (PTM §C.7), and 0x03 without its marker.
    cases.append(frame([0x03, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02] + [UInt8](repeating: 0, count: 510) + [0x5A, 0xA5]))
    cases.append(frame([0x03, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01] + keymapBlock))
    // A block with no `0D 00 00 00` entry at a 4-byte boundary: all zeros, all 0xFF, Fn1 only,
    // Fn off the boundary, or Fn only in the tail.
    var fnOffBoundary = keymapFilled(0x00, fnAt: nil)
    fnOffBoundary.replaceSubrange(9..<13, with: [0x0D, 0x00, 0x00, 0x00])
    var fn1 = keymapFilled(0x00, fnAt: nil)
    fn1.replaceSubrange(236..<240, with: [0x0D, 0x01, 0x00, 0x00])
    for block in [keymapFilled(0x00, fnAt: nil), keymapFilled(0xFF, fnAt: nil), fn1, fnOffBoundary] {
        cases.append(frame([0x03, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01] + block + [0, 0, 0, 0, 0, 0, 0x5A, 0xA5]))
    }
    cases.append(frame([0x03, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01] + keymapFilled(0x00, fnAt: nil)
                       + [0x0D, 0x00, 0x00, 0x00, 0, 0, 0x5A, 0xA5]))
    // Macro read: only the HUB's header, nothing after it.
    cases.append(frame([0x85, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00]))
    cases.append(frame([0x85, 0x00, 0x00, 0x01, 0x00, 0x00, 0x01]))
    cases.append(frame([0x85, 0x01, 0x00, 0x01, 0x00, 0x00, 0x02]))
    cases.append(frame([0x85, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02]))
    cases.append(frame([0x85, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01]))
    cases.append(frame([0x85, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02, 0x01]))
    // Macro write: the HUB's header (length 0), and a page Tecla itself would write.
    for head: [UInt8] in [[0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02], [0x05, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00],
                          [0x05, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00], [0x05, 0x00, 0x00, 0x01, 0x01, 0x00, 0x00],
                          [0x05, 0x00, 0x01, 0x01, 0x00, 0x00, 0x00]] {
        cases.append(frame(head + macroPage))
    }
    for (index, value) in [(8 + 1, UInt8(0x01)), (8 + 2, 0x12), (8 + 9, 0x09), (8 + 10, 0x00), (8 + 7, 0x20),
                           (8 + 23, 0x01), (8 + 126, 0x5A), (519, 0x01), (518, 0xA5)] {
        var bytes = frame([0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00] + macroPage)
        bytes[index] = value
        cases.append(bytes)
    }
    cases.append(frame([0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00] + [UInt8](repeating: 0xFF, count: 512)))
    // The same layout as `fullPage` one byte over the capacity, and the firmware's marker
    // (Tecla tolerates it when reading, never when writing).
    cases.append(frame([0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00] + overPage))
    var marked = twoMacroPage
    marked[126] = 0x5A
    marked[127] = 0xA5
    cases.append(frame([0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00] + marked))
    for bytes in cases {
        #expect(throws: CableSafetyError.frameShapeNotAllowed(command: bytes[1])) {
            try CableSafetyGate.check(bytes, identity: f99Pro)
        }
    }
}

@Test func cableMalformedFrames() {
    let good = CableRequest.identity.bytes
    var wrongID = good
    wrongID[0] = 0x13
    for bytes in [[], Array(good.prefix(519)), good + [0], wrongID, Array(good.dropFirst()) + [0]] {
        #expect(throws: CableSafetyError.malformedFrame) { try CableSafetyGate.check(bytes, identity: f99Pro) }
        #expect(throws: CableSafetyError.malformedFrame) { try CableSafetyGate.checkShape(bytes) }
    }
}

/// Lighting reads, the per-key and keymap reads and the four writes need the cable identity of a
/// model with the HUB effect list.
@Test func cableWritesNeedListedIdentity() {
    for request in [CableRequest.readLighting, .readPalette, .writeLighting(block), .writePalette(palette),
                    .readPerKey, .readKeymap, .writePerKey(perKey), .writeKeymap(block: keymapBlock, tail: keymapTail),
                    .readMacros, .writeMacros(macroPage), .writeMacros(emptyMacroPage)] {
        for code in [nil, h108, unknown] {
            #expect(throws: CableSafetyError.modelNotAllowed(command: request.command)) {
                try CableSafetyGate.check(request.bytes, identity: code)
            }
        }
    }
}
