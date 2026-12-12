import Foundation
import Testing
@testable import TeclaKit

private let f99ProCode = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])

private func makeWriter(_ transport: FakeCableTransport, _ clock: VirtualClock, root: URL = temporaryBackupRoot(),
                        idle: FakeIdle = FakeIdle()) -> CableLightingWriter {
    CableLightingWriter(transport: transport, idle: idle, backups: BackupStore(root: root), clock: clock)
}

@Test func cableIdentifyThenBattery() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    let writer = makeWriter(transport, clock)
    let identity = try await writer.identify()
    #expect(identity == Identity(code: f99ProCode, firmware: []))
    #expect(await writer.identity == identity)
    #expect(await writer.model == .f99Pro)
    #expect(try await writer.readBattery() == BatteryStatus(percent: 88, isCharging: true))
    #expect(transport.frames == [CableRequest.identity.bytes, CableRequest.battery.bytes])
    #expect(transport.calls == [.set(0x82), .get, .set(0x87), .get])
    // Each GET right after its SET; ≥ 30 ms between SETs.
    #expect(transport.entries.map(\.at) == [.zero, .zero, .milliseconds(30), .milliseconds(30)])
}

@Test func cableBatteryReplyKeepsTheRawBytes() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    let writer = makeWriter(transport, clock)
    let reply = try await writer.readBatteryReply()
    #expect(reply.status == BatteryStatus(percent: 88, isCharging: true))
    #expect(reply.raw == [0x58, 0x10])
}

@Test func cableBatteryNeedsNoIdentity() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    transport.batteryData = [100, 0x11]
    transport.longReplies = true
    let writer = makeWriter(transport, clock)
    #expect(try await writer.readBattery() == BatteryStatus(percent: 100, isCharging: true, isFull: true))
    #expect(transport.setCommands == [0x87])
}

@Test func cableGapCountsFromTheLastSet() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    transport.latency = .milliseconds(12)
    let writer = makeWriter(transport, clock)
    _ = try await writer.identify()
    _ = try await writer.readBattery()
    clock.advance(by: .milliseconds(500))
    _ = try await writer.readBattery()
    let sets = transport.entries.filter { $0.call != .get }.map(\.at)
    #expect(sets == [.zero, .milliseconds(30), .milliseconds(554)])
    let gets = transport.entries.filter { $0.call == .get }.map(\.at)
    #expect(gets == [.milliseconds(12), .milliseconds(42), .milliseconds(566)])
}

@Test func cableWaitsUntilNoKeyAndIdle() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    let writer = makeWriter(transport, clock, idle: .typing(until: .seconds(1), on: clock))
    _ = try await writer.readBattery()
    let first = try #require(transport.entries.first)
    #expect(first.call == .set(0x87))
    // Not before 0.4 s after the last key; polled every 50 ms.
    #expect(first.at >= .milliseconds(1400) && first.at <= .milliseconds(1450))
}

@Test func cableGivesUpWhileTheUserTypes() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    let writer = makeWriter(transport, clock, idle: FakeIdle(anyKeyDown: true, secondsSinceLastKeyEvent: 0))
    await #expect(throws: CableError.userTyping) { try await writer.identify() }
    #expect(transport.calls.isEmpty)
    #expect(clock.now() >= .seconds(10))
}

@Test func cableWrongReplyIsAnError() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    transport.replyOverride[0x82] = [0x06, 0x84, 0x00, 0x00, 0x01, 0x00, 0x06, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01, 0x58]
    let writer = makeWriter(transport, clock)
    await #expect(throws: CableError.unexpectedReply(command: 0x82)) { try await writer.identify() }
    #expect(await writer.identity == nil)
    transport.replyOverride[0x87] = [0x06, 0x87, 0x00, 0x00, 0x01, 0x00, 0x02, 0x00, 0xC8, 0x00]  // 200 %
    await #expect(throws: CableError.unexpectedReply(command: 0x87)) { try await writer.readBattery() }
    transport.replyOverride[0x87] = [0x06, 0x87, 0x00, 0x00, 0x01, 0x00, 0x02, 0x00, 0x50]  // one byte short
    await #expect(throws: CableError.unexpectedReply(command: 0x87)) { try await writer.readBattery() }
}

@Test func cableUnknownModelIsIdentifiedButNotListed() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    transport.modelCode = [0x03, 0x00, 0x00, 0x00, 0x03, 0x7C]  // H108: known, but not in the HUB list
    let writer = makeWriter(transport, clock)
    _ = try await writer.identify()
    #expect(await writer.model == .h108)
    #expect(await writer.canWriteLighting == false)
    transport.modelCode = [0x03, 0x00, 0x00, 0x00, 0x01, 0x58]
    _ = try await writer.identify()
    #expect(await writer.canWriteLighting == true)
}

@Test func cableTransportErrorsBecomeCableErrors() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    transport.failGet[0x82] = IOKitError.notOpen
    transport.failGet[0x87] = IOKitError(code: Int32(bitPattern: 0xE00002D9))
    let writer = makeWriter(transport, clock)
    await #expect(throws: CableError.disconnected) { try await writer.identify() }
    await #expect(throws: CableError.transport(code: Int32(bitPattern: 0xE00002D9))) { try await writer.readBattery() }
    transport.failGet[0x87] = CableError.noResponse
    await #expect(throws: CableError.noResponse) { try await writer.readBattery() }
}

/// Concurrent callers take turns: a SET is always followed by its own GET.
@Test func cableCallsNeverInterleave() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    let writer = makeWriter(transport, clock)
    async let a = writer.identify()
    async let b = writer.readBattery()
    async let c = writer.readBattery()
    _ = try await (a, b, c)
    #expect(transport.calls.count == 6)
    for (index, call) in transport.calls.enumerated() {
        #expect(call == (index.isMultiple(of: 2) ? transport.calls[index] : .get))
        if index.isMultiple(of: 2) { #expect(call != .get) }
    }
}

// MARK: - Saving the lighting

private let original = realF99ProBlock
private let originalPalette = Array(realF99ProReceiverPalettes.prefix(483))

/// 520 bytes: `head` (ID included), `data`, zeros; for 0x0A also `5A A5` at 514–515.
private func expectedFrame(_ head: [UInt8], _ data: [UInt8]) -> [UInt8] {
    var frame = head + data + [UInt8](repeating: 0, count: 520 - head.count - data.count)
    if head[1] == 0x0A {
        frame[514] = 0x5A
        frame[515] = 0xA5
    }
    return frame
}

private func identifiedWriter(_ transport: FakeCableTransport, _ clock: VirtualClock, root: URL) async throws
    -> CableLightingWriter {
    let writer = makeWriter(transport, clock, root: root)
    _ = try await writer.identify()
    clock.advance(by: .seconds(1))
    return writer
}

/// «Estático, brillo 5, color 10 20 30»: the exact order, bytes and times, and the backup first.
@Test func cableApplyOrderBytesAndTimes() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = try await identifiedWriter(transport, clock, root: root)
    let identifyCalls = transport.entries.count
    let start = clock.now()

    let folder = try await writer.apply(LightingSettings(mode: 1, brightness: 5, speed: 0, multicolor: false),
                                        color: (0x10, 0x20, 0x30))

    let entries = Array(transport.entries.dropFirst(identifyCalls))
    #expect(entries.map(\.call) == [.set(0x84), .get, .set(0x8A), .get, .set(0x04), .set(0x0A),
                                    .set(0x84), .get, .set(0x8A), .get])
    // The backup folder exists from the first write on, and not before.
    #expect(entries.map(\.backups) == [0, 0, 0, 0, 1, 1, 1, 1, 1, 1])
    // ≥ 30 ms between SETs, GETs at once, 100 ms before each write and before the reread.
    #expect(entries.map { $0.at - start } == [.zero, .zero, .milliseconds(30), .milliseconds(30), .milliseconds(130),
                                              .milliseconds(230), .milliseconds(330), .milliseconds(330),
                                              .milliseconds(360), .milliseconds(360)])

    var block = original
    block[9] = 0x00
    block[10] = 0x01
    block[58] = 0x05
    block[59] = 0x00
    var palette = originalPalette
    palette[21] = 0x10
    palette[22] = 0x20
    palette[23] = 0x30
    let frames = Array(transport.frames.dropFirst(1))
    #expect(frames[0] == expectedFrame([0x06, 0x84, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00], []))
    #expect(frames[1] == expectedFrame([0x06, 0x8A, 0x00, 0x00, 0x01, 0x00, 0xE3, 0x01], []))
    #expect(frames[2] == expectedFrame([0x06, 0x04, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00], block))
    #expect(frames[3] == expectedFrame([0x06, 0x0A, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02], palette))
    #expect(frames[4] == frames[0] && frames[5] == frames[1])
    #expect(transport.block == block && transport.palette == palette)

    // The backup holds what the keyboard had before.
    #expect(folder.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL)
    #expect(folder.lastPathComponent.hasSuffix("-f99Pro-cable"))
    #expect(try Data(contentsOf: folder.appendingPathComponent("lighting.bin")) == Data(original))
    #expect(try Data(contentsOf: folder.appendingPathComponent("palette.bin")) == Data(originalPalette))
    let manifest = try #require(BackupStore(root: root).list().first)
    #expect(manifest.channel == "cable" && manifest.blocks == ["lighting", "palette"] && manifest.model == "AULA F99 Pro")
    #expect(await writer.lastConfirmed?.block == block)
    #expect(await writer.lastConfirmed?.palette == palette)
}

/// Multicolour, or no colour given: no 0x0A, and the palette is not compared.
@Test func cableApplyWithoutPalette() async throws {
    for (settings, color) in [(LightingSettings(mode: 2, brightness: 9, speed: 4, multicolor: true), (UInt8(1), UInt8(2), UInt8(3))),
                              (LightingSettings(mode: 3, brightness: 3, speed: 1, multicolor: false), nil)] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        let writer = try await identifiedWriter(transport, clock, root: root)
        _ = try await writer.apply(settings, color: color)
        #expect(transport.setCommands == [0x82, 0x84, 0x8A, 0x04, 0x84, 0x8A])
        #expect(transport.palette == originalPalette)
        let write = transport.entries.first { $0.call == .set(0x04) }
        let reread = transport.entries.last { $0.call == .set(0x84) }
        #expect(write.map { reread!.at - $0.at } == .milliseconds(100))
    }
}

/// «Personalizado» and «Apagado»: only bytes 9–10 change, and the palette is never written.
@Test func cableApplyModesWithoutLevels() async throws {
    for mode in [277, 0] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        let writer = try await identifiedWriter(transport, clock, root: root)
        _ = try await writer.apply(LightingSettings(mode: mode, brightness: 0, speed: 0, multicolor: false),
                                   color: (9, 9, 9))
        #expect(transport.setCommands == [0x82, 0x84, 0x8A, 0x04, 0x84, 0x8A], "modo \(mode)")
        let written = Array(try #require(transport.frames.first { $0[1] == 0x04 })[8..<136])
        for index in 0..<128 where index != 9 && index != 10 { #expect(written[index] == original[index]) }
        #expect(written[9] == UInt8(mode >> 8) && written[10] == UInt8(mode & 0xFF))
    }
}

@Test func cableRereadMismatchStopsAtOnce() async throws {
    for (corrupt, sends) in [(UInt8(0x04), [UInt8(0x82), 0x84, 0x8A, 0x04, 0x0A, 0x84]),
                             (UInt8(0x0A), [UInt8(0x82), 0x84, 0x8A, 0x04, 0x0A, 0x84, 0x8A])] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        transport.corruptsWrite = corrupt
        let writer = try await identifiedWriter(transport, clock, root: root)
        do {
            _ = try await writer.apply(LightingSettings(mode: 1, brightness: 5, speed: 0, multicolor: false),
                                       color: (0x10, 0x20, 0x30))
            Issue.record("debía fallar")
        } catch let CableError.writeNotConfirmed(backup, mismatch) {
            #expect(mismatch)
            #expect(FileManager.default.fileExists(atPath: backup.appendingPathComponent("lighting.bin").path))
        }
        #expect(transport.setCommands == sends, "corrupto \(corrupt)")
        #expect(await writer.lastConfirmed == nil)
    }
    // A keyboard that ignores the writes.
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    transport.ignoresWrites = true
    let writer = try await identifiedWriter(transport, clock, root: root)
    await #expect(throws: CableError.self) {
        try await writer.apply(LightingSettings(mode: 2, brightness: 1, speed: 1, multicolor: true), color: nil)
    }
    #expect(transport.setCommands == [0x82, 0x84, 0x8A, 0x04, 0x84])
}

/// Anything that fails after the first write is reported as not confirmed, with the backup.
@Test func cableFailureAfterWritingIsNotConfirmed() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    transport.failGetsAfterWrite = CableError.noResponse
    let writer = try await identifiedWriter(transport, clock, root: root)
    do {
        _ = try await writer.apply(LightingSettings(mode: 2, brightness: 1, speed: 1, multicolor: false), color: (1, 2, 3))
        Issue.record("debía fallar")
    } catch let CableError.writeNotConfirmed(backup, mismatch) {
        #expect(!mismatch)
        #expect(backup.lastPathComponent.hasSuffix("-f99Pro-cable"))
    }
    #expect(transport.setCommands == [0x82, 0x84, 0x8A, 0x04, 0x0A, 0x84])
}

/// A GET answering another command stops everything before any backup or write.
@Test func cableWrongReplyBeforeWriting() async throws {
    for (command, sends) in [(UInt8(0x84), [UInt8(0x82), 0x84]), (UInt8(0x8A), [UInt8(0x82), 0x84, 0x8A])] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        transport.replyOverride[command] = [0x06, 0x85, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00] + original + originalPalette
        let writer = try await identifiedWriter(transport, clock, root: root)
        await #expect(throws: CableError.unexpectedReply(command: command)) {
            try await writer.apply(LightingSettings(mode: 1, brightness: 5, speed: 0, multicolor: false), color: (1, 2, 3))
        }
        #expect(transport.setCommands == sends)
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

/// Nothing is written from a block without the marker or with a mode that makes no sense.
@Test func cableBadBlockIsNotWritten() async throws {
    var noMarker = original
    noMarker[56] = 0x00
    var wildMode = original
    wildMode[9] = 0x5A
    for block in [noMarker, wildMode] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root, block: block)
        let writer = try await identifiedWriter(transport, clock, root: root)
        await #expect(throws: CableError.badBlock) {
            try await writer.apply(LightingSettings(mode: 1, brightness: 5, speed: 0, multicolor: false), color: (1, 2, 3))
        }
        #expect(transport.setCommands == [0x82, 0x84, 0x8A])
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

/// Refused before any send: no identity, a model outside the list, an effect outside the list,
/// brightness or speed out of range.
@Test func cableApplyRefusedBeforeSending() async throws {
    let fine = LightingSettings(mode: 1, brightness: 5, speed: 0, multicolor: false)
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    let writer = makeWriter(transport, clock)
    await #expect(throws: CableError.notIdentified) { try await writer.apply(fine, color: nil) }
    await #expect(throws: CableError.notIdentified) { _ = try await writer.read() }
    #expect(transport.calls.isEmpty)

    transport.modelCode = [0x03, 0x00, 0x00, 0x00, 0x03, 0x7C]  // H108
    _ = try await writer.identify()
    await #expect(throws: CableError.modelNotSupported) { try await writer.apply(fine, color: nil) }
    transport.modelCode = [0x03, 0x00, 0x00, 0x00, 0x01, 0x58]
    _ = try await writer.identify()
    for mode in [6, 9, 14, 18, 19, 32, 275, 278] {
        await #expect(throws: CableError.effectNotAllowed(mode)) {
            try await writer.apply(LightingSettings(mode: mode, brightness: 1, speed: 1, multicolor: false), color: nil)
        }
    }
    for bad in [LightingSettings(mode: 1, brightness: 10, speed: 0, multicolor: false),
                LightingSettings(mode: 2, brightness: 4, speed: 5, multicolor: false),
                LightingSettings(mode: 2, brightness: -1, speed: 0, multicolor: false)] {
        await #expect(throws: CableError.settingsOutOfRange) { try await writer.apply(bad, color: nil) }
    }
    #expect(transport.setCommands == [0x82, 0x82])
}

@Test func cableReadReturnsBlockAndPalette() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    transport.longReplies = true
    let writer = try await identifiedWriter(transport, clock, root: temporaryBackupRoot())
    let read = try await writer.read()
    #expect(read.block == original)
    #expect(read.palette == originalPalette)
    #expect(transport.setCommands == [0x82, 0x84, 0x8A])
}

/// Typing from the moment the palette has been read: the backup is made, the 0x04 never goes
/// out, and the error says nothing was saved, not «not confirmed».
@Test func cableTypingBeforeTheFirstWriteSendsNothing() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let idle = FakeIdle(live: { transport.setCommands.contains(0x8A) ? (true, 0) : (false, 60) })
    let writer = makeWriter(transport, clock, root: root, idle: idle)
    _ = try await writer.identify()
    await #expect(throws: CableError.notSavedWhileTyping) {
        try await writer.apply(LightingSettings(mode: 1, brightness: 5, speed: 0, multicolor: false), color: (1, 2, 3))
    }
    #expect(transport.setCommands == [0x82, 0x84, 0x8A])
    #expect(transport.block == original && transport.palette == originalPalette)
    #expect(try BackupStore(root: root).list().count == 1)

    // Typing from the start: not even the reads go out.
    let quietTransport = FakeCableTransport(clock: clock, backupRoot: root)
    let busy = makeWriter(quietTransport, clock, root: root, idle: FakeIdle(live: {
        quietTransport.setCommands.contains(0x82) ? (true, 0) : (false, 60)
    }))
    _ = try await busy.identify()
    await #expect(throws: CableError.notSavedWhileTyping) {
        try await busy.apply(LightingSettings(mode: 1, brightness: 5, speed: 0, multicolor: false), color: nil)
    }
    #expect(quietTransport.setCommands == [0x82])
}

/// A palette read as all 0x00 or all 0xFF is not trusted: nothing is backed up or written.
@Test func cableBlankPaletteIsNotWritten() async throws {
    for fill in [UInt8(0x00), 0xFF] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root,
                                           palette: [UInt8](repeating: fill, count: 483))
        let writer = try await identifiedWriter(transport, clock, root: root)
        await #expect(throws: CableError.badPalette) {
            try await writer.apply(LightingSettings(mode: 1, brightness: 5, speed: 0, multicolor: false), color: (1, 2, 3))
        }
        #expect(transport.setCommands == [0x82, 0x84, 0x8A], "paleta \(fill)")
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

/// The keyboard on «Estático», single colour, brightness 5: `(block, palette)` as it holds them.
private func staticRed() throws -> (block: [UInt8], palette: [UInt8]) {
    let block = try LightingSettings(mode: 1, brightness: 5, speed: 0, multicolor: false).applied(to: original)
    return (block, LightingSettings.palette(originalPalette, settingColor: (0xFF, 0, 0), mode: 1))
}

/// Same effect and levels, another colour: only 0x0A, then the reread.
@Test func cableOnlyColourChangedSendsOnlyThePalette() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let keyboard = try staticRed()
    let transport = FakeCableTransport(clock: clock, backupRoot: root, block: keyboard.block, palette: keyboard.palette)
    let writer = try await identifiedWriter(transport, clock, root: root)
    let identifyCalls = transport.entries.count
    let start = clock.now()
    _ = try await writer.apply(LightingSettings(mode: 1, brightness: 5, speed: 0, multicolor: false), color: (0, 0, 0xFF))
    let entries = Array(transport.entries.dropFirst(identifyCalls))
    #expect(entries.map(\.call) == [.set(0x84), .get, .set(0x8A), .get, .set(0x0A), .set(0x84), .get, .set(0x8A), .get])
    #expect(entries.map { $0.at - start } == [.zero, .zero, .milliseconds(30), .milliseconds(30), .milliseconds(130),
                                              .milliseconds(230), .milliseconds(230), .milliseconds(260),
                                              .milliseconds(260)])
    #expect(entries.map(\.backups) == [0, 0, 0, 0, 1, 1, 1, 1, 1])
    #expect(transport.block == keyboard.block)
    #expect(transport.palette[21...23] == [0, 0, 0xFF])
}

/// Another effect whose levels and colour slot are already as asked: only 0x04, then the reread.
@Test func cableOnlyModeChangedSendsOnlyTheBlock() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    var keyboard = try staticRed()
    keyboard.block[60] = 4     // effect 2 (c + 2): brightness 4
    keyboard.block[61] = 0x10  // speed 1, single colour
    let slot = Array(keyboard.palette[42...44])
    let transport = FakeCableTransport(clock: clock, backupRoot: root, block: keyboard.block, palette: keyboard.palette)
    let writer = try await identifiedWriter(transport, clock, root: root)
    _ = try await writer.apply(LightingSettings(mode: 2, brightness: 4, speed: 1, multicolor: false),
                               color: (slot[0], slot[1], slot[2]))
    #expect(transport.setCommands == [0x82, 0x84, 0x8A, 0x04, 0x84, 0x8A])
    var expected = keyboard.block
    expected[10] = 0x02
    #expect(transport.block == expected)
    #expect(transport.palette == keyboard.palette)
}

/// Nothing to change: the backup is made and nothing is written; the save counts as done.
@Test func cableNothingChangedWritesNothing() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = try await identifiedWriter(transport, clock, root: root)
    let folder = try await writer.apply(LightingSettings(mode: 13, brightness: 9, speed: 3, multicolor: true),
                                        color: (1, 2, 3))
    #expect(transport.setCommands == [0x82, 0x84, 0x8A])
    #expect(try Data(contentsOf: folder.appendingPathComponent("lighting.bin")) == Data(original))
    #expect(await writer.lastConfirmed == CableLighting(block: original, palette: originalPalette))
}
