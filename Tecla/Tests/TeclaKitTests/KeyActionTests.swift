import Testing
@testable import TeclaKit

/// Every shape of PTM §B, both ways: the value read and the four big-endian bytes it came from.
@Test func keyActionShapesRoundTrip() {
    let shapes: [(UInt32, KeyAction)] = [
        (0x0000_0029, .key(usage: 0x29)),                                        // Esc
        (0x0000_0004, .key(usage: 0x04)),                                        // A
        (0x0001_0000, .modifier(bits: 0x01)),                                    // LCtrl
        (0x0080_0000, .modifier(bits: 0x80)),                                    // RWin
        (0x0004_2B00, .combo(modifiers: 0x04, usage: 0x2B, usageInLowByte: false)),  // Alt+Tab
        (0x0005_4C00, .combo(modifiers: 0x05, usage: 0x4C, usageInLowByte: false)),  // Ctrl+Alt+Supr
        (0x0001_0029, .combo(modifiers: 0x01, usage: 0x29, usageInLowByte: true)),   // Ctrl+Esc
        (0x0004_002B, .combo(modifiers: 0x04, usage: 0x2B, usageInLowByte: true)),   // the Fn layer's Alt+Tab
        (0x0200_00CD, .consumer(usage: 0x00CD)),                                 // play/pause
        (0x0200_0192, .consumer(usage: 0x0192)),                                 // calculator
        (0x0301_0100, .macro(index: 0, count: 1)),                               // PTM §H.2
        (0x0301_FF03, .macro(index: 3, count: 255)),
        (0x0D00_0000, .fn),
        (0x0000_0000, .empty),
    ]
    for (raw, action) in shapes {
        #expect(KeyAction(raw: raw) == action, "0x\(String(raw, radix: 16))")
        #expect(action.raw == raw, "\(action)")
    }
}

/// What Tecla must never write reads as `.other`, and keeps its exact value.
@Test func keyActionOthers() {
    let others: [UInt32] = [
        0x0700_0004, 0x0700_0005, 0x0700_001D, 0x0700_0018,  // «special»: factory reset, BT, system
        0x0803_0200, 0x0800_0002,                             // lighting control
        0x0101_0100, 0x0101_0001,                             // mouse buttons
        0x2000_0000, 0x2100_0001, 0x2200_0102,                // SOCD / MT / TGL
        0x0D01_0000,                                          // Fn1
        0x0302_0100, 0x0304_0100, 0x0301_0000,                // macro modes 2 and 4; a count of 0
        0x0200_0000, 0x02CD_0000, 0x0201_0000,                // consumer: empty, or the other byte order
        0x0000_2B00, 0x0000_0101, 0x0001_0101,                // a usage in byte 1 without a modifier; both bytes
        0xFFFF_FFFF,
    ]
    for raw in others {
        #expect(KeyAction(raw: raw) == .other(raw: raw), "0x\(String(raw, radix: 16))")
        #expect(KeyAction(raw: raw).raw == raw)
    }
}

/// The real layer 0 of the F99 Pro (PTM §E, §G.1).
@Test func keyActionRealLayerZero() throws {
    let block = try #require(KeymapBlock(realF99ProKeymap))
    #expect(block[0] == .key(usage: 0x29))       // Esc, pos 8
    #expect(block[3] == .key(usage: 0x39))       // Caps Lock, pos 20
    #expect(block[5] == .modifier(bits: 0x01))   // LCtrl, pos 28
    #expect(block[59] == .fn)                    // Fn, pos 244
    #expect(block[108] == .other(raw: 0x0700_001D))  // pos 440
    #expect(block[96] == .consumer(usage: 0x0192))   // Calc, pos 392
}

/// The HUB's `keysMap_f87`: 150 values; Tecla offers them all but Fn.
@Test func keyActionCatalogIsTheHUBList() {
    #expect(KeyActionCatalog.hubValues.count == 150)
    #expect(Set(KeyActionCatalog.hubValues).count == 150)
    // In the order the HUB lists them (`for…in` over integer keys: ascending).
    #expect(KeyActionCatalog.hubValues == KeyActionCatalog.hubValues.sorted())
    #expect(KeyActionCatalog.assignable.count == 149)
    #expect(KeyActionCatalog.hubValues.filter { !KeyActionCatalog.assignable.map(\.raw).contains($0) } == [0x0D00_0000])
    #expect(KeyActionCatalog.assignable.map(\.raw) == KeyActionCatalog.hubValues.filter { $0 != 0x0D00_0000 })
    for raw: UInt32 in [0x0004_2B00, 0x0001_1B00, 0x0005_4C00, 0x0001_0029, 0x0200_0192, 0x0200_00CD,
                        0x0000_0029, 0x0000_0039, 0x0001_0000, 0x0000_0064, 0x0000_0065] {
        #expect(KeyActionCatalog.isAssignable(KeyAction(raw: raw)), "0x\(String(raw, radix: 16))")
    }
    for action in KeyActionCatalog.assignable {
        switch action {
        case .other, .fn, .empty, .macro: Issue.record("\(action)")
        default: break
        }
        #expect(action.raw >> 24 == 0x00 || action.raw >> 24 == 0x02, "\(action)")
    }
    for raw: UInt32 in [0x0D00_0000, 0x0000_0000, 0x0700_0004, 0x0700_001D, 0x0803_0200, 0x0101_0100,
                        0x2000_0000, 0x0301_0100, 0x0004_002B, 0x0000_0000] {
        #expect(!KeyActionCatalog.isAssignable(KeyAction(raw: raw)), "0x\(String(raw, radix: 16))")
    }
}
