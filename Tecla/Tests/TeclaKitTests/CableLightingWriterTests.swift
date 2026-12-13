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
    _ = try await writer.identify()
    let reply = try await writer.readBatteryReply()
    #expect(reply.status == BatteryStatus(percent: 88, isCharging: true))
    #expect(reply.raw == [0x58, 0x10])
}

/// No 0x87 before the identity, nor after an identity Tecla does not know: refused before sending.
@Test func cableBatteryNeedsAKnownIdentity() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    transport.batteryData = [100, 0x11]
    transport.longReplies = true
    let writer = makeWriter(transport, clock)
    await #expect(throws: CableError.blocked(.modelNotAllowed(command: 0x87))) { try await writer.readBattery() }
    #expect(transport.calls.isEmpty)
    transport.modelCode = [0x03, 0x00, 0x00, 0x00, 0x00, 0x65]  // not in the catalog
    _ = try await writer.identify()
    await #expect(throws: CableError.blocked(.modelNotAllowed(command: 0x87))) { try await writer.readBattery() }
    #expect(transport.setCommands == [0x82])
    transport.modelCode = [0x03, 0x00, 0x00, 0x00, 0x03, 0x7C]  // H108: in the catalog, not writable
    _ = try await writer.identify()
    #expect(try await writer.readBattery() == BatteryStatus(percent: 100, isCharging: true, isFull: true))
    #expect(transport.setCommands == [0x82, 0x82, 0x87])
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
    _ = try await writer.identify()
    let first = try #require(transport.entries.first)
    #expect(first.call == .set(0x82))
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
    let writer = makeWriter(transport, clock)
    transport.replyOverride[0x82] = [0x06, 0x84, 0x00, 0x00, 0x01, 0x00, 0x06, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01, 0x58]
    await #expect(throws: CableError.unexpectedReply(command: 0x82)) { try await writer.identify() }
    #expect(await writer.identity == nil)
    transport.replyOverride[0x82] = nil
    _ = try await writer.identify()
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
    let writer = makeWriter(transport, clock)
    _ = try await writer.identify()
    transport.failGet[0x82] = IOKitError.notOpen
    transport.failGet[0x87] = IOKitError(code: Int32(bitPattern: 0xE00002D9))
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
    _ = try await writer.identify()
    async let a = writer.identify()
    async let b = writer.readBattery()
    async let c = writer.readBattery()
    _ = try await (a, b, c)
    #expect(transport.calls.count == 8)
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

    let receipt = try await writer.apply(LightingSettings(mode: 1, brightness: 5, speed: 0, multicolor: false),
                                         color: (0x10, 0x20, 0x30))
    let folder = try #require(receipt.backup)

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
    #expect(receipt.lighting == CableLighting(block: block, palette: palette))
    #expect(receipt.perKey == nil)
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

/// Nothing to change: no backup and nothing written; the receipt says so and holds what was read.
@Test func cableNothingChangedWritesNothing() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = try await identifiedWriter(transport, clock, root: root)
    let receipt = try await writer.apply(LightingSettings(mode: 13, brightness: 9, speed: 3, multicolor: true),
                                         color: (1, 2, 3))
    #expect(transport.setCommands == [0x82, 0x84, 0x8A])
    #expect(receipt == CableSaveReceipt(backup: nil, lighting: CableLighting(block: original, palette: originalPalette),
                                        perKey: nil))
    #expect(!receipt.wroteAnything)
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

/// The keyboard stores levels out of range (brightness 12, speed 6): a save that leaves them
/// `nil` writes them back unchanged, here a colour-only save sends only the 0x0A. A level given
/// out of range is still refused before anything is sent.
@Test func cableUntouchedLevelsKeepTheStoredBytes() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    var keyboard = try staticRed()
    keyboard.block[58] = 12
    keyboard.block[59] = 0x60
    let transport = FakeCableTransport(clock: clock, backupRoot: root, block: keyboard.block, palette: keyboard.palette)
    let writer = try await identifiedWriter(transport, clock, root: root)
    let receipt = try await writer.apply(LightingChange(mode: 1, brightness: nil, speed: nil, multicolor: false),
                                         color: (0, 0, 0xFF))
    #expect(receipt.wroteAnything)
    #expect(transport.setCommands == [0x82, 0x84, 0x8A, 0x0A, 0x84, 0x8A])
    #expect(transport.block == keyboard.block && transport.block[58] == 12 && transport.block[59] == 0x60)
    #expect(transport.palette[21...23] == [0, 0, 0xFF])

    // Multicolour on, levels untouched: only the colour nibble changes.
    _ = try await writer.apply(LightingChange(mode: 1, brightness: nil, speed: nil, multicolor: true), color: nil)
    #expect(transport.block[58] == 12 && transport.block[59] == 0x67)

    // The user moved the slider: the new value, in range only.
    _ = try await writer.apply(LightingChange(mode: 1, brightness: 4, speed: nil, multicolor: true), color: nil)
    #expect(transport.block[58] == 4 && transport.block[59] == 0x67)
    let sent = transport.setCommands.count
    for change in [LightingChange(mode: 1, brightness: 12, speed: nil, multicolor: true),
                   LightingChange(mode: 1, brightness: nil, speed: 6, multicolor: true)] {
        await #expect(throws: CableError.settingsOutOfRange) { try await writer.apply(change, color: nil) }
    }
    #expect(transport.setCommands.count == sent)
}

// MARK: - Saving the per-key colours

private let originalPerKey = realF99ProPerKey
private let red = KeyColor(r: 255, g: 0, b: 0)

/// The real block on «Personalizado» (277): only bytes 9–10 differ.
private func customBlock() throws -> [UInt8] {
    try LightingSettings(mode: 277, brightness: 0, speed: 0, multicolor: false).applied(to: original)
}

/// The real colours with Esc (index 0) painted red.
private func escRed() throws -> PerKeyColors {
    try #require(PerKeyColors.parse(originalPerKey)).with(index: 0, color: red)
}

/// The cable backup names its blocks `lighting`, `palette`, for per-key saves `perKey`, and for
/// keymap saves `keymap-0`.
@Test func cableBackupBlockNames() {
    #expect(BackupStore.CableBlock.allCases.map(\.rawValue) == ["lighting", "palette", "perKey", "keymap-0", "macros"])
}

/// Esc painted red on a keyboard already on «Personalizado»: read 0x86, 0x84 and 0x8A, one backup
/// of the three, ≥ 30 ms, 0x06 with the 378 bytes, 100 ms, reread 0x86.
@Test func cablePerKeyOrderBytesAndTimes() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let custom = try customBlock()
    let transport = FakeCableTransport(clock: clock, backupRoot: root, block: custom)
    let writer = try await identifiedWriter(transport, clock, root: root)
    let identifyCalls = transport.entries.count
    let start = clock.now()
    let colors = try escRed()

    let receipt = try await writer.applyPerKey(colors, ensureCustomMode: true)
    let folder = try #require(receipt.backup)

    let entries = Array(transport.entries.dropFirst(identifyCalls))
    #expect(entries.map(\.call) == [.set(0x86), .get, .set(0x84), .get, .set(0x8A), .get, .set(0x06),
                                    .set(0x86), .get])
    // The backup exists from the write on, and not before.
    #expect(entries.map(\.backups) == [0, 0, 0, 0, 0, 0, 1, 1, 1])
    #expect(entries.map { $0.at - start } == [.zero, .zero, .milliseconds(30), .milliseconds(30), .milliseconds(60),
                                              .milliseconds(60), .milliseconds(90), .milliseconds(190),
                                              .milliseconds(190)])
    let frames = Array(transport.frames.dropFirst(1))
    #expect(frames[0] == expectedFrame([0x06, 0x86, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01], []))
    #expect(frames[1] == expectedFrame([0x06, 0x84, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00], []))
    #expect(frames[2] == expectedFrame([0x06, 0x8A, 0x00, 0x00, 0x01, 0x00, 0xE3, 0x01], []))
    var written = originalPerKey
    written[0] = 0xFF
    #expect(frames[3] == expectedFrame([0x06, 0x06, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01], written))
    #expect(frames[4] == frames[0])
    #expect(transport.perKey == written)
    #expect(transport.block == custom)

    // One backup, with the three blocks as the keyboard had them.
    #expect(folder.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL)
    #expect(folder.lastPathComponent.hasSuffix("-f99Pro-cable"))
    #expect(try Data(contentsOf: folder.appendingPathComponent("perKey.bin")) == Data(originalPerKey))
    #expect(try Data(contentsOf: folder.appendingPathComponent("lighting.bin")) == Data(custom))
    #expect(try Data(contentsOf: folder.appendingPathComponent("palette.bin")) == Data(originalPalette))
    let manifests = try BackupStore(root: root).list()
    #expect(manifests.count == 1)
    #expect(manifests.first?.blocks == ["lighting", "palette", "perKey"] && manifests.first?.channel == "cable")
    #expect(receipt == CableSaveReceipt(backup: folder, lighting: CableLighting(block: custom, palette: originalPalette),
                                        perKey: colors))
}

/// From another effect (the real block is on 13): the existing lighting save to 277 first
/// (0x04, then 0x84 and 0x8A reread), then 0x06 and its reread. Both writes share one backup.
@Test func cablePerKeySwitchesToCustomFirst() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = try await identifiedWriter(transport, clock, root: root)
    let identifyCalls = transport.entries.count
    let start = clock.now()
    let colors = try escRed()

    let receipt = try await writer.applyPerKey(colors, ensureCustomMode: true)

    let entries = Array(transport.entries.dropFirst(identifyCalls))
    #expect(entries.map(\.call) == [.set(0x86), .get, .set(0x84), .get, .set(0x8A), .get,
                                    .set(0x04), .set(0x84), .get, .set(0x8A), .get,
                                    .set(0x06), .set(0x86), .get])
    #expect(entries.map(\.backups) == [0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1])
    // 100 ms before the 0x04 and its reread (as `apply`), ≥ 30 ms before the 0x06, 100 ms before its reread.
    #expect(entries.map { $0.at - start } == [.zero, .zero, .milliseconds(30), .milliseconds(30), .milliseconds(60),
                                              .milliseconds(60), .milliseconds(160), .milliseconds(260),
                                              .milliseconds(260), .milliseconds(290), .milliseconds(290),
                                              .milliseconds(320), .milliseconds(420), .milliseconds(420)])
    let custom = try customBlock()
    let lightingWrite = try #require(transport.frames.first { $0[1] == 0x04 })
    #expect(lightingWrite == expectedFrame([0x06, 0x04, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00], custom))
    #expect(transport.block == custom && transport.block[9] == 0x01 && transport.block[10] == 0x15)
    #expect(transport.palette == originalPalette)
    #expect(transport.perKey == colors.bytes)
    #expect(try BackupStore(root: root).list().count == 1)
    #expect(receipt.lighting == CableLighting(block: custom, palette: originalPalette))
    #expect(receipt.perKey == colors && receipt.wroteAnything)
}

/// Same colours on «Personalizado»: only the reads; no backup and nothing written.
@Test func cablePerKeyNothingChangedWritesNothing() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root, block: try customBlock())
    let writer = try await identifiedWriter(transport, clock, root: root)
    let same = try #require(PerKeyColors.parse(originalPerKey))
    let receipt = try await writer.applyPerKey(same, ensureCustomMode: true)
    #expect(transport.setCommands == [0x82, 0x86, 0x84, 0x8A])
    #expect(receipt == CableSaveReceipt(backup: nil, lighting: CableLighting(block: try customBlock(), palette: originalPalette),
                                        perKey: same))
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

/// Same colours on another effect: only the change to 277, no 0x06 and no 0x86 reread.
@Test func cablePerKeyOnlyModeChangedSendsOnlyTheBlock() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = try await identifiedWriter(transport, clock, root: root)
    _ = try await writer.applyPerKey(try #require(PerKeyColors.parse(originalPerKey)), ensureCustomMode: true)
    #expect(transport.setCommands == [0x82, 0x86, 0x84, 0x8A, 0x04, 0x84, 0x8A])
    #expect(transport.block == (try customBlock()))
    #expect(transport.perKey == originalPerKey)
}

/// Without `ensureCustomMode` the mode is left as it is.
@Test func cablePerKeyWithoutEnsuringTheMode() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = try await identifiedWriter(transport, clock, root: root)
    _ = try await writer.applyPerKey(try escRed(), ensureCustomMode: false)
    #expect(transport.setCommands == [0x82, 0x86, 0x84, 0x8A, 0x06, 0x86])
    #expect(transport.block == original)
}

/// The reread differs from what was sent, or the keyboard ignored it: not confirmed, at once.
@Test func cablePerKeyRereadMismatch() async throws {
    for corrupt in [true, false] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root, block: try customBlock())
        if corrupt { transport.corruptsWrite = 0x06 } else { transport.ignoresWrites = true }
        let writer = try await identifiedWriter(transport, clock, root: root)
        do {
            _ = try await writer.applyPerKey(try escRed(), ensureCustomMode: true)
            Issue.record("debía fallar")
        } catch let CableError.writeNotConfirmed(backup, mismatch) {
            #expect(mismatch)
            #expect(try Data(contentsOf: backup.appendingPathComponent("perKey.bin")) == Data(originalPerKey))
        }
        #expect(transport.setCommands == [0x82, 0x86, 0x84, 0x8A, 0x06, 0x86], "corrupto \(corrupt)")
    }
}

/// The change to 277 does not read back as written: the 0x06 is never sent.
@Test func cablePerKeyStopsWhenTheModeIsNotConfirmed() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    transport.corruptsWrite = 0x04
    let writer = try await identifiedWriter(transport, clock, root: root)
    await #expect(throws: CableError.self) { try await writer.applyPerKey(try escRed(), ensureCustomMode: true) }
    #expect(transport.setCommands == [0x82, 0x86, 0x84, 0x8A, 0x04, 0x84])
    #expect(transport.perKey == originalPerKey)
}

/// Anything failing after the first write is «not confirmed», with the backup.
@Test func cablePerKeyFailureAfterWritingIsNotConfirmed() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root, block: try customBlock())
    transport.failGetsAfterWrite = CableError.noResponse
    let writer = try await identifiedWriter(transport, clock, root: root)
    do {
        _ = try await writer.applyPerKey(try escRed(), ensureCustomMode: true)
        Issue.record("debía fallar")
    } catch let CableError.writeNotConfirmed(backup, mismatch) {
        #expect(!mismatch)
        #expect(backup.lastPathComponent.hasSuffix("-f99Pro-cable"))
    }
    #expect(transport.setCommands == [0x82, 0x86, 0x84, 0x8A, 0x06, 0x86])
}

/// A per-key read of another length (here 377 bytes) or for another command stops everything
/// before any backup or write.
@Test func cablePerKeyWrongReadIsRefused() async throws {
    let header: [UInt8] = [0x06, 0x86, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01]
    var wrongCommand = header
    wrongCommand[1] = 0x84
    for reply in [header + Array(originalPerKey.prefix(377)), wrongCommand + originalPerKey, header] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root, block: try customBlock())
        transport.replyOverride[0x86] = reply
        let writer = try await identifiedWriter(transport, clock, root: root)
        await #expect(throws: CableError.unexpectedReply(command: 0x86)) {
            try await writer.applyPerKey(try escRed(), ensureCustomMode: true)
        }
        #expect(transport.setCommands == [0x82, 0x86])
        #expect(!FileManager.default.fileExists(atPath: root.path))
        await #expect(throws: CableError.unexpectedReply(command: 0x86)) { try await writer.readPerKey() }
    }
}

/// A block without the marker cannot be switched to 277: nothing backed up or written.
@Test func cablePerKeyBadBlockIsNotWritten() async throws {
    var noMarker = original
    noMarker[56] = 0x00
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root, block: noMarker)
    let writer = try await identifiedWriter(transport, clock, root: root)
    await #expect(throws: CableError.badBlock) { try await writer.applyPerKey(try escRed(), ensureCustomMode: true) }
    #expect(transport.setCommands == [0x82, 0x86, 0x84, 0x8A])
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

/// Typing once the reads are done: nothing is written and nothing was saved.
@Test func cablePerKeyWhileTyping() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root, block: try customBlock())
    let idle = FakeIdle(live: { transport.setCommands.contains(0x8A) ? (true, 0) : (false, 60) })
    let writer = makeWriter(transport, clock, root: root, idle: idle)
    _ = try await writer.identify()
    await #expect(throws: CableError.notSavedWhileTyping) {
        try await writer.applyPerKey(try escRed(), ensureCustomMode: true)
    }
    #expect(transport.setCommands == [0x82, 0x86, 0x84, 0x8A])
    #expect(transport.perKey == originalPerKey)
}

/// Typing that starts after the change to 277 (between the 0x04 and the 0x06) does not stop
/// the save: the 0x06 goes out with the same waits as without typing, and the save is confirmed.
@Test func cablePerKeyTypingAfterTheFirstWriteStillCompletes() async throws {
    func run(typingAfterFirstWrite: Bool) async throws -> (FakeCableTransport, [Duration]) {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        let idle = FakeIdle(live: {
            typingAfterFirstWrite && transport.setCommands.contains(0x04) ? (true, 0) : (false, 60)
        })
        let writer = makeWriter(transport, clock, root: root, idle: idle)
        _ = try await writer.identify()
        let start = clock.now()
        let receipt = try await writer.applyPerKey(try escRed(), ensureCustomMode: true)
        let painted = try escRed()
        #expect(receipt.perKey == painted)
        return (transport, transport.entries.dropFirst(2).map { $0.at - start })
    }
    let (typing, typingTimes) = try await run(typingAfterFirstWrite: true)
    let (_, quietTimes) = try await run(typingAfterFirstWrite: false)
    #expect(typing.setCommands == [0x82, 0x86, 0x84, 0x8A, 0x04, 0x84, 0x8A, 0x06, 0x86])
    let painted = try escRed()
    let custom = try customBlock()
    #expect(typing.perKey == painted.bytes && typing.block == custom)
    #expect(typingTimes == quietTimes)
}

/// Typing that starts between the 0x04 and the 0x0A of a lighting save, even a key held for
/// good: the 0x0A and the rereads still go out, ≥ 30 ms and 100 ms apart as always, and the
/// save is confirmed instead of being left half-written.
@Test func cableTypingAfterTheFirstWriteStillCompletes() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let idle = FakeIdle(live: { transport.setCommands.contains(0x04) ? (true, 0) : (false, 60) })
    let writer = makeWriter(transport, clock, root: root, idle: idle)
    _ = try await writer.identify()
    clock.advance(by: .seconds(1))
    let start = clock.now()
    let receipt = try await writer.apply(LightingSettings(mode: 1, brightness: 5, speed: 0, multicolor: false),
                                         color: (0x10, 0x20, 0x30))
    let entries = Array(transport.entries.dropFirst(2))
    #expect(entries.map(\.call) == [.set(0x84), .get, .set(0x8A), .get, .set(0x04), .set(0x0A),
                                    .set(0x84), .get, .set(0x8A), .get])
    // The same times as `cableApplyOrderBytesAndTimes`, with no one typing.
    #expect(entries.map { $0.at - start } == [.zero, .zero, .milliseconds(30), .milliseconds(30), .milliseconds(130),
                                              .milliseconds(230), .milliseconds(330), .milliseconds(330),
                                              .milliseconds(360), .milliseconds(360)])
    #expect(transport.palette[21...23] == [0x10, 0x20, 0x30])
    #expect(receipt.lighting.block == transport.block)

    // Outside a save, every SET still waits for the typing to stop.
    await #expect(throws: CableError.userTyping) { try await writer.readBattery() }
}

/// Refused before any send: no identity, or a model outside the list.
@Test func cablePerKeyRefusedBeforeSending() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    let writer = makeWriter(transport, clock)
    await #expect(throws: CableError.notIdentified) { try await writer.applyPerKey(.black, ensureCustomMode: true) }
    await #expect(throws: CableError.notIdentified) { try await writer.readPerKey() }
    await #expect(throws: CableError.notIdentified) { try await writer.readKeymap() }
    #expect(transport.calls.isEmpty)
    transport.modelCode = [0x03, 0x00, 0x00, 0x00, 0x03, 0x7C]  // H108
    _ = try await writer.identify()
    await #expect(throws: CableError.modelNotSupported) { try await writer.applyPerKey(.black, ensureCustomMode: true) }
    await #expect(throws: CableError.modelNotSupported) { try await writer.readPerKey() }
    await #expect(throws: CableError.modelNotSupported) { try await writer.readKeymap() }
    #expect(transport.setCommands == [0x82])
}

/// The two reads the app makes once per connection: exact frames, data as the keyboard holds it.
@Test func cableReadsPerKeyAndKeymap() async throws {
    let clock = VirtualClock()
    let transport = FakeCableTransport(clock: clock)
    transport.longReplies = true
    let writer = try await identifiedWriter(transport, clock, root: temporaryBackupRoot())
    #expect(try await writer.readPerKey() == PerKeyColors.parse(originalPerKey))
    #expect(try await writer.readKeymap() == realF99ProKeymap)
    #expect(transport.setCommands == [0x82, 0x86, 0x83])
    #expect(transport.frames[1] == expectedFrame([0x06, 0x86, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01], []))
    #expect(transport.frames[2] == expectedFrame([0x06, 0x83, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01], []))
}

/// A battery read asked for during a per-key save waits for the whole save (one turn each).
@Test func cablePerKeySaveTakesOneTurn() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = try await identifiedWriter(transport, clock, root: root)
    async let save = writer.applyPerKey(try escRed(), ensureCustomMode: true)
    async let battery = writer.readBattery()
    _ = try await (save, battery)
    let sets = Array(transport.setCommands.dropFirst())
    let saveSets: [UInt8] = [0x86, 0x84, 0x8A, 0x04, 0x84, 0x8A, 0x06, 0x86]
    #expect(sets == saveSets + [0x87] || sets == [0x87] + saveSets)
}
