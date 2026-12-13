import Testing
@testable import TeclaKit

/// A correctly shaped frame for `cmd` (0x88 needs its live-preview shape; a write, its first chunk).
private func canonical(_ cmd: UInt8) -> [UInt8] {
    switch cmd {
    case 0x88: LivePreview.wholeBoard(red: 1, green: 2, blue: 3).encoded()
    case 0x04: ReceiverWrite.lighting(realF99ProBlock, padding: zeroPadding).chunks![0].encoded()
    case 0x09: ReceiverWrite.palettes(realF99ProReceiverPalettes).chunks![0].encoded()
    case 0x02: ReceiverWrite.perKey(realF99ProPerKey).chunks![0].encoded()
    default: ReceiverFrame(command: cmd).encoded()
    }
}
private let writableModels: [KeyboardModel] = [.f75, .f87, .f87Pro, .f99, .f99Pro]
private let readsAndLive: Set<UInt8> = [0x05, 0x4A, 0x41, 0x42, 0x43, 0x44, 0x49, 0x88]
private func raw(_ b: [UInt8]) -> [UInt8] { b + Array(repeating: 0, count: 20 - b.count) }

@Test func unidentifiedOnlyIdentity() throws {
    try SafetyGate.check(Request.identity.encoded(), channel: .receiver, model: nil)
    #expect(throws: SafetyError.commandNotAllowed(command: 0x4A, channel: .receiver)) {
        try SafetyGate.check(Request.battery.encoded(), channel: .receiver, model: nil) }
}
@Test func knownModelReadsAndLive() throws {
    for cmd: UInt8 in [0x05,0x4A,0x41,0x42,0x43,0x44,0x49,0x88] {
        try SafetyGate.check(canonical(cmd), channel: .receiver, model: .f99Pro)
    }
}
@Test(arguments: Array(SafetyGate.neverOnReceiver))
func neverOnReceiverIsRejected(cmd: UInt8) {
    #expect(throws: SafetyError.commandNotAllowed(command: cmd, channel: .receiver)) {
        try SafetyGate.check(ReceiverFrame(command: cmd).encoded(), channel: .receiver, model: .f99Pro) }
}
@Test(arguments: Array(0...255).map(UInt8.init))
func everythingElseRejectedOnReceiver(cmd: UInt8) {
    for model in KeyboardModel.allCases.map(Optional.some) + [nil] {
        let allowed = SafetyGate.allowedCommands(channel: .receiver, model: model)
        let passes = (try? SafetyGate.check(canonical(cmd), channel: .receiver, model: model)) != nil
        #expect(passes == allowed.contains(cmd), "\(cmd) \(String(describing: model))")
        // The lighting writes only for the writable models; nothing else is ever written.
        let writes: Set<UInt8> = model.map(writableModels.contains) == true ? [0x02, 0x04, 0x09] : []
        #expect(passes == (model == nil ? cmd == 0x05 : readsAndLive.contains(cmd) || writes.contains(cmd)))
    }
}
@Test(arguments: Array(0...255).map(UInt8.init))
func nothingOnCableInThisPlan(cmd: UInt8) {
    #expect(throws: SafetyError.self) {
        try SafetyGate.check(ReceiverFrame(command: cmd).encoded(), channel: .cable, model: .f99Pro) }
}
@Test func malformed() {
    var bad = Request.identity.encoded(); bad[19] ^= 1
    #expect(throws: SafetyError.malformedFrame) { try SafetyGate.check(bad, channel: .receiver, model: nil) }
    #expect(throws: SafetyError.malformedFrame) { try SafetyGate.check([0x13, 0x05], channel: .receiver, model: nil) }
}

@Test func listsAreFixedLiterals() {
    #expect(SafetyGate.allowedCommands(channel: .receiver, model: nil) == [0x05])
    #expect(SafetyGate.allowedCommands(channel: .cable, model: nil) == [])
    for m in writableModels {
        #expect(SafetyGate.allowedCommands(channel: .receiver, model: m) == [0x05, 0x4A, 0x41, 0x42, 0x43, 0x44, 0x49, 0x88, 0x02, 0x04, 0x09])
        #expect(SafetyGate.allowedCommands(channel: .cable, model: m) == [])
    }
    #expect(SafetyGate.allowedCommands(channel: .receiver, model: .h108) == [0x05, 0x4A, 0x41, 0x42, 0x43, 0x44, 0x49, 0x88])
    #expect(SafetyGate.writableOnReceiver == [.f75, .f87, .f87Pro, .f99, .f99Pro])
    #expect(SafetyGate.receiverWrites == [0x02, 0x04, 0x09])
    #expect(SafetyGate.neverOnReceiver == [0x01,0x03,0x06,0x07,0x08,0x0A,0x0B,0x45,0x46,0x47,0x48,0x52,0x81,0x8E,0xFC,0xFD,0xFE])
    #expect(SafetyGate.neverOnCable == [0x11,0x81,0x88,0x89,0x8B,0x8E,0x91,0x9D,0x9E,0x9F,0xA0,0xA1,0xA2])
}
@Test func unidentifiedSweepOnlyIdentityPasses() {
    for cmd in 0...255 {
        let ok = (try? SafetyGate.check(ReceiverFrame(command: UInt8(cmd)).encoded(), channel: .receiver, model: nil)) != nil
        #expect(ok == (cmd == 0x05))
    }
}
@Test func factoryResetRejectedForEveryModel() {
    for m: KeyboardModel in [.f75, .f87, .f87Pro, .f99, .f99Pro, .h108] {
        #expect(throws: SafetyError.commandNotAllowed(command: 0x06, channel: .receiver)) {
            try SafetyGate.check(ReceiverFrame(command: 0x06).encoded(), channel: .receiver, model: m) }
    }
}
@Test func exactShapesPass() throws {
    var frames = [Request.identity, Request.battery, Request.read(.keymap, layer: 1),
                  LivePreview.wholeBoard(red: 255, green: 0, blue: 0)]
    frames += Block.allCases.map { Request.read($0) }
    for f in frames { try SafetyGate.check(f.encoded(), channel: .receiver, model: .f99Pro) }
}
@Test func wrongShapesRejected() {
    let cases: [ReceiverFrame] = [
        ReceiverFrame(command: 0x88, sub: 1, payload: [1, 2, 3]),
        ReceiverFrame(command: 0x88, sub: 2, payload: [1, 2, 3, 4]),
        ReceiverFrame(command: 0x88, total: 2, sub: 2, payload: [1, 2, 3]),
        ReceiverFrame(command: 0x44, sub: 1),
        ReceiverFrame(command: 0x41, sub: 2),
        ReceiverFrame(command: 0x05, payload: [1]),
        ReceiverFrame(command: 0x05, total: 0x81),
        ReceiverFrame(command: 0x05, index: 1),
    ]
    for f in cases {
        #expect(throws: SafetyError.frameShapeNotAllowed(command: f.command)) {
            try SafetyGate.check(f.encoded(), channel: .receiver, model: .f99Pro) }
    }
}
@Test func moreMalformed() {
    var wrongID = Request.identity.encoded(); wrongID[0] = 0x12; wrongID[19] = wrongID[19] &- 1
    let long = Request.identity.encoded() + [0]
    let seqs: [[UInt8]] = [[0x05, 0x75], [0x05, 0xC9, 0x60], [0x05, 0x45, 0x45, 0x45, 0x45, 0x45]]
    var all = [wrongID, long]
    for s in seqs { all += [s, raw(s)] }
    for b in all { for ch in [Channel.receiver, .cable] {
        #expect(throws: SafetyError.malformedFrame) { try SafetyGate.check(b, channel: ch, model: .f99Pro) }
    } }
}

/// `chunk` with byte `at` set to `value` and the checksum fixed, so only the shape is wrong.
private func altered(_ chunk: ReceiverFrame, _ changes: [Int: UInt8]) -> [UInt8] {
    var bytes = chunk.encoded()
    for (at, value) in changes { bytes[at] = value }
    bytes[19] = ReceiverFrame.checksum(bytes[0..<19])
    return bytes
}

/// Every chunk of the three writes passes for each writable model and for no other, nor unidentified.
@Test func lightingWritesOnlyForWritableModels() throws {
    let chunks = try #require(ReceiverWrite.lighting(realF99ProBlock, padding: zeroPadding).chunks)
        + #require(ReceiverWrite.palettes(realF99ProReceiverPalettes).chunks)
        + #require(ReceiverWrite.perKey(realF99ProPerKey).chunks)
    for chunk in chunks {
        for model in writableModels { try SafetyGate.check(chunk.encoded(), channel: .receiver, model: model) }
        for model: KeyboardModel? in [.h108, nil] {
            #expect(throws: SafetyError.commandNotAllowed(command: chunk.command, channel: .receiver)) {
                try SafetyGate.check(chunk.encoded(), channel: .receiver, model: model) }
        }
    }
}

/// Anything but the exact chunk shapes is refused: total, index, sub, len, padding, the zeros
/// past the block and the `5A A5`.
@Test func writeChunksOfAnyOtherShapeRejected() throws {
    let led = try #require(ReceiverWrite.lighting(realF99ProBlock, padding: zeroPadding).chunks)
    let pal = try #require(ReceiverWrite.palettes(realF99ProReceiverPalettes).chunks)
    let rgb = try #require(ReceiverWrite.perKey(realF99ProPerKey).chunks)
    let cases: [[UInt8]] = [
        ReceiverFrame(command: 0x02).encoded(),
        altered(rgb[0], [2: 0x1B]),                                // 27 chunks, as aula-f75-hub
        altered(rgb[26], [4: 0x0D]),
        altered(rgb[27], [5: 0x01]),                               // past the 378 bytes: zeros
        altered(rgb[35], [18: 0x01]),
        altered(rgb[36], [4: 0x0E]),                               // last chunk: len 2
        altered(rgb[36], [5: 0x5A]),                               // no signature, all zero
        altered(rgb[36], [7: 0x01]),
        altered(rgb[0], [4: 0x1E]),
        ReceiverFrame(command: 0x04).encoded(),                    // a read-shaped write
        ReceiverFrame(command: 0x09).encoded(),
        altered(led[0], [2: 0x0B]),                                // total
        altered(led[0], [2: 0x8A]),                                // total with the error bit
        altered(led[0], [3: 0x0A]),                                // index past the end
        altered(led[0], [3: 0xFF]),
        altered(led[0], [4: 0x1E]),                                // sub 1
        altered(led[0], [4: 0x0D]),                                // len 13
        altered(led[0], [4: 0x02]),                                // len of the last chunk
        altered(led[9], [4: 0x0E]),                                // last chunk with len 14
        altered(led[9], [4: 0x03]),
        altered(led[9], [5: 0x00]),                                // no 5A A5
        altered(led[9], [6: 0xA4]),
        altered(pal[0], [2: 0x23]),                                // 35 chunks, as aula-f75-hub
        altered(pal[34], [4: 0x07]),                               // the community's last len
        altered(pal[35], [5: 0x01]),                               // the zero chunk
        altered(pal[35], [18: 0xFF]),
        altered(pal[36], [4: 0x0E]),
        altered(pal[36], [5: 0x01]),
        altered(pal[36], [7: 0x00]),                               // no 5A A5
        altered(pal[36], [8: 0x00]),
        altered(pal[36], [9: 0x01]),
        altered(pal[36], [13: 0x01]),                              // past len
        altered(pal[0], [3: 0x25]),
    ]
    for bytes in cases {
        #expect(throws: SafetyError.frameShapeNotAllowed(command: bytes[1])) {
            try SafetyGate.check(bytes, channel: .receiver, model: .f99Pro) }
    }
    // The block's own bytes are free: any colour, any mode.
    try SafetyGate.check(altered(pal[1], [5: 0x12, 18: 0xFE]), channel: .receiver, model: .f99Pro)
    try SafetyGate.check(altered(led[0], [14: 0x01, 15: 0x15]), channel: .receiver, model: .f99Pro)
    try SafetyGate.check(altered(rgb[26], [5: 0xFF, 18: 0x80]), channel: .receiver, model: .f99Pro)
}

/// PRE 4.4: the 12 bytes after `5A A5` in the last 0x04 chunk are the keyboard's own, sent back as
/// read: any value passes there, and only there. `len` 2 and `5A A5` stay fixed, and the padding of
/// every other write stays zero.
@Test func onlyTheLastLightingChunksPaddingIsFree() throws {
    let led = try #require(ReceiverWrite.lighting(realF99ProBlock, padding: zeroPadding).chunks)
    let pal = try #require(ReceiverWrite.palettes(realF99ProReceiverPalettes).chunks)
    let rgb = try #require(ReceiverWrite.perKey(realF99ProPerKey).chunks)
    for position in 7..<19 {
        for value: UInt8 in [0x00, 0x01, 0x5A, 0x80, 0xFF] {
            for model in writableModels {
                try SafetyGate.check(altered(led[9], [position: value]), channel: .receiver, model: model)
            }
            // Never for a model that is not writable, nor unidentified.
            for model: KeyboardModel? in [.h108, nil] {
                #expect(throws: SafetyError.commandNotAllowed(command: 0x04, channel: .receiver)) {
                    try SafetyGate.check(altered(led[9], [position: value]), channel: .receiver, model: model) }
            }
        }
    }
    let nonzero = try #require(ReceiverWrite.lighting(realF99ProBlock, padding: (1...12).map { UInt8($0) }).chunks)
    try SafetyGate.check(nonzero[9].encoded(), channel: .receiver, model: .f99Pro)
    // With any padding: still `len` 2, `5A A5`, total 10, index 9, sub 0.
    for changes: [Int: UInt8] in [[4: 0x0E], [4: 0x03], [4: 0x12], [5: 0x00], [6: 0xA4], [2: 0x0B], [3: 0x0A]] {
        #expect(throws: SafetyError.frameShapeNotAllowed(command: 0x04)) {
            try SafetyGate.check(altered(nonzero[9], changes), channel: .receiver, model: .f99Pro) }
    }
    // Nowhere else: the padding of the last 0x09 and 0x02 chunks is zero (their other chunks have none).
    for position in 13..<19 {
        #expect(throws: SafetyError.frameShapeNotAllowed(command: 0x09)) {
            try SafetyGate.check(altered(pal[36], [position: 0x01]), channel: .receiver, model: .f99Pro) }
    }
    for position in 7..<19 {
        #expect(throws: SafetyError.frameShapeNotAllowed(command: 0x02)) {
            try SafetyGate.check(altered(rgb[36], [position: 0x01]), channel: .receiver, model: .f99Pro) }
    }
    // A keymap or macro write shaped like that chunk never passes.
    for command: UInt8 in [0x01, 0x03, 0x06, 0x07, 0x0B, 0x8E] {
        #expect(throws: SafetyError.commandNotAllowed(command: command, channel: .receiver)) {
            try SafetyGate.check(altered(nonzero[9], [1: command]), channel: .receiver, model: .f99Pro) }
    }
}

/// Keymap (0x01) and macro (0x03) writes never pass, whatever the shape or the model; neither do
/// the factory reset, 0x07, 0x0B or 0x8E.
@Test func keymapAndMacroWritesNeverPass() throws {
    let chunks = try #require(ReceiverWrite.lighting(realF99ProBlock, padding: zeroPadding).chunks)
        + #require(ReceiverWrite.palettes(realF99ProReceiverPalettes).chunks)
        + #require(ReceiverWrite.perKey(realF99ProPerKey).chunks)
    for command: UInt8 in [0x01, 0x03, 0x06, 0x07, 0x0B, 0x8E] {
        for chunk in chunks {
            for model in KeyboardModel.allCases.map(Optional.some) + [nil] {
                #expect(throws: SafetyError.commandNotAllowed(command: command, channel: .receiver)) {
                    try SafetyGate.check(altered(chunk, [1: command]), channel: .receiver, model: model) }
            }
        }
    }
}
