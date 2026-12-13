import Foundation
import Testing
@testable import TeclaKit

private let originalPalette = Array(realF99ProReceiverPalettes.prefix(483))
private let emptyPage = [UInt8](repeating: 0, count: 512)

private func makeMacroWriter(_ transport: FakeCableTransport, _ clock: VirtualClock, root: URL,
                             idle: FakeIdle = FakeIdle()) -> CableLightingWriter {
    CableLightingWriter(transport: transport, idle: idle, backups: BackupStore(root: root), clock: clock)
}

private func identified(_ transport: FakeCableTransport, _ clock: VirtualClock, root: URL,
                        idle: FakeIdle = FakeIdle()) async throws -> CableLightingWriter {
    let writer = makeMacroWriter(transport, clock, root: root, idle: idle)
    _ = try await writer.identify()
    clock.advance(by: .seconds(1))
    return writer
}

private func tap(_ code: UInt8, _ release: UInt32 = 10) -> [MacroEvent] {
    [MacroEvent(kind: .key, down: true, code: code, delay: 10), MacroEvent(kind: .key, down: false, code: code, delay: release)]
}

/// PTM §H.2: «M1» = a↓10, a↑50, b↓10, b↑10.
private func m1Page() throws -> MacroPage {
    try MacroPage(macros: [try Macro(name: "M1", events: tap(0x04, 50) + tap(0x05))])
}

private func page(_ names: [String]) throws -> MacroPage {
    try MacroPage(macros: names.enumerated().map { try Macro(name: $1, events: tap(UInt8(0x04 + $0))) })
}

/// PTM §H.2 step 4, literal.
private let h2Frame: [UInt8] = [0x06, 0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00,
                                0x04, 0x00, 0x13, 0x00, 0x02, 0x4D, 0x31, 0x00, 0x00, 0x0A, 0x04, 0x80, 0x00, 0x32, 0x04,
                                0x00, 0x00, 0x0A, 0x05, 0x80, 0x00, 0x0A, 0x05] + [UInt8](repeating: 0, count: 489)

private func readFrame(_ head: [UInt8]) -> [UInt8] { head + [UInt8](repeating: 0, count: 520 - head.count) }

private func pointing(_ keymap: [UInt8], key: Int, at index: UInt8) -> [UInt8] {
    var copy = keymap
    copy.replaceSubrange(4 * key ..< 4 * key + 4, with: [0x03, 0x01, 0x01, index])
    return copy
}

@Test func macroReadIsTheWholePage() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    transport.macros = try m1Page().bytes
    let writer = try await identified(transport, clock, root: root)
    #expect(try await writer.readMacros() == (try m1Page()).bytes)
    #expect(transport.frames.last == readFrame([0x06, 0x85, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02]))
    // A reply shorter than 8 + 512, or of another command.
    transport.replyOverride[0x85] = [0x06, 0x85, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02] + Array(emptyPage.prefix(511))
    await #expect(throws: CableError.unexpectedReply(command: 0x85)) { try await writer.readMacros() }
    let unidentified = makeMacroWriter(transport, clock, root: root)
    await #expect(throws: CableError.notIdentified) { try await unidentified.readMacros() }
}

/// Read 0x85, then 0x83 for the keys that use macros, then the lighting for the backup; one
/// backup of the four blocks; ≥ 30 ms after the last SET, the 0x05 of PTM §H.2; 100 ms, 0x85
/// again, compared on the 512 bytes.
@Test func macroSaveOrderBytesAndTimes() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = try await identified(transport, clock, root: root)
    let start = clock.now()

    let receipt = try await writer.applyMacros(try m1Page())
    let folder = try #require(receipt.backup)

    let entries = Array(transport.entries.dropFirst(2))
    #expect(entries.map(\.call) == [.set(0x85), .get, .set(0x83), .get, .set(0x84), .get, .set(0x8A), .get,
                                    .set(0x05), .set(0x85), .get])
    #expect(entries.map(\.backups) == [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1])
    #expect(entries.map { $0.at - start } == [.zero, .zero, .milliseconds(30), .milliseconds(30), .milliseconds(60),
                                              .milliseconds(60), .milliseconds(90), .milliseconds(90),
                                              .milliseconds(120), .milliseconds(220), .milliseconds(220)])
    let frames = Array(transport.frames.dropFirst(1))
    #expect(frames[0] == readFrame([0x06, 0x85, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02]))
    #expect(frames[1] == readFrame([0x06, 0x83, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01]))
    #expect(frames[4] == h2Frame)
    #expect(frames[5] == frames[0])
    #expect(transport.macros == Array(h2Frame[8...]))

    #expect(folder.lastPathComponent.hasSuffix("-f99Pro-cable"))
    #expect(try Data(contentsOf: folder.appendingPathComponent("macros.bin")) == Data(emptyPage))
    #expect(try Data(contentsOf: folder.appendingPathComponent("keymap-0.bin")) == Data(realF99ProKeymap))
    #expect(try Data(contentsOf: folder.appendingPathComponent("lighting.bin")) == Data(realF99ProBlock))
    #expect(try Data(contentsOf: folder.appendingPathComponent("palette.bin")) == Data(originalPalette))
    #expect(try BackupStore(root: root).list().first?.blocks == ["keymap-0", "lighting", "macros", "palette"])
    #expect(receipt.page == (try m1Page()) && receipt.wroteAnything)
}

/// A page on the keyboard that is not empty and not Tecla's is never replaced: only the 0x85 goes.
@Test func macroSaveRefusesAnUnreadablePage() async throws {
    var hubCarry = try page(["M1", "M2"]).bytes
    hubCarry[5] = 0x01  // the second offset with a wrong high byte (PTM §D.11)
    for onKeyboard in [[UInt8](repeating: 0xFF, count: 512), hubCarry] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        transport.macros = onKeyboard
        let writer = try await identified(transport, clock, root: root)
        for page in [try m1Page(), try MacroPage(macros: [])] {
            await #expect(throws: MacroError.unreadablePage) { try await writer.applyMacros(page) }
        }
        #expect(transport.setCommands == [0x82, 0x85, 0x85])
        #expect(transport.macros == onKeyboard)
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

/// A key that uses a macro that would go, move or appear: refused after the 0x83; a macro deleted
/// from the middle: refused too. Nothing is backed up or written.
@Test func macroSaveRefusedByTheKeys() async throws {
    let cases: [(keyboard: [String], keymap: [UInt8], new: [String], error: MacroError)] = [
        (["M1"], pointing(realF99ProKeymap, key: 60, at: 0), [], .inUse(index: 0)),
        (["A", "B"], pointing(realF99ProKeymap, key: 60, at: 1), ["B", "A"], .inUse(index: 1)),
        (["A"], pointing(realF99ProKeymap, key: 60, at: 1), ["A", "B"], .inUse(index: 1)),
        (["A", "B", "C"], realF99ProKeymap, ["A", "C"], .notLast),
    ]
    for (keyboard, keymap, new, error) in cases {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: keymap)
        transport.macros = try page(keyboard).bytes
        let writer = try await identified(transport, clock, root: root)
        await #expect(throws: error) { try await writer.applyMacros(try page(new)) }
        #expect(transport.setCommands == [0x82, 0x85, 0x83], "\(error)")
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

/// The keyboard already holds the page: only the 0x85, no backup, nothing written.
@Test func macroSaveNothingToChange() async throws {
    for onKeyboard in [try m1Page(), try MacroPage(macros: [])] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        transport.macros = onKeyboard.bytes
        let writer = try await identified(transport, clock, root: root)
        let receipt = try await writer.applyMacros(onKeyboard)
        #expect(receipt.backup == nil && !receipt.wroteAnything && receipt.page == onKeyboard)
        #expect(transport.setCommands == [0x82, 0x85])
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

/// Deleting the last macro, and all of them, writes the page (512 zeros for none).
@Test func macroSaveDeletesTheLast() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    transport.macros = try page(["A", "B"]).bytes
    let writer = try await identified(transport, clock, root: root)
    _ = try await writer.applyMacros(try page(["A"]))
    #expect(transport.macros == (try page(["A"])).bytes)
    _ = try await writer.applyMacros(try MacroPage(macros: []))
    #expect(transport.macros == emptyPage)
    #expect(transport.frames.last { $0[1] == 0x05 } == [0x06, 0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00] + emptyPage)
}

/// The reread differs, the keyboard ignored the write, or it stopped answering: not confirmed,
/// with the backup.
@Test func macroSaveNotConfirmed() async throws {
    for failure in 0..<3 {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        switch failure {
        case 0: transport.corruptsWrite = 0x05
        case 1: transport.ignoresWrites = true
        default: transport.failGetsAfterWrite = CableError.noResponse
        }
        let writer = try await identified(transport, clock, root: root)
        do {
            _ = try await writer.applyMacros(try m1Page())
            Issue.record("debía fallar")
        } catch let CableError.writeNotConfirmed(backup, mismatch) {
            #expect(mismatch == (failure < 2))
            #expect(try Data(contentsOf: backup.appendingPathComponent("macros.bin")) == Data(emptyPage))
        }
        #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x05, 0x85], "\(failure)")
    }
}

/// Typing holds the sends back up to the 0x05; given up before it, nothing was written. Typing
/// after the 0x05 does not hold back the reread.
@Test func macroSaveAndTheTyping() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let held = FakeCableTransport(clock: clock, backupRoot: root)
    let idle = FakeIdle(live: { held.setCommands.contains(0x8A) ? (true, 0) : (false, 60) })
    let typing = try await identified(held, clock, root: root, idle: idle)
    await #expect(throws: CableError.notSavedWhileTyping) { try await typing.applyMacros(try m1Page()) }
    #expect(held.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A])
    #expect(held.macros == emptyPage)

    let after = FakeCableTransport(clock: clock, backupRoot: root)
    let late = FakeIdle(live: { after.setCommands.contains(0x05) ? (true, 0) : (false, 60) })
    let writer = try await identified(after, clock, root: root, idle: late)
    let receipt = try await writer.applyMacros(try m1Page())
    #expect(receipt.wroteAnything && after.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x05, 0x85])
}

/// Cancelled as the 0x05 leaves: the reread still runs and confirms it. Cancelled before: nothing.
@Test func macroSaveCancellation() async throws {
    for (cancelAt, writes) in [(UInt8(0x05), true), (0x8A, false)] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        let writer = try await identified(transport, clock, root: root)
        let handle = TaskHandle()
        transport.gate = { call in if call == .set(cancelAt) { handle.cancel() } }
        let page = try m1Page()
        let (ready, readySink) = AsyncStream.makeStream(of: Void.self)
        let save = Task {
            for await _ in ready { break }
            return try await writer.applyMacros(page)
        }
        handle.set(save)
        readySink.yield()
        if writes {
            let receipt = try await save.value
            #expect(receipt.wroteAnything && transport.macros == page.bytes)
            #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x05, 0x85])
            let times = transport.entries.suffix(3).map(\.at)
            #expect(times[1] - times[0] == .milliseconds(100) && times[2] == times[1])
        } else {
            await #expect(throws: CancellationError.self) { try await save.value }
            #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A])
            #expect(transport.macros == emptyPage)
        }
    }
}

/// No identity, or a model outside the list: refused before anything is sent.
@Test func macroSaveRefusedBeforeSending() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = makeMacroWriter(transport, clock, root: root)
    await #expect(throws: CableError.notIdentified) { try await writer.applyMacros(try m1Page()) }
    #expect(transport.calls.isEmpty)
    transport.modelCode = [0x03, 0x00, 0x00, 0x00, 0x03, 0x7C]  // H108
    _ = try await writer.identify()
    await #expect(throws: CableError.modelNotSupported) { try await writer.applyMacros(try m1Page()) }
    await #expect(throws: CableError.modelNotSupported) { try await writer.readMacros() }
    #expect(transport.setCommands == [0x82])
}

/// The 0x05 is built in one place only: `CableLightingWriter.writeMacrosConfirmed`, which sends
/// it once and rereads; its callers (`saveMacros`, `restore`) check and back up first.
@Test func macroWriteIsBuiltOnlyBySaveMacros() throws {
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources", isDirectory: true)
    let files = (FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
        .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }) ?? []
    #expect(files.count > 40)
    var found: [String: Int] = [:]
    for file in files {
        let text = try String(contentsOf: file, encoding: .utf8)
        let count = text.components(separatedBy: ".writeMacros(").count - 1
        if count > 0 { found[file.lastPathComponent] = count }
    }
    #expect(Set(found.keys) == ["CableFrame.swift", "CableLightingWriter.swift"], "\(found)")
    #expect(found["CableLightingWriter.swift"] == 1)
    let writer = try String(contentsOf: sources.appendingPathComponent("TeclaKit/Cable/CableLightingWriter.swift"),
                            encoding: .utf8)
    let method = try #require(writer.range(of: "    private func writeMacrosConfirmed("))
    let end = try #require(writer.range(of: "\n    }\n", range: method.upperBound ..< writer.endIndex))
    #expect(writer[method.lowerBound ..< end.upperBound].contains(".writeMacros("))
    // The helper checks nothing itself: only the methods that read, check and back up call it.
    #expect(try callers(of: "writeMacrosConfirmed") == ["saveMacros", "restoreBoth"])
}

/// The 0x83 a macro save reads to find the keys that use macros must look like this keyboard's
/// map: with no Fn at all it is refused; with the reference map, by the full rule. Nothing more
/// is sent, nothing backed up.
@Test func macroSaveRefusesAnImplausibleKeymap() async throws {
    let reference = try #require(KeymapBlock(realF99ProKeymap))
    let cases: [([UInt8], KeymapBlock?, KeymapError)] = [
        ([UInt8](repeating: 0, count: 504), nil, .implausibleBlock(indices: [])),
        ([UInt8](repeating: 0, count: 504), reference,
         .implausibleBlock(indices: (0..<126).filter { reference[$0] != .empty })),
        (keymap(realF99ProKeymap, setting: 59, to: 0x0000_0004), nil, .implausibleBlock(indices: [])),
        (keymap(realF99ProKeymap, setting: 59, to: 0x0000_0004), reference, .implausibleBlock(indices: [59])),
        (keymap(realF99ProKeymap, setting: 3, to: 0x0000_0000), reference, .implausibleBlock(indices: [3])),
    ]
    for (map, reference, error) in cases {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: map)
        transport.macros = try page(["A", "B"]).bytes
        let writer = try await identified(transport, clock, root: root)
        await #expect(throws: error) { try await writer.applyMacros(try page(["A"]), reference: reference) }
        #expect(transport.setCommands == [0x82, 0x85, 0x83], "\(error)")
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
    // The real map with the reference: accepted.
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = try await identified(transport, clock, root: root)
    #expect(try await writer.applyMacros(try m1Page(), reference: reference).wroteAnything)
}

/// A keyboard that stamps `5A A5` into page bytes 126–127: the write is confirmed (only that
/// difference is forgiven), the page reads as Tecla's afterwards, and the same page again is
/// nothing to change. Any other difference is still not confirmed.
@Test func macroSaveWithAStampingFirmware() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    transport.stampsMarker = true
    let writer = try await identified(transport, clock, root: root)
    let receipt = try await writer.applyMacros(try m1Page())
    let m1 = try m1Page()
    #expect(receipt.wroteAnything && receipt.page == m1)
    #expect(Array(transport.macros[126..<128]) == [0x5A, 0xA5])
    // What went out is canonical, zeros at 126–127.
    #expect(transport.frames.last { $0[1] == 0x05 } == h2Frame)
    let read = try await writer.readMacros()
    #expect(MacroPageState(read) == .page(try m1Page()))
    let again = try await writer.applyMacros(try m1Page())
    #expect(!again.wroteAnything)
    _ = try await writer.applyMacros(try page(["M1", "M2"]))
    #expect(MacroPage.read(transport.macros) == (try page(["M1", "M2"])))
    // A key map save counts the stamped page's macros.
    _ = try await writer.applyKeymap([KeymapChange(index: 60, action: .macro(index: 1, count: 1), expected: .key(usage: 0x42))],
                                     reference: try #require(KeymapBlock(realF99ProKeymap)))
    #expect(Array(transport.keymap[240..<244]) == [0x03, 0x01, 0x01, 0x01])

    let other = FakeCableTransport(clock: clock, backupRoot: root)
    other.stampsMarker = true
    other.corruptsWrite = 0x05
    let broken = try await identified(other, clock, root: root)
    await #expect(throws: CableError.self) { try await broken.applyMacros(try m1Page()) }
}
