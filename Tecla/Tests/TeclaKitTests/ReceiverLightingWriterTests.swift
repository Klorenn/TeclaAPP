import Foundation
import Testing
@testable import TeclaKit

private func makeWriter(_ keyboard: FakeReceiverKeyboard, _ clock: VirtualClock,
                        root: URL = temporaryBackupRoot()) -> ReceiverLightingWriter {
    ReceiverLightingWriter(link: keyboard, backups: BackupStore(root: root), clock: clock)
}

private func makeKeyboard() -> (VirtualClock, URL, FakeReceiverKeyboard) {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    return (clock, root, FakeReceiverKeyboard(clock: clock, backupRoot: root))
}

/// «Estático», single colour, levels as stored (PRE §9.1).
private let estatico = LightingChange(mode: 1, brightness: nil, speed: nil, multicolor: false)
private let blue: (UInt8, UInt8, UInt8) = (0x00, 0x46, 0xFF)
private let red: (UInt8, UInt8, UInt8) = (0xFF, 0x00, 0x00)

private func hex(_ text: String) -> [UInt8] { text.split(separator: " ").map { UInt8($0, radix: 16)! } }

/// The names of the backup folders under `root`.
private func backupFolders(_ root: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
}

/// The whole save on the virtual clock: reads, backup, 10 + 37 chunks 50 ms apart (the first one
/// waits for the keys), 500 ms, reread; the keyboard ends with exactly what was planned.
@Test func receiverSaveOrderAndTiming() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let writer = makeWriter(keyboard, clock, root: root)
    let receipt = try await writer.apply(estatico, color: blue)

    let led = (0..<10).map { FakeReceiverKeyboard.Call.write(0x04, index: UInt8($0)) }
    let pal = (0..<37).map { FakeReceiverKeyboard.Call.write(0x09, index: UInt8($0)) }
    #expect(keyboard.calls == [.read(0x44), .read(0x49)] + led + pal + [.read(0x44), .read(0x49)])
    let times = keyboard.entries.map(\.at)
    #expect(times[0...1] == [.zero, .zero])
    #expect(Array(times[2..<49]) == (0..<47).map { .milliseconds(50 * $0) })
    #expect(times[49...] == [.milliseconds(2800), .milliseconds(2800)])  // 2300 + 500
    // Only the first chunk waits for the keys.
    #expect(keyboard.entries.filter(\.waitedForKeys).map(\.call) == [.read(0x44), .read(0x49), .write(0x04, index: 0)] + [.read(0x44), .read(0x49)])

    // First and last frame of the save (PRE §9.1, with the blue in the palettes).
    #expect(keyboard.frames.first == hex("13 04 0A 00 0E 00 03 03 02 00 00 04 04 07 00 01 20 01 00 68"))
    #expect(keyboard.frames.last == hex("13 09 25 24 08 00 00 5A A5 00 00 00 00 00 00 00 00 00 00 6C"))

    var expectedBlock = realF99ProBlock
    expectedBlock[10] = 0x01
    expectedBlock[59] = 0x30
    var expectedPalettes = realF99ProReceiverPalettes
    expectedPalettes[21...23] = [0x00, 0x46, 0xFF]
    #expect(keyboard.block == expectedBlock)
    #expect(keyboard.palettes == expectedPalettes)
    #expect(receipt.lighting == ReceiverLighting(block: expectedBlock, palettes: expectedPalettes))
    #expect(receipt.wroteAnything)
}

/// The exact frames of «Estático» on the real block, the colour already red: only the ten 0x04
/// chunks, the first and last as in PRE §9.1.
@Test func receiverStaticRedWritesOnlyTheBlock() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let receipt = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: red)
    #expect(keyboard.writtenCommands == Array(repeating: 0x04, count: 10))
    #expect(keyboard.frames.first == hex("13 04 0A 00 0E 00 03 03 02 00 00 04 04 07 00 01 20 01 00 68"))
    #expect(keyboard.frames.last == hex("13 04 0A 09 02 5A A5 00 00 00 00 00 00 00 00 00 00 00 00 2B"))
    #expect(keyboard.calls.suffix(2) == [.write(0x04, index: 9), .read(0x44)])  // the palettes, read, did not change
    #expect(receipt.lighting.palettes == realF99ProReceiverPalettes)
}

/// The backup holds what the keyboard had, and exists before the first chunk (not before).
@Test func receiverBackupBeforeTheFirstWrite() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let receipt = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: blue)
    let entries = keyboard.entries
    #expect(entries[0...1].allSatisfy { $0.backups == 0 })
    #expect(entries[2...].allSatisfy { $0.backups == 1 })
    let folder = try #require(receipt.backup)
    #expect(backupFolders(root) == [folder.lastPathComponent])
    #expect(folder.lastPathComponent.hasSuffix("-f99Pro-receptor"))
    #expect(try Data(contentsOf: folder.appendingPathComponent("lighting.bin")) == Data(realF99ProBlock))
    #expect(try Data(contentsOf: folder.appendingPathComponent("palettes.bin")) == Data(realF99ProReceiverPalettes))
    let manifest = try #require(try BackupStore(root: root).list().first)
    #expect(manifest.channel == "receptor")
    #expect(manifest.blocks == ["lighting", "palettes"])
}

/// A save without a colour reads and backs up only the block.
@Test func receiverModeOnlySkipsThePalettes() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let receipt = try await makeWriter(keyboard, clock, root: root)
        .apply(LightingChange(mode: 0, brightness: nil, speed: nil, multicolor: false), color: blue)
    #expect(keyboard.calls == [.read(0x44)] + (0..<10).map { .write(0x04, index: UInt8($0)) } + [.read(0x44)])
    #expect(receipt.lighting.palettes == nil)
    let folder = try #require(receipt.backup)
    #expect(try BackupStore(root: root).list().first?.blocks == ["lighting"])
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("lighting.bin").path))
}

/// Nothing to change: the reads only, no backup, «Ya estaba así».
@Test func receiverNothingToChangeWritesNothing() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let saved = try #require(LightingSettings.parse(realF99ProBlock))
    let same = LightingChange(mode: saved.mode, brightness: nil, speed: nil, multicolor: saved.multicolor)
    let receipt = try await makeWriter(keyboard, clock, root: root).apply(same, color: red)
    #expect(!receipt.wroteAnything)
    #expect(keyboard.writtenCommands.isEmpty)
    #expect(backupFolders(root).isEmpty)
    // Static and already red: nothing either.
    keyboard.block = try estatico.applied(to: realF99ProBlock)
    let again = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: red)
    #expect(!again.wroteAnything)
    #expect(keyboard.writtenCommands.isEmpty)
    #expect(backupFolders(root).isEmpty)
}

/// A lost echo: the chunk goes again after 80 ms, and the save goes on.
@Test func receiverLostEchoIsResent() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.lostEchoes = [.init(command: 0x04, index: 5): 1]
    _ = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: red)
    let writes = keyboard.entries.filter { if case .write = $0.call { true } else { false } }
    #expect(writes.map(\.call) == (0..<10).flatMap { i -> [FakeReceiverKeyboard.Call] in
        i == 5 ? [.write(0x04, index: 5), .write(0x04, index: 5)] : [.write(0x04, index: UInt8(i))]
    })
    // Sent at 250 ms; no echo within 1 s; again at 1330 ms; the next one 50 ms after its echo.
    #expect(writes[5].at == .milliseconds(250))
    #expect(writes[6].at == .milliseconds(1330))
    #expect(writes[7].at == .milliseconds(1380))
    #expect(writes.allSatisfy { $0.waitedForKeys == ($0.at == .zero) })
}

/// No echo after three resends: the save stops there, with the backup, and reads nothing back.
@Test func receiverNoEchoStopsTheSave() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.lostEchoes = [.init(command: 0x04, index: 3): .max]
    let writer = makeWriter(keyboard, clock, root: root)
    do {
        _ = try await writer.apply(estatico, color: blue)
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(let backup, let reason, let reread) {
        #expect(reason == .noAck)
        #expect(reread == nil)
        #expect(backupFolders(root) == [backup.lastPathComponent])
    }
    let writes = keyboard.entries.filter { if case .write = $0.call { true } else { false } }
    #expect(writes.map(\.call) == [0, 1, 2, 3, 3, 3, 3].map { .write(0x04, index: $0) })
    // 150 ms; +1 s +80 ms; +1 s +160 ms; +1 s +240 ms.
    #expect(writes[3...].map(\.at) == [.milliseconds(150), .milliseconds(1230), .milliseconds(2390), .milliseconds(3630)])
    #expect(keyboard.calls.last == .write(0x04, index: 3))
}

/// An echo with the error bit stops the save at once.
@Test func receiverErrorEchoStopsTheSave() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.errorOn = .init(command: 0x09, index: 2)
    do {
        _ = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: blue)
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(let backup, let reason, let reread) {
        #expect(reason == .deviceError)
        #expect(reread == nil)
        #expect(backupFolders(root) == [backup.lastPathComponent])
    }
    #expect(keyboard.calls.last == .write(0x09, index: 2))
}

/// Read back different: «no confirmado» with what was read, the backup kept, nothing restored.
@Test func receiverMismatchKeepsTheRereadAndRestoresNothing() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.corruptsWrite = 0x04
    do {
        _ = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: blue)
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(let backup, let reason, let reread) {
        #expect(reason == .mismatch)
        #expect(reread == ReceiverLighting(block: keyboard.block, palettes: keyboard.palettes))
        #expect(backupFolders(root) == [backup.lastPathComponent])
    }
    // Ten 0x04 chunks, 37 0x09 chunks, then the reread: nothing after it.
    #expect(keyboard.writtenCommands == Array(repeating: 0x04, count: 10) + Array(repeating: 0x09, count: 37))
    #expect(keyboard.calls.suffix(2) == [.read(0x44), .read(0x49)])
}

/// A keyboard that keeps its bytes is not confirmed either.
@Test func receiverIgnoredWriteIsNotConfirmed() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.ignoresWrites = true
    do {
        _ = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: red)
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(_, let reason, let reread) {
        #expect(reason == .mismatch)
        #expect(reread?.block == realF99ProBlock)
    }
}

/// The reread fails: not confirmed, interrupted.
@Test func receiverFailedRereadIsInterrupted() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.failReadsAfterWrite = SessionError.noResponse
    do {
        _ = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: red)
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(_, let reason, let reread) {
        #expect(reason == .interrupted)
        #expect(reread == nil)
    }
}

/// Typing before the first chunk: nothing written («no se guardó nada»). Once it has begun, the
/// typing does not stop it.
@Test func receiverTypingOnlyHoldsBackTheFirstChunk() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.typing = Duration.zero..<Duration.seconds(60)
    await #expect(throws: ReceiverSaveError.notSavedWhileTyping) {
        try await makeWriter(keyboard, clock, root: root).apply(estatico, color: blue)
    }
    #expect(keyboard.writtenCommands.isEmpty)
    #expect(keyboard.block == realF99ProBlock)

    // Typing from just after the first chunk: the save goes on to the end.
    let (clock2, root2, typingLater) = makeKeyboard()
    typingLater.typing = Duration.milliseconds(1)..<Duration.seconds(60)
    let receipt = try await makeWriter(typingLater, clock2, root: root2).apply(estatico, color: blue)
    #expect(receipt.wroteAnything)
    #expect(typingLater.writtenCommands.count == 47)
}

/// Refused before anything is read or written.
@Test func receiverRefusalsBeforeAnything() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let writer = makeWriter(keyboard, clock, root: root)
    await #expect(throws: ReceiverSaveError.effectNotAllowed(6)) {
        try await writer.apply(LightingChange(mode: 6, brightness: nil, speed: nil, multicolor: false), color: nil)
    }
    await #expect(throws: ReceiverSaveError.settingsOutOfRange) {
        try await writer.apply(LightingChange(mode: 1, brightness: 10, speed: nil, multicolor: false), color: nil)
    }
    keyboard.identityValue = nil
    await #expect(throws: ReceiverSaveError.notIdentified) { try await writer.apply(estatico, color: red) }
    keyboard.identityValue = Identity(code: ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x03, 0x7C]), firmware: [])  // H108
    await #expect(throws: ReceiverSaveError.modelNotSupported) { try await writer.apply(estatico, color: red) }
    await #expect(throws: ReceiverSaveError.modelNotSupported) { try await writer.read() }
    #expect(keyboard.calls.isEmpty)
    #expect(backupFolders(root).isEmpty)
}

/// A LED block without `5A A5`, without its marker, or palettes that are not sound: nothing
/// written, no backup.
@Test func receiverRefusesUnsoundBlocks() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let writer = makeWriter(keyboard, clock, root: root)
    keyboard.block[127] = 0x00
    await #expect(throws: ReceiverSaveError.badBlock) { try await writer.apply(estatico, color: red) }
    keyboard.block = realF99ProBlock
    keyboard.block[56] = 0x00
    keyboard.block[57] = 0x00
    await #expect(throws: ReceiverSaveError.badBlock) { try await writer.apply(estatico, color: red) }
    keyboard.block = realF99ProBlock
    for bad in [[UInt8](repeating: 0xFF, count: 490), [UInt8](repeating: 0x00, count: 490), Array(realF99ProReceiverPalettes.prefix(483))] {
        keyboard.palettes = bad
        await #expect(throws: ReceiverSaveError.badPalette) { try await writer.apply(estatico, color: blue) }
    }
    #expect(keyboard.writtenCommands.isEmpty)
    #expect(backupFolders(root).isEmpty)
}

/// Only 0x04 and 0x09 ever leave, every chunk in the gate's exact shape (the fake checks each),
/// whatever the effect, levels and colour.
@Test func receiverWritesOnlyLightingChunks() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let writer = makeWriter(keyboard, clock, root: root)
    for effect in LightingSummary.knownEffects {
        for multicolor in [false, true] {
            _ = try await writer.apply(LightingChange(mode: effect, brightness: 3, speed: 2, multicolor: multicolor), color: blue)
        }
    }
    #expect(Set(keyboard.writtenCommands) == [0x04, 0x09])
    for frame in keyboard.frames { try SafetyGate.check(frame, channel: .receiver, model: .f99Pro) }
    #expect(keyboard.block[126...127] == [0x5A, 0xA5])
    #expect(keyboard.palettes[483...] == realF99ProReceiverPalettes[483...])  // the model-code tail never changes
}

/// The reads for the window: LED block and palettes, for a writable model only.
@Test func receiverReadsLighting() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let lighting = try await makeWriter(keyboard, clock, root: root).read()
    #expect(lighting == ReceiverLighting(block: realF99ProBlock, palettes: realF99ProReceiverPalettes))
    #expect(keyboard.calls == [.read(0x44), .read(0x49)])
}

// MARK: - Per-key colours

/// Esc red on the real colours.
private func escRed() throws -> PerKeyColors {
    var bytes = realF99ProPerKey
    bytes[0] = 0xFF
    return try #require(PerKeyColors.parse(bytes))
}

/// On another effect: 0x44 and 0x42, the backup, 0x04 to 277, 500 ms, 0x44 again, the 37 0x02
/// chunks 50 ms apart, 500 ms, 0x42 again.
@Test func receiverPerKeySwitchesToCustomThenPaints() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let colors = try escRed()
    let receipt = try await makeWriter(keyboard, clock, root: root).applyPerKey(colors, ensureCustomMode: true)
    let led = (0..<10).map { FakeReceiverKeyboard.Call.write(0x04, index: UInt8($0)) }
    let rgb = (0..<37).map { FakeReceiverKeyboard.Call.write(0x02, index: UInt8($0)) }
    #expect(keyboard.calls == [.read(0x44), .read(0x42)] + led + [.read(0x44)] + rgb + [.read(0x42)])
    let times = keyboard.entries.map(\.at)
    #expect(Array(times[2..<12]) == (0..<10).map { .milliseconds(50 * $0) })
    #expect(times[12] == .milliseconds(950))                                   // 450 + 500
    // The first colour chunk right after the reread (the session keeps its own 50 ms between sends).
    #expect(Array(times[13..<50]) == (0..<37).map { .milliseconds(950 + 50 * $0) })
    #expect(times[50] == .milliseconds(3250))                                  // 2750 + 500
    #expect(keyboard.entries[2...].allSatisfy { $0.backups == 1 })
    #expect(keyboard.entries[0...1].allSatisfy { $0.backups == 0 })
    #expect(keyboard.entries.filter { if case .write = $0.call { $0.waitedForKeys } else { false } }.count == 1)
    // Only bytes 9–10 change; the colours are those of PRE §9.2.
    var custom = realF99ProBlock
    custom[9] = 0x01
    custom[10] = 0x15
    #expect(keyboard.block == custom)
    #expect(keyboard.perKey == colors.bytes)
    #expect(keyboard.frames[10] == hex("13 02 25 00 0E FF 00 00 00 00 00 00 00 00 00 00 00 00 00 47"))
    #expect(keyboard.frames.last == hex("13 02 25 24 02 00 00 00 00 00 00 00 00 00 00 00 00 00 00 60"))
    #expect(receipt.lighting == ReceiverLighting(block: custom, palettes: nil, perKey: colors))
    let folder = try #require(receipt.backup)
    #expect(try BackupStore(root: root).list().first?.blocks == ["lighting", "perKeyRGB"])
    #expect(try Data(contentsOf: folder.appendingPathComponent("perKeyRGB.bin")) == Data(realF99ProPerKey))
    #expect(try Data(contentsOf: folder.appendingPathComponent("lighting.bin")) == Data(realF99ProBlock))
}

@Test func receiverPerKeyOnCustomOnlyPaints() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.block[9] = 0x01
    keyboard.block[10] = 0x15
    _ = try await makeWriter(keyboard, clock, root: root).applyPerKey(try escRed(), ensureCustomMode: true)
    #expect(keyboard.writtenCommands == Array(repeating: 0x02, count: 37))
}

@Test func receiverPerKeyNothingToChange() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.block[9] = 0x01
    keyboard.block[10] = 0x15
    let same = try #require(PerKeyColors.parse(realF99ProPerKey))
    let receipt = try await makeWriter(keyboard, clock, root: root).applyPerKey(same, ensureCustomMode: true)
    #expect(!receipt.wroteAnything)
    #expect(keyboard.calls == [.read(0x44), .read(0x42)])
    #expect(backupFolders(root).isEmpty)
    // Not switching: the same colours on another effect write nothing either.
    keyboard.block = realF99ProBlock
    #expect(!(try await makeWriter(keyboard, clock, root: root).applyPerKey(same, ensureCustomMode: false)).wroteAnything)
    #expect(keyboard.writtenCommands.isEmpty)
}

/// The switch to 277 does not read back: no colour is sent.
@Test func receiverPerKeySwitchMismatchSendsNoColour() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.corruptsWrite = 0x04
    do {
        _ = try await makeWriter(keyboard, clock, root: root).applyPerKey(try escRed(), ensureCustomMode: true)
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(_, let reason, let reread) {
        #expect(reason == .mismatch)
        #expect(reread?.block == keyboard.block)
        #expect(reread?.perKey == PerKeyColors.parse(realF99ProPerKey))
    }
    #expect(keyboard.writtenCommands == Array(repeating: 0x04, count: 10))
    #expect(keyboard.perKey == realF99ProPerKey)
}

@Test func receiverPerKeyColoursMismatch() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.corruptsWrite = 0x02
    do {
        _ = try await makeWriter(keyboard, clock, root: root).applyPerKey(try escRed(), ensureCustomMode: false)
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(let backup, let reason, let reread) {
        #expect(reason == .mismatch)
        #expect(reread?.perKey?.bytes == keyboard.perKey)
        #expect(backupFolders(root) == [backup.lastPathComponent])
    }
    #expect(keyboard.writtenCommands == Array(repeating: 0x02, count: 37))
}

/// A lost echo in the colours: resent, as for the lighting.
@Test func receiverPerKeyNoEchoStops() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.lostEchoes = [.init(command: 0x02, index: 30): .max]
    await #expect(throws: ReceiverSaveError.self) {
        try await makeWriter(keyboard, clock, root: root).applyPerKey(try escRed(), ensureCustomMode: false)
    }
    #expect(keyboard.calls.filter { $0 == .write(0x02, index: 30) }.count == 4)
    #expect(keyboard.calls.last == .write(0x02, index: 30))
}

@Test func receiverPerKeyRefusals() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let writer = makeWriter(keyboard, clock, root: root)
    keyboard.perKey = Array(realF99ProPerKey.prefix(300))
    await #expect(throws: ReceiverSaveError.badPerKey) { try await writer.applyPerKey(try escRed(), ensureCustomMode: true) }
    keyboard.perKey = realF99ProPerKey
    keyboard.block[126] = 0x00
    await #expect(throws: ReceiverSaveError.badBlock) { try await writer.applyPerKey(try escRed(), ensureCustomMode: true) }
    keyboard.block = realF99ProBlock
    keyboard.identityValue = Identity(code: ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x03, 0x7C]), firmware: [])
    await #expect(throws: ReceiverSaveError.modelNotSupported) { try await writer.applyPerKey(try escRed(), ensureCustomMode: true) }
    await #expect(throws: ReceiverSaveError.modelNotSupported) { try await writer.readKeymap() }
    await #expect(throws: ReceiverSaveError.modelNotSupported) { try await writer.readPerKey() }
    #expect(keyboard.writtenCommands.isEmpty)
    #expect(backupFolders(root).isEmpty)
}

/// The keymap is read from 0x41 layer 0, in the cable's 0x83 format: it maps the keys to their
/// colour indices.
@Test func receiverReadsKeymapAndColours() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let writer = makeWriter(keyboard, clock, root: root)
    let keymap = try await writer.readKeymap()
    #expect(keymap == realF99ProKeymap)
    #expect(KeyIndexMap.parse(keymap, physical: .iso) != nil)
    #expect(try await writer.readPerKey() == PerKeyColors.parse(realF99ProPerKey))
    #expect(keyboard.calls == [.read(0x41), .read(0x42)])
}
