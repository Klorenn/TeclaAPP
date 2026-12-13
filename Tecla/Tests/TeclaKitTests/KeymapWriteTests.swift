import Foundation
import Testing
@testable import TeclaKit

private let originalPalette = Array(realF99ProReceiverPalettes.prefix(483))

private func makeKeymapWriter(_ transport: FakeCableTransport, _ clock: VirtualClock, root: URL,
                    idle: FakeIdle = FakeIdle()) -> CableLightingWriter {
    CableLightingWriter(transport: transport, idle: idle, backups: BackupStore(root: root), clock: clock)
}

private func identified(_ transport: FakeCableTransport, _ clock: VirtualClock, root: URL,
                        idle: FakeIdle = FakeIdle()) async throws -> CableLightingWriter {
    let writer = makeKeymapWriter(transport, clock, root: root, idle: idle)
    _ = try await writer.identify()
    clock.advance(by: .seconds(1))
    return writer
}

private func reference() throws -> KeymapBlock { try #require(KeymapBlock(realF99ProKeymap)) }

/// Caps Lock → Left Control (PTM §H.1).
private let capsToControl = [KeymapChange(index: 3, action: .modifier(bits: 0x01), expected: .key(usage: 0x39))]

private var capsRemapped: [UInt8] { keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000) }

/// 520 bytes: the 0x03 frame of PTM §H.1 for `block` and `tail`.
private func keymapFrame(_ block: [UInt8], tail: [UInt8]) -> [UInt8] {
    [0x06, 0x03, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01] + block + tail + [0x5A, 0xA5]
}

private func readFrame(_ head: [UInt8]) -> [UInt8] { head + [UInt8](repeating: 0, count: 520 - head.count) }

/// Read 0x85 (how many macros there are), 0x83, then the lighting (0x84, 0x8A) for the backup;
/// one backup of the four blocks; ≥ 30 ms after the last SET, the 0x03; 100 ms, 0x83 again,
/// compared.
@Test func keymapSaveOrderBytesAndTimes() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = try await identified(transport, clock, root: root)
    let start = clock.now()

    let receipt = try await writer.applyKeymap(capsToControl, reference: try reference())
    let folder = try #require(receipt.backup)

    let entries = Array(transport.entries.dropFirst(2))
    #expect(entries.map(\.call) == [.set(0x85), .get, .set(0x83), .get, .set(0x84), .get, .set(0x8A), .get,
                                    .set(0x03), .set(0x83), .get])
    #expect(entries.map(\.backups) == [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1])
    #expect(entries.map { $0.at - start } == [.zero, .zero, .milliseconds(30), .milliseconds(30), .milliseconds(60),
                                              .milliseconds(60), .milliseconds(90), .milliseconds(90),
                                              .milliseconds(120), .milliseconds(220), .milliseconds(220)])
    let frames = Array(transport.frames.dropFirst(1))
    #expect(frames[0] == readFrame([0x06, 0x85, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02]))
    #expect(frames[1] == readFrame([0x06, 0x83, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01]))
    #expect(frames[4] == keymapFrame(capsRemapped, tail: [0, 0, 0, 0, 0, 0]))
    #expect(Array(frames[4][20..<24]) == [0x00, 0x01, 0x00, 0x00])
    #expect(frames[5] == frames[1])
    #expect(transport.keymap == capsRemapped)

    #expect(folder.lastPathComponent.hasSuffix("-f99Pro-cable"))
    #expect(try Data(contentsOf: folder.appendingPathComponent("keymap-0.bin")) == Data(realF99ProKeymap))
    #expect(try Data(contentsOf: folder.appendingPathComponent("lighting.bin")) == Data(realF99ProBlock))
    #expect(try Data(contentsOf: folder.appendingPathComponent("palette.bin")) == Data(originalPalette))
    #expect(try Data(contentsOf: folder.appendingPathComponent("macros.bin")) == Data([UInt8](repeating: 0, count: 512)))
    let manifests = try BackupStore(root: root).list()
    #expect(manifests.count == 1 && manifests.first?.blocks == ["keymap-0", "lighting", "macros", "palette"])
    #expect(receipt.keymap.bytes == capsRemapped)
}

/// The tail (frame 512–517) is what the same save's 0x83 reply carried at reply bytes 512–517,
/// or zeros when the reply is shorter than 518; the reread compares data 0–503 only.
@Test func keymapSaveTail() async throws {
    let extra: [UInt8] = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88]
    for (replyExtra, tail) in [(extra, Array(extra.prefix(6))), ([], [0, 0, 0, 0, 0, 0]),
                               (Array(extra.prefix(5)), [0, 0, 0, 0, 0, 0]), (Array(extra.prefix(6)), Array(extra.prefix(6)))] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        transport.keymapExtra = replyExtra
        let writer = try await identified(transport, clock, root: root)
        let raw = try await writer.readKeymapRaw()
        #expect(raw.block == realF99ProKeymap && raw.tail == tail, "\(replyExtra.count + 512) bytes")
        let receipt = try await writer.applyKeymap(capsToControl, reference: try reference())
        #expect(receipt.wroteAnything)
        #expect(transport.keymapTailWritten == tail, "\(replyExtra.count + 512) bytes")
        let written = try #require(transport.frames.last { $0[1] == 0x03 })
        #expect(written == keymapFrame(capsRemapped, tail: tail))
    }
}

/// The reread differs, or the keyboard ignored the write: not confirmed, with the backup.
@Test func keymapSaveRereadMismatch() async throws {
    for corrupt in [true, false] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        if corrupt { transport.corruptsWrite = 0x03 } else { transport.ignoresWrites = true }
        let writer = try await identified(transport, clock, root: root)
        do {
            _ = try await writer.applyKeymap(capsToControl, reference: try reference())
            Issue.record("debía fallar")
        } catch let CableError.writeNotConfirmed(backup, mismatch) {
            #expect(mismatch)
            #expect(try Data(contentsOf: backup.appendingPathComponent("keymap-0.bin")) == Data(realF99ProKeymap))
        }
        #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x03, 0x83], "corrupto \(corrupt)")
    }
}

/// Anything failing after the 0x03 is «not confirmed», with the backup.
@Test func keymapSaveFailureAfterWritingIsNotConfirmed() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    transport.failGetsAfterWrite = CableError.noResponse
    let writer = try await identified(transport, clock, root: root)
    do {
        _ = try await writer.applyKeymap(capsToControl, reference: try reference())
        Issue.record("debía fallar")
    } catch let CableError.writeNotConfirmed(backup, mismatch) {
        #expect(!mismatch)
        #expect(backup.lastPathComponent.hasSuffix("-f99Pro-cable"))
    }
    #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x03, 0x83])
}

/// The plan is refused from the fresh read: nothing more is read, backed up or written.
@Test func keymapSaveRefusedPlanSendsOnlyTheRead() async throws {
    let cases: [([KeymapChange], KeymapError)] = [
        ([KeymapChange(index: 59, action: .key(usage: 0x04), expected: .fn)], .locked(index: 59)),
        ([KeymapChange(index: 3, action: .other(raw: 0x0700_0004), expected: .key(usage: 0x39))], .notAssignable(index: 3)),
        ([KeymapChange(index: 3, action: .fn, expected: .key(usage: 0x39))], .notAssignable(index: 3)),
        ([KeymapChange(index: 3, action: .key(usage: 0x04), expected: .key(usage: 0x04))], .changedMeanwhile(indices: [3])),
        // The page on the keyboard is empty: no key can point at a macro.
        ([KeymapChange(index: 60, action: .macro(index: 0, count: 1), expected: .key(usage: 0x42))], .macroMissing(index: 60)),
        ([KeymapChange(index: 126, action: .key(usage: 0x04), expected: .key(usage: 0x04))], .outOfRange(index: 126)),
    ]
    for (changes, error) in cases {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        let writer = try await identified(transport, clock, root: root)
        await #expect(throws: error) { try await writer.applyKeymap(changes, reference: try reference()) }
        #expect(transport.setCommands == [0x82, 0x85, 0x83], "\(error)")
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

/// The keyboard already holds it: only the read, no backup, nothing written.
@Test func keymapSaveNothingToChange() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: capsRemapped)
    let writer = try await identified(transport, clock, root: root)
    let receipt = try await writer.applyKeymap([KeymapChange(index: 3, action: .modifier(bits: 0x01), expected: .modifier(bits: 0x01))],
                                               reference: try reference())
    #expect(receipt.backup == nil && !receipt.wroteAnything)
    #expect(receipt.keymap.bytes == capsRemapped)
    #expect(transport.setCommands == [0x82, 0x85, 0x83])
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

/// A 0x83 reply of another command or too short stops everything before any backup or write.
@Test func keymapSaveWrongRead() async throws {
    let header: [UInt8] = [0x06, 0x83, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01]
    var wrongCommand = header
    wrongCommand[1] = 0x84
    for reply in [header + Array(realF99ProKeymap.prefix(503)), wrongCommand + realF99ProKeymap, header] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        transport.replyOverride[0x83] = reply
        let writer = try await identified(transport, clock, root: root)
        await #expect(throws: CableError.unexpectedReply(command: 0x83)) {
            try await writer.applyKeymap(capsToControl, reference: try reference())
        }
        #expect(transport.setCommands == [0x82, 0x85, 0x83])
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

/// No identity, or a model outside the list: refused before anything is sent.
@Test func keymapSaveRefusedBeforeSending() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = makeKeymapWriter(transport, clock, root: root)
    await #expect(throws: CableError.notIdentified) { try await writer.applyKeymap(capsToControl, reference: try reference()) }
    await #expect(throws: CableError.notIdentified) { try await writer.readKeymapRaw() }
    #expect(transport.calls.isEmpty)
    transport.modelCode = [0x03, 0x00, 0x00, 0x00, 0x03, 0x7C]  // H108
    _ = try await writer.identify()
    await #expect(throws: CableError.modelNotSupported) {
        try await writer.applyKeymap(capsToControl, reference: try reference())
    }
    await #expect(throws: CableError.modelNotSupported) { try await writer.readKeymapRaw() }
    #expect(transport.setCommands == [0x82])
}

/// Typing holds the sends back as for lighting: the save goes on once the keys are idle; given up
/// before the write, nothing was written.
@Test func keymapSaveWaitsForTheTyping() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = makeKeymapWriter(transport, clock, root: root, idle: .typing(until: .seconds(3), on: clock))
    // The identity waits too: it goes out 0.4 s after the last key.
    _ = try await writer.identify()
    _ = try await writer.applyKeymap(capsToControl, reference: try reference())
    #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x03, 0x83])
    #expect(try #require(transport.entries.first).at >= .milliseconds(3400))
    #expect(transport.keymap == capsRemapped)

    let quiet = VirtualClock()
    let otherRoot = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: otherRoot) }
    let held = FakeCableTransport(clock: quiet, backupRoot: otherRoot)
    let idle = FakeIdle(live: { held.setCommands.contains(0x8A) ? (true, 0) : (false, 60) })
    let typing = makeKeymapWriter(held, quiet, root: otherRoot, idle: idle)
    _ = try await typing.identify()
    await #expect(throws: CableError.notSavedWhileTyping) {
        try await typing.applyKeymap(capsToControl, reference: try reference())
    }
    #expect(held.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A])
    #expect(held.keymap == realF99ProKeymap)
}

/// Typing that starts once the 0x03 has left does not hold back the reread.
@Test func keymapSaveTypingAfterTheWriteStillRereads() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let idle = FakeIdle(live: { transport.setCommands.contains(0x03) ? (true, 0) : (false, 60) })
    let writer = try await identified(transport, clock, root: root, idle: idle)
    let receipt = try await writer.applyKeymap(capsToControl, reference: try reference())
    #expect(receipt.keymap.bytes == capsRemapped)
    #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x03, 0x83])
}

/// Cancelled as the 0x03 leaves: the frame goes, and the reread still runs and confirms it.
@Test func keymapSaveCancelledAfterTheWriteStillRereads() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = try await identified(transport, clock, root: root)
    let handle = TaskHandle()
    transport.gate = { call in if call == .set(0x03) { handle.cancel() } }
    let reference = try reference()
    let save = cancellableSave(handle) { try await writer.applyKeymap(capsToControl, reference: reference) }
    let receipt = try await save.value
    #expect(receipt.keymap.bytes == capsRemapped && receipt.wroteAnything)
    #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x03, 0x83])
    let times = transport.entries.suffix(3).map(\.at)
    #expect(times[1] - times[0] == .milliseconds(100) && times[2] == times[1])  // the settle is kept too
}

/// Cancelled before the 0x03: nothing is written.
@Test func keymapSaveCancelledBeforeTheWriteSendsNothing() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    let writer = try await identified(transport, clock, root: root)
    let handle = TaskHandle()
    transport.gate = { call in if call == .set(0x8A) { handle.cancel() } }
    let reference = try reference()
    let save = cancellableSave(handle) { try await writer.applyKeymap(capsToControl, reference: reference) }
    await #expect(throws: CancellationError.self) { try await save.value }
    #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A])
    #expect(transport.keymap == realF99ProKeymap)
}

/// Runs `save` as a task that `handle` can cancel from inside the fake.
private func cancellableSave<T: Sendable>(_ handle: TaskHandle,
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

/// A 0x83 that answers with the right header but a zeroed map (or Fn gone) is never written back.
@Test func keymapSaveRefusesAnImplausibleRead() async throws {
    let reference = try reference()
    for keymapRead in [[UInt8](repeating: 0, count: 504), keymap(realF99ProKeymap, setting: 59, to: 0x0000_0004)] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: keymapRead)
        let writer = try await identified(transport, clock, root: root)
        let fresh = try #require(KeymapBlock(keymapRead))
        // Zeros: every key the reference has; Fn gone: that key only.
        let indices = keymapRead.allSatisfy { $0 == 0 } ? (0..<126).filter { reference[$0] != .empty } : [59]
        await #expect(throws: KeymapError.implausibleBlock(indices: indices)) {
            try await writer.applyKeymap([KeymapChange(index: 60, action: .key(usage: 0x43), expected: fresh[60])],
                                         reference: reference)
        }
        #expect(transport.setCommands == [0x82, 0x85, 0x83])
        #expect(!FileManager.default.fileExists(atPath: root.path))
        #expect(transport.keymap == keymapRead)
    }
}

/// The key map save learns how many macros the keyboard has from the 0x85 of the same save: a
/// key may point at one that exists; an unreadable page counts as none; a failed 0x85 stops
/// everything before the 0x83.
@Test func keymapSaveCountsTheMacrosOnTheKeyboard() async throws {
    let tap = [MacroEvent(kind: .key, down: true, code: 0x04, delay: 10), MacroEvent(kind: .key, down: false, code: 0x04, delay: 10)]
    let m1 = try MacroPage(macros: [try Macro(name: "M1", events: tap)]).bytes
    var unreadable = m1
    unreadable[0] = 0x05
    let toMacro0 = [KeymapChange(index: 60, action: .macro(index: 0, count: 3), expected: .key(usage: 0x42))]
    let toMacro1 = [KeymapChange(index: 60, action: .macro(index: 1, count: 1), expected: .key(usage: 0x42))]
    for (page, changes, error) in [(m1, toMacro0, nil), (m1, toMacro1, KeymapError.macroMissing(index: 60)),
                                   (unreadable, toMacro0, KeymapError.macroMissing(index: 60))] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        transport.macros = page
        let writer = try await identified(transport, clock, root: root)
        if let error {
            await #expect(throws: error) { try await writer.applyKeymap(changes, reference: try reference()) }
            #expect(transport.setCommands == [0x82, 0x85, 0x83])
        } else {
            let receipt = try await writer.applyKeymap(changes, reference: try reference())
            #expect(Array(transport.keymap[240..<244]) == [0x03, 0x01, 0x03, 0x00])
            let folder = try #require(receipt.backup)
            #expect(try Data(contentsOf: folder.appendingPathComponent("macros.bin")) == Data(m1))
        }
    }
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    transport.failGet[0x85] = CableError.noResponse
    let writer = try await identified(transport, clock, root: root)
    await #expect(throws: CableError.noResponse) { try await writer.applyKeymap(capsToControl, reference: try reference()) }
    #expect(transport.setCommands == [0x82, 0x85])
}

/// The 0x03 is built in one place only: `CableLightingWriter.writeKeymapConfirmed`, which sends
/// it once and rereads; its callers (`saveKeymap`, `restore`) run `KeymapPlan` and back up first.
@Test func keymapWriteIsBuiltOnlyBySaveKeymap() throws {
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources", isDirectory: true)
    let files = (FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
        .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }) ?? []
    #expect(files.count > 40)
    var found: [String: Int] = [:]
    for file in files {
        let text = try String(contentsOf: file, encoding: .utf8)
        let count = text.components(separatedBy: ".writeKeymap(").count - 1
        if count > 0 { found[file.lastPathComponent] = count }
    }
    #expect(Set(found.keys) == ["CableFrame.swift", "CableLightingWriter.swift"], "\(found)")
    #expect(found["CableLightingWriter.swift"] == 1)
    let writer = try String(contentsOf: sources.appendingPathComponent("TeclaKit/Cable/CableLightingWriter.swift"),
                            encoding: .utf8)
    let method = try #require(writer.range(of: "    private func writeKeymapConfirmed("))
    let end = try #require(writer.range(of: "\n    }\n", range: method.upperBound ..< writer.endIndex))
    #expect(writer[method.lowerBound ..< end.upperBound].contains(".writeKeymap("))
    // The helper checks nothing itself: only the methods that read, check and back up call it.
    #expect(try callers(of: "writeKeymapConfirmed") == ["saveKeymap", "writeRestoredKeymap"])
}

/// The methods of `CableLightingWriter` that call `name(`, one entry per call, in source order;
/// a call anywhere else in `Sources` is listed as `file:` + the file name.
func callers(of name: String) throws -> [String] {
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources", isDirectory: true)
    let files = (FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
        .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }) ?? []
    var found: [String] = []
    for file in files where file.lastPathComponent != "CableLightingWriter.swift" {
        if try String(contentsOf: file, encoding: .utf8).contains(name + "(") { found.append("file:" + file.lastPathComponent) }
    }
    let writer = try String(contentsOf: sources.appendingPathComponent("TeclaKit/Cable/CableLightingWriter.swift"),
                            encoding: .utf8)
    var method = ""
    for line in writer.split(separator: "\n", omittingEmptySubsequences: false) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if let range = trimmed.range(of: "func ") {
            let declared = trimmed[range.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            method = String(declared)
            if method == name { continue }  // its own declaration
        }
        if trimmed.hasPrefix("//") { continue }
        let calls = line.components(separatedBy: name + "(").count - 1
        found += Array(repeating: method, count: calls)
    }
    return found
}
