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

/// Runs `save` as a task that `handle` can cancel from inside the fake (the save only starts once
/// the handle knows its task).
private func cancellable<T: Sendable>(_ handle: TaskHandle,
                                      _ save: @escaping @Sendable () async throws -> T) -> Task<T, any Error> {
    let (ready, readySink) = AsyncStream.makeStream(of: Void.self)
    let task = Task {
        for await _ in ready { break }
        return try await save()
    }
    handle.set(task)
    readySink.yield()
    return task
}

private func chunk(_ command: UInt8, _ index: UInt8) -> FakeReceiverKeyboard.Chunk { .init(command: command, index: index) }
private func echo(_ command: UInt8, _ sent: Int, _ echoed: Int, error: Bool = false) -> ReceiverBlockEcho {
    ReceiverBlockEcho(command: command, sent: sent, echoed: echoed, deviceError: error)
}

private let led = (0..<10).map { FakeReceiverKeyboard.Call.write(0x04, index: UInt8($0)) }
private let pal = (0..<37).map { FakeReceiverKeyboard.Call.write(0x09, index: UInt8($0)) }
private let rgb = (0..<37).map { FakeReceiverKeyboard.Call.write(0x02, index: UInt8($0)) }

/// The whole save on the virtual clock, paced like the HUB's queue: reads, backup, then the 10
/// chunks of 0x04 and the 37 of 0x09, each sent once and 50 ms after the one before (only the
/// first one waits for the keys); 50 ms after the last one, 500 ms more, and the reread. The
/// keyboard ends with exactly what was planned.
@Test func receiverSaveOrderAndTiming() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let writer = makeWriter(keyboard, clock, root: root)
    let receipt = try await writer.apply(estatico, color: blue)

    #expect(keyboard.calls == [.read(0x44), .read(0x49)] + led + pal + [.read(0x44), .read(0x49)])
    let times = keyboard.entries.map(\.at)
    #expect(times[0...1] == [.zero, .zero])
    #expect(Array(times[2..<49]) == (0..<47).map { .milliseconds(50 * $0) })
    #expect(times[49...] == [.milliseconds(2850), .milliseconds(2850)])  // 2300 + 50 + 500
    // Only the first chunk waits for the keys.
    #expect(keyboard.entries.filter(\.waitedForKeys).map(\.call) == [.read(0x44), .read(0x49), .write(0x04, index: 0)] + [.read(0x44), .read(0x49)])

    // First and last frame of the save, and the last of the LED block (PRE §9.1, with the blue
    // in the palettes).
    #expect(keyboard.frames.first == hex("13 04 0A 00 0E 00 03 03 02 00 00 04 04 07 00 01 20 01 00 68"))
    #expect(keyboard.frames[9] == hex("13 04 0A 09 02 5A A5 00 00 00 00 00 00 00 00 00 00 00 00 2B"))
    #expect(keyboard.frames[10] == hex("13 09 25 00 0E FF 00 00 00 FF 00 00 00 FF FF FF 00 FF 00 49"))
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
    #expect(receipt.echoes == [echo(0x04, 10, 10), echo(0x09, 37, 37)])
}

/// The exact frames of «Estático» on the real block, the colour already red: only the ten 0x04
/// chunks, the first and last as in PRE §9.1; the reread 50 + 500 ms after the last one.
@Test func receiverStaticRedWritesOnlyTheBlock() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let receipt = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: red)
    #expect(keyboard.calls == [.read(0x44), .read(0x49)] + led + [.read(0x44)])  // the palettes, read, did not change
    #expect(keyboard.frames.first == hex("13 04 0A 00 0E 00 03 03 02 00 00 04 04 07 00 01 20 01 00 68"))
    #expect(keyboard.frames.last == hex("13 04 0A 09 02 5A A5 00 00 00 00 00 00 00 00 00 00 00 00 2B"))
    #expect(keyboard.writes.map(\.at) == (0..<10).map { .milliseconds(50 * $0) })
    #expect(keyboard.entries.last?.at == .milliseconds(1000))  // 450 + 50 + 500
    #expect(receipt.lighting.palettes == realF99ProReceiverPalettes)
    #expect(receipt.echoes == [echo(0x04, 10, 10)])
}

/// Only the colour changes: the LED block goes first all the same, as it was read, and then the
/// palettes. The HUB never sends 0x09 without the ten 0x04 chunks before it (PRE 5.1, 7.1).
@Test func receiverPaletteChangeAlwaysSendsTheBlockFirst() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let onStatic = try estatico.applied(to: realF99ProBlock)
    keyboard.block = onStatic
    let receipt = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: blue)
    #expect(keyboard.calls == [.read(0x44), .read(0x49)] + led + pal + [.read(0x44), .read(0x49)])
    #expect(Array(keyboard.frames[0..<10])
            == (try #require(ReceiverWrite.lighting(onStatic, padding: zeroPadding).chunks)).map { $0.encoded() })
    #expect(keyboard.block == onStatic)
    #expect(Array(keyboard.palettes[21...23]) == [0x00, 0x46, 0xFF])
    #expect(receipt.lighting.block == onStatic)
    #expect(receipt.echoes == [echo(0x04, 10, 10), echo(0x09, 37, 37)])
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
    #expect(keyboard.calls == [.read(0x44)] + led + [.read(0x44)])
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
    #expect(receipt.echoes.isEmpty)
    #expect(keyboard.writtenCommands.isEmpty)
    #expect(backupFolders(root).isEmpty)
    // Static and already red: nothing either.
    keyboard.block = try estatico.applied(to: realF99ProBlock)
    let again = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: red)
    #expect(!again.wroteAnything)
    #expect(keyboard.writtenCommands.isEmpty)
    #expect(backupFolders(root).isEmpty)
}

// MARK: - Pacing like the HUB: no echo is waited for, nothing is sent again

/// A keyboard that never echoes: the same 47 frames at the same times, each once, and the save
/// is good because the reread matches. The echo count only says what was seen.
@Test func receiverSaveWithoutEchoesIsTheSameSave() async throws {
    let (clock, root, echoing) = makeKeyboard()
    _ = try await makeWriter(echoing, clock, root: root).apply(estatico, color: blue)
    let (clock2, root2, silent) = makeKeyboard()
    silent.neverEchoes = true
    let receipt = try await makeWriter(silent, clock2, root: root2).apply(estatico, color: blue)
    #expect(silent.calls == [.read(0x44), .read(0x49)] + led + pal + [.read(0x44), .read(0x49)])
    #expect(silent.frames == echoing.frames)
    #expect(silent.entries.map(\.at) == echoing.entries.map(\.at))
    #expect(receipt.wroteAnything)
    #expect(receipt.lighting == ReceiverLighting(block: silent.block, palettes: silent.palettes))
    #expect(receipt.echoes == [echo(0x04, 10, 0), echo(0x09, 37, 0)])
}

/// A lost echo changes nothing: the chunk is not sent again, the next one goes 50 ms later.
@Test func receiverLostEchoIsNeverResent() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.lostEchoes = [chunk(0x04, 5), chunk(0x09, 0), chunk(0x09, 36)]
    let receipt = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: blue)
    #expect(keyboard.writes.map(\.call) == led + pal)
    #expect(keyboard.writes.map(\.at) == (0..<47).map { .milliseconds(50 * $0) })
    #expect(keyboard.writes.allSatisfy { $0.waitedForKeys == ($0.at == .zero) })
    #expect(receipt.echoes == [echo(0x04, 10, 9), echo(0x09, 37, 35)])
}

/// A reply with the error bit stops nothing: the block is sent to its end, then the next one,
/// as the HUB does. The reread matches, so the save is good; the error is only noted.
@Test func receiverErrorReplyDoesNotStopTheBlockOrTheSave() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.errorOn = chunk(0x04, 2)
    let receipt = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: blue)
    #expect(keyboard.calls == [.read(0x44), .read(0x49)] + led + pal + [.read(0x44), .read(0x49)])
    #expect(keyboard.writes.map(\.at) == (0..<47).map { .milliseconds(50 * $0) })
    #expect(receipt.wroteAnything)
    #expect(receipt.echoes == [echo(0x04, 10, 9, error: true), echo(0x09, 37, 37)])
}

/// The same error reply with a reread that does not match: «no confirmado» by the reread, with
/// the error in the echoes; every chunk was still sent once.
@Test func receiverErrorReplyAndMismatch() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.errorOn = chunk(0x09, 2)
    keyboard.ignoresWrites = true
    do {
        _ = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: blue)
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(let backup, let reason, let reread, let echoes) {
        #expect(reason == .mismatch)
        #expect(reread == ReceiverLighting(block: realF99ProBlock, palettes: realF99ProReceiverPalettes))
        #expect(echoes == [echo(0x04, 10, 10), echo(0x09, 37, 36, error: true)])
        #expect(backupFolders(root) == [backup.lastPathComponent])
    }
    #expect(keyboard.writes.map(\.call) == led + pal)
}

/// Read back different: «no confirmado» with what was read, the backup kept, nothing restored,
/// even though every chunk was echoed.
@Test func receiverMismatchKeepsTheRereadAndRestoresNothing() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.corruptsWrite = 0x04
    do {
        _ = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: blue)
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(let backup, let reason, let reread, let echoes) {
        #expect(reason == .mismatch)
        #expect(reread == ReceiverLighting(block: keyboard.block, palettes: keyboard.palettes))
        #expect(echoes == [echo(0x04, 10, 10), echo(0x09, 37, 37)])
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
    } catch ReceiverSaveError.writeNotConfirmed(_, let reason, let reread, _) {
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
    } catch ReceiverSaveError.writeNotConfirmed(_, let reason, let reread, let echoes) {
        #expect(reason == .interrupted)
        #expect(reread == nil)
        #expect(echoes == [echo(0x04, 10, 10)])
    }
}

/// The receiver goes away in the middle of a block: there is nothing to send to, so the save
/// stops there («interrumpido»), with the backup, and reads nothing back.
@Test func receiverUnplugStopsTheSave() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.unpluggedAt = chunk(0x04, 3)
    do {
        _ = try await makeWriter(keyboard, clock, root: root).apply(estatico, color: blue)
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(let backup, let reason, let reread, let echoes) {
        #expect(reason == .interrupted)
        #expect(reread == nil)
        #expect(echoes == [echo(0x04, 3, 3)])
        #expect(backupFolders(root) == [backup.lastPathComponent])
    }
    #expect(keyboard.calls == [.read(0x44), .read(0x49)] + led[0..<3])

    // In the second block: the first one whole, then up to there.
    let (clock2, root2, later) = makeKeyboard()
    later.unpluggedAt = chunk(0x09, 5)
    do {
        _ = try await makeWriter(later, clock2, root: root2).apply(estatico, color: blue)
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(_, let reason, let reread, let echoes) {
        #expect(reason == .interrupted)
        #expect(reread == nil)
        #expect(echoes == [echo(0x04, 10, 10), echo(0x09, 5, 5)])
    }
    #expect(later.calls == [.read(0x44), .read(0x49)] + led + pal[0..<5])

    // At the very first chunk: a send that failed may still have left, so it is «interrumpido»
    // too, with the backup, and not a word about nothing having been written.
    let (clock3, root3, gone) = makeKeyboard()
    gone.unpluggedAt = chunk(0x04, 0)
    do {
        _ = try await makeWriter(gone, clock3, root: root3).apply(estatico, color: blue)
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(let backup, let reason, let reread, let echoes) {
        #expect(reason == .interrupted)
        #expect(reread == nil)
        #expect(echoes == [echo(0x04, 0, 0)])
        #expect(backupFolders(root3) == [backup.lastPathComponent])
    }
    #expect(gone.calls == [.read(0x44), .read(0x49)])
}

/// Typing before the first chunk: nothing written («no se guardó nada»). Once it has begun, the
/// typing does not stop it, nor hold back the second block.
@Test func receiverTypingOnlyHoldsBackTheFirstChunk() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.typing = Duration.zero..<Duration.seconds(60)
    await #expect(throws: ReceiverSaveError.notSavedWhileTyping) {
        try await makeWriter(keyboard, clock, root: root).apply(estatico, color: blue)
    }
    #expect(keyboard.writtenCommands.isEmpty)
    #expect(keyboard.block == realF99ProBlock)

    // Typing from just after the first chunk: the save goes on to the end, at the same pace.
    let (clock2, root2, typingLater) = makeKeyboard()
    typingLater.typing = Duration.milliseconds(1)..<Duration.seconds(60)
    let receipt = try await makeWriter(typingLater, clock2, root: root2).apply(estatico, color: blue)
    #expect(receipt.wroteAnything)
    #expect(typingLater.writes.map(\.call) == led + pal)
    #expect(typingLater.writes.map(\.at) == (0..<47).map { .milliseconds(50 * $0) })
    #expect(typingLater.writes.filter(\.waitedForKeys).map(\.call) == [.write(0x04, index: 0)])
}

// MARK: - Cancellation: a block that has begun is sent to its end

/// Cancelled as the first chunk leaves: the ten chunks of that block still go, at the same pace.
/// The next block does not start, and nothing is read back: «interrumpido».
@Test func receiverCancelledSaveFinishesTheBlockItBegan() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let handle = TaskHandle()
    keyboard.onSend = { if $0 == chunk(0x04, 0) { handle.cancel() } }
    let writer = makeWriter(keyboard, clock, root: root)
    let save = cancellable(handle) { try await writer.apply(estatico, color: blue) }
    do {
        _ = try await save.value
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(let backup, let reason, let reread, let echoes) {
        #expect(reason == .interrupted)
        #expect(reread == nil)
        #expect(echoes == [echo(0x04, 10, 10)])
        #expect(backupFolders(root) == [backup.lastPathComponent])
    }
    #expect(keyboard.calls == [.read(0x44), .read(0x49)] + led)
    #expect(keyboard.writes.map(\.at) == (0..<10).map { .milliseconds(50 * $0) })
    #expect(keyboard.frames.last == hex("13 04 0A 09 02 5A A5 00 00 00 00 00 00 00 00 00 00 00 00 2B"))
    var expected = realF99ProBlock
    expected[10] = 0x01
    expected[59] = 0x30
    #expect(keyboard.block == expected)                      // the block is whole
    #expect(keyboard.palettes == realF99ProReceiverPalettes) // the next one never began
}

/// Cancelled in the middle of the second block: its 37 chunks still go, each once.
@Test func receiverCancelledMidBlockFinishesThatBlock() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let handle = TaskHandle()
    keyboard.onSend = { if $0 == chunk(0x09, 3) { handle.cancel() } }
    let writer = makeWriter(keyboard, clock, root: root)
    let save = cancellable(handle) { try await writer.apply(estatico, color: blue) }
    do {
        _ = try await save.value
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(_, let reason, let reread, let echoes) {
        #expect(reason == .interrupted)  // the reread did not run: cancelled
        #expect(reread == nil)
        #expect(echoes == [echo(0x04, 10, 10), echo(0x09, 37, 37)])
    }
    #expect(keyboard.calls == [.read(0x44), .read(0x49)] + led + pal)
    #expect(keyboard.writes.map(\.at) == (0..<47).map { .milliseconds(50 * $0) })
    #expect(Array(keyboard.palettes[21...23]) == [0x00, 0x46, 0xFF])
}

/// Cancelled before the first chunk: nothing is written at all.
@Test func receiverCancelledBeforeTheFirstChunkWritesNothing() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let writer = makeWriter(keyboard, clock, root: root)
    let save = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await writer.apply(estatico, color: blue)
    }
    await #expect(throws: CancellationError.self) { try await save.value }
    #expect(keyboard.writtenCommands.isEmpty)
    #expect(backupFolders(root).isEmpty)
}

// MARK: - Padding like the HUB

/// The 12 bytes the last 0x44 packet carried after `5A A5` go back unchanged in the last 0x04
/// chunk, after `len` 2 (PRE 4.4): the real zeros, or whatever the keyboard sent.
@Test func receiverLastLightingChunkCarriesThePaddingRead() async throws {
    let (clock, root, zeros) = makeKeyboard()
    _ = try await makeWriter(zeros, clock, root: root).apply(estatico, color: red)
    #expect(zeros.frames[9] == hex("13 04 0A 09 02 5A A5 00 00 00 00 00 00 00 00 00 00 00 00 2B"))

    let (clock2, root2, keyboard) = makeKeyboard()
    keyboard.lightingPadding = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xAA, 0xBB, 0xCC]
    let receipt = try await makeWriter(keyboard, clock2, root: root2).apply(estatico, color: blue)
    #expect(keyboard.frames[9] == hex("13 04 0A 09 02 5A A5 11 22 33 44 55 66 77 88 99 AA BB CC 59"))
    // Nothing else changes: the other chunks, the block stored, the palettes' own last chunk.
    #expect(Array(keyboard.frames[0..<9]) == Array(zeros.frames[0..<9]))
    #expect(keyboard.frames.last == hex("13 09 25 24 08 00 00 5A A5 00 00 00 00 00 00 00 00 00 00 6C"))
    #expect(keyboard.block == zeros.block)
    #expect(receipt.wroteAnything)
    for frame in keyboard.frames { try SafetyGate.check(frame, channel: .receiver, model: .f99Pro) }

    // The switch to «Personalizado» carries it too.
    let (clock3, root3, custom) = makeKeyboard()
    custom.lightingPadding = keyboard.lightingPadding
    _ = try await makeWriter(custom, clock3, root: root3).applyPerKey(try escRed(), ensureCustomMode: true)
    #expect(Array(custom.frames[9][5...]) == hex("5A A5 11 22 33 44 55 66 77 88 99 AA BB CC 59"))
}

/// A 0x44 answer that is not ten packets of 14 data bytes whose first 128 are the block: there
/// is no telling what the HUB would send back, so nothing is written.
@Test func receiverRefusesALightingReadOfAnotherShape() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let writer = makeWriter(keyboard, clock, root: root)
    var another = realF99ProBlock
    another[50] ^= 0xFF
    for raw in [realF99ProBlock, realF99ProBlock + Array(zeroPadding.dropLast()), realF99ProBlock + zeroPadding + [0],
                another + zeroPadding] {
        keyboard.lightingRaw = raw
        await #expect(throws: ReceiverSaveError.badBlock) { try await writer.apply(estatico, color: blue) }
        await #expect(throws: ReceiverSaveError.badBlock) { try await writer.applyPerKey(try escRed(), ensureCustomMode: true) }
    }
    #expect(keyboard.writtenCommands.isEmpty)
    #expect(backupFolders(root).isEmpty)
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
/// whatever the effect, levels and colour; and always as the HUB sends them: the ten chunks of
/// 0x04 in order, then, if at all, the 37 of 0x09 (never 0x09 on its own).
@Test func receiverWritesOnlyLightingChunks() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let writer = makeWriter(keyboard, clock, root: root)
    var saves: [[FakeReceiverKeyboard.Call]] = []
    for effect in LightingSummary.knownEffects {
        for multicolor in [false, true] {
            for color in [blue, red] {
                let before = keyboard.writes.count
                _ = try await writer.apply(LightingChange(mode: effect, brightness: 3, speed: 2, multicolor: multicolor), color: color)
                saves.append(keyboard.writes[before...].map(\.call))
            }
        }
    }
    #expect(Set(saves) == [[], led, led + pal])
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

/// On another effect: 0x44 and 0x42, the backup, the ten 0x04 chunks to 277 (50 ms after each),
/// 500 ms, 0x44 again, the 37 0x02 chunks at the same pace, 500 ms, 0x42 again.
@Test func receiverPerKeySwitchesToCustomThenPaints() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let colors = try escRed()
    let receipt = try await makeWriter(keyboard, clock, root: root).applyPerKey(colors, ensureCustomMode: true)
    #expect(keyboard.calls == [.read(0x44), .read(0x42)] + led + [.read(0x44)] + rgb + [.read(0x42)])
    let times = keyboard.entries.map(\.at)
    #expect(Array(times[2..<12]) == (0..<10).map { .milliseconds(50 * $0) })
    #expect(times[12] == .milliseconds(1000))                                  // 450 + 50 + 500
    #expect(Array(times[13..<50]) == (0..<37).map { .milliseconds(1000 + 50 * $0) })
    #expect(times[50] == .milliseconds(3350))                                  // 2800 + 50 + 500
    #expect(keyboard.entries[2...].allSatisfy { $0.backups == 1 })
    #expect(keyboard.entries[0...1].allSatisfy { $0.backups == 0 })
    #expect(keyboard.writes.filter(\.waitedForKeys).map(\.call) == [.write(0x04, index: 0)])
    // Only bytes 9–10 change; the colours are those of PRE §9.2.
    var custom = realF99ProBlock
    custom[9] = 0x01
    custom[10] = 0x15
    #expect(keyboard.block == custom)
    #expect(keyboard.perKey == colors.bytes)
    #expect(keyboard.frames[9] == hex("13 04 0A 09 02 5A A5 00 00 00 00 00 00 00 00 00 00 00 00 2B"))
    #expect(keyboard.frames[10] == hex("13 02 25 00 0E FF 00 00 00 00 00 00 00 00 00 00 00 00 00 47"))
    #expect(keyboard.frames.last == hex("13 02 25 24 02 00 00 00 00 00 00 00 00 00 00 00 00 00 00 60"))
    #expect(receipt.lighting == ReceiverLighting(block: custom, palettes: nil, perKey: colors))
    #expect(receipt.echoes == [echo(0x04, 10, 10), echo(0x02, 37, 37)])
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
    } catch ReceiverSaveError.writeNotConfirmed(_, let reason, let reread, let echoes) {
        #expect(reason == .mismatch)
        #expect(reread?.block == keyboard.block)
        #expect(reread?.perKey == PerKeyColors.parse(realF99ProPerKey))
        #expect(echoes == [echo(0x04, 10, 10)])
    }
    #expect(keyboard.calls == [.read(0x44), .read(0x42)] + led + [.read(0x44)])
    #expect(keyboard.perKey == realF99ProPerKey)
}

@Test func receiverPerKeyColoursMismatch() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.corruptsWrite = 0x02
    do {
        _ = try await makeWriter(keyboard, clock, root: root).applyPerKey(try escRed(), ensureCustomMode: false)
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(let backup, let reason, let reread, let echoes) {
        #expect(reason == .mismatch)
        #expect(reread?.perKey?.bytes == keyboard.perKey)
        #expect(echoes == [echo(0x02, 37, 37)])
        #expect(backupFolders(root) == [backup.lastPathComponent])
    }
    #expect(keyboard.writtenCommands == Array(repeating: 0x02, count: 37))
}

/// No echo at all in the colours: every chunk once, 50 ms apart, and the save is good.
@Test func receiverPerKeyWithoutEchoes() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.neverEchoes = true
    let colors = try escRed()
    let receipt = try await makeWriter(keyboard, clock, root: root).applyPerKey(colors, ensureCustomMode: false)
    #expect(keyboard.calls == [.read(0x44), .read(0x42)] + rgb + [.read(0x42)])
    #expect(keyboard.writes.map(\.at) == (0..<37).map { .milliseconds(50 * $0) })
    #expect(keyboard.perKey == colors.bytes)
    #expect(receipt.echoes == [echo(0x02, 37, 0)])
}

/// An error reply in the colours stops nothing; the receiver going away does.
@Test func receiverPerKeyErrorReplyAndUnplug() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    keyboard.errorOn = chunk(0x02, 30)
    let receipt = try await makeWriter(keyboard, clock, root: root).applyPerKey(try escRed(), ensureCustomMode: false)
    #expect(keyboard.writes.map(\.call) == rgb)
    #expect(receipt.echoes == [echo(0x02, 37, 36, error: true)])

    let (clock2, root2, gone) = makeKeyboard()
    gone.unpluggedAt = chunk(0x02, 30)
    do {
        _ = try await makeWriter(gone, clock2, root: root2).applyPerKey(try escRed(), ensureCustomMode: true)
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(_, let reason, let reread, let echoes) {
        #expect(reason == .interrupted)
        #expect(reread == nil)
        #expect(echoes == [echo(0x04, 10, 10), echo(0x02, 30, 30)])
    }
    #expect(gone.calls == [.read(0x44), .read(0x42)] + led + [.read(0x44)] + rgb[0..<30])
}

/// Cancelled as the switch to «Personalizado» begins: its ten chunks go, and no colour after.
@Test func receiverPerKeyCancelledFinishesTheBlockItBegan() async throws {
    let (clock, root, keyboard) = makeKeyboard()
    let handle = TaskHandle()
    keyboard.onSend = { if $0 == chunk(0x04, 4) { handle.cancel() } }
    let writer = makeWriter(keyboard, clock, root: root)
    let colors = try escRed()
    let save = cancellable(handle) { try await writer.applyPerKey(colors, ensureCustomMode: true) }
    do {
        _ = try await save.value
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(_, let reason, _, let echoes) {
        #expect(reason == .interrupted)
        #expect(echoes == [echo(0x04, 10, 10)])
    }
    #expect(keyboard.calls == [.read(0x44), .read(0x42)] + led)
    #expect(keyboard.perKey == realF99ProPerKey)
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
