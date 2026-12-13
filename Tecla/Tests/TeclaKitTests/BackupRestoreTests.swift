import Foundation
import Testing
@testable import TeclaKit

private let f99ProIdentity = Identity(code: ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58]), firmware: [])

private func tap(_ code: UInt8) -> [MacroEvent] {
    [MacroEvent(kind: .key, down: true, code: code, delay: 10), MacroEvent(kind: .key, down: false, code: code, delay: 10)]
}

private func page(_ names: [String]) throws -> MacroPage {
    try MacroPage(macros: names.enumerated().map { try Macro(name: $1, events: tap(UInt8(0x04 + $0))) })
}

/// `keymap` with key `key` pointing at macro `index` (mode 1, once).
private func pointing(_ keymap: [UInt8], key: Int, at index: UInt8) -> [UInt8] {
    var copy = keymap
    copy.replaceSubrange(4 * key ..< 4 * key + 4, with: [0x03, 0x01, 0x01, index])
    return copy
}

private func reference() throws -> KeymapBlock { try #require(KeymapBlock(realF99ProKeymap)) }

// MARK: - Store

/// `list()` gives each backup its folder (never written to `manifest.json`), and `blocks(of:)`
/// reads its `.bin` files back by name.
@Test func backupManifestFolderAndBlocks() throws {
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = BackupStore(root: root)
    let macros = try page(["M1"]).bytes
    let folder = try store.save(identity: f99ProIdentity, model: .f99Pro,
                                blocks: ["keymap-0": realF99ProKeymap, "macros": macros, "lighting": realF99ProBlock],
                                lighting: nil, date: Date(timeIntervalSince1970: 1_800_000_000), channel: .cable)
    let manifest = try #require(store.list().first)
    #expect(manifest.folder.standardizedFileURL == folder.standardizedFileURL)
    let json = try String(contentsOf: folder.appendingPathComponent("manifest.json"), encoding: .utf8)
    #expect(!json.contains("folder") && !json.contains(root.lastPathComponent))
    let blocks = try store.blocks(of: manifest)
    #expect(blocks == ["keymap-0": realF99ProKeymap, "macros": macros, "lighting": realF99ProBlock])
}

/// A backup written before this version (no keymap, no macros) still lists and loads; a block the
/// manifest names but whose file is gone is an error.
@Test func backupOldManifestStillLoads() throws {
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appendingPathComponent("2026-12-01_100000-f99Pro-cable", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let json = """
    {
      "blocks" : ["lighting", "palette"],
      "channel" : "cable",
      "code" : "03 00 00 00 01 58",
      "date" : "2026-12-01T10:00:00Z",
      "firmware" : "",
      "model" : "F99 Pro"
    }
    """
    try Data(json.utf8).write(to: folder.appendingPathComponent("manifest.json"))
    try Data(realF99ProBlock).write(to: folder.appendingPathComponent("lighting.bin"))
    try Data([1, 2, 3]).write(to: folder.appendingPathComponent("palette.bin"))
    let store = BackupStore(root: root)
    let manifest = try #require(store.list().first)
    #expect(manifest.blocks == ["lighting", "palette"] && manifest.folder.lastPathComponent == folder.lastPathComponent)
    #expect(try store.blocks(of: manifest) == ["lighting": realF99ProBlock, "palette": [1, 2, 3]])
    let source = RestoreSource(manifest: manifest, blocks: try store.blocks(of: manifest))
    #expect(source.keymap == nil && source.macros == nil && !source.hasAnything)
    try FileManager.default.removeItem(at: folder.appendingPathComponent("palette.bin"))
    #expect(throws: (any Error).self) { try store.blocks(of: manifest) }
}

/// What a backup can restore: `keymap-0` of 504 bytes, `macros` only as a canonical page or 512
/// zeros; from the cable or the receiver alike. Anything else is listed as unusable.
@Test func restoreSourceFromBlocks() throws {
    let manifest = BackupManifest(date: Date(), model: "F99 Pro", code: "03 00 00 00 01 58", firmware: "",
                                  channel: "receptor", blocks: ["keymap-0", "macros"],
                                  folder: URL(fileURLWithPath: "/copias/x"))
    let good = RestoreSource(manifest: manifest, blocks: ["keymap-0": realF99ProKeymap,
                                                          "macros": [UInt8](repeating: 0, count: 512)])
    #expect(good.keymap?.bytes == realF99ProKeymap && good.macros == [UInt8](repeating: 0, count: 512))
    #expect(good.macroPage == (try MacroPage(macros: [])) && good.unusable.isEmpty && good.hasAnything)
    #expect(good.code == "03 00 00 00 01 58")
    // A page the firmware stamped with `5A A5` at 126–127 counts as the page without it.
    var stamped = try page(["M1"]).bytes
    stamped[126] = 0x5A
    stamped[127] = 0xA5
    let marked = RestoreSource(manifest: manifest, blocks: ["macros": stamped])
    let m1 = try page(["M1"]).bytes
    #expect(marked.macros == m1 && marked.unusable.isEmpty)
    let bad = RestoreSource(manifest: manifest, blocks: ["keymap-0": Array(realF99ProKeymap.prefix(500)),
                                                         "macros": [UInt8](repeating: 0xFF, count: 512)])
    #expect(bad.keymap == nil && bad.macros == nil && bad.unusable == ["keymap-0", "macros"] && !bad.hasAnything)
}

// MARK: - Plan

/// One change per index that differs; locked keys and values that may not be written are
/// skipped, each with its reason; a key pointing at a macro is restored only if that macro will
/// exist and the macros come from the same backup.
@Test func keymapPlanRestoring() throws {
    let reference = try reference()
    var current = keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000)          // Caps Lock → LCtrl
    current = keymap(current, setting: 60, to: 0x0000_0004)                         // F9 → A
    let fresh = try #require(KeymapBlock(current))
    var saved = keymap(realF99ProKeymap, setting: 10, to: 0x0700_0004)              // a «special» value
    saved = keymap(saved, setting: 59, to: 0x0000_0004)                             // Fn changed
    saved = pointing(saved, key: 61, at: 0)                                         // F10 → macro 0
    saved = keymap(saved, setting: 4, to: 0x0000_0000)                              // a key emptied
    let backup = try #require(KeymapBlock(saved))

    let none = try KeymapPlan.restoring(backup, onto: fresh, reference: reference, macroCount: 0, macrosFromBackup: true)
    #expect(none.changes.map(\.index) == [3, 60])
    #expect(none.changes.map(\.action) == [backup[3], backup[60]])
    #expect(none.changes.map(\.expected) == [fresh[3], fresh[60]])
    #expect(none.skips == [RestoreSkip(index: 4, reason: .notWritable), RestoreSkip(index: 10, reason: .notWritable),
                           RestoreSkip(index: 59, reason: .locked), RestoreSkip(index: 61, reason: .macroMissing)])
    let one = try KeymapPlan.restoring(backup, onto: fresh, reference: reference, macroCount: 1, macrosFromBackup: true)
    #expect(one.changes.map(\.index) == [3, 60, 61] && one.skips.map(\.index) == [4, 10, 59])
    // The macros on the keyboard are not the backup's: a macro key is never repointed by index.
    let other = try KeymapPlan.restoring(backup, onto: fresh, reference: reference, macroCount: 1, macrosFromBackup: false)
    #expect(other.changes.map(\.index) == [3, 60])
    #expect(other.skips.last == RestoreSkip(index: 61, reason: .macroNotFromBackup))
    // What it plans goes through `apply`.
    let planned = try KeymapPlan.apply(one.changes, to: fresh, reference: reference, macroCount: 1)
    #expect(planned.changedIndices(from: fresh) == [3, 60, 61])
    // Nothing differs: no changes, nothing skipped.
    let same = try KeymapPlan.restoring(fresh, onto: fresh, reference: reference, macroCount: 0, macrosFromBackup: true)
    #expect(same.changes.isEmpty && same.skips.isEmpty)
    // A fresh read that is not this keyboard's map is refused as a whole.
    let zeros = try #require(KeymapBlock([UInt8](repeating: 0, count: 504)))
    let everyKey = (0..<KeymapBlock.entryCount).filter { reference[$0] != .empty }
    #expect(throws: KeymapError.implausibleBlock(indices: everyKey)) {
        try KeymapPlan.restoring(backup, onto: zeros, reference: reference, macroCount: 0, macrosFromBackup: true)
    }
}

// MARK: - Restore by cable

private func identified(_ transport: FakeCableTransport, _ clock: VirtualClock, root: URL,
                        idle: FakeIdle = FakeIdle()) async throws -> CableLightingWriter {
    let writer = CableLightingWriter(transport: transport, idle: idle, backups: BackupStore(root: root), clock: clock)
    _ = try await writer.identify()
    clock.advance(by: .seconds(1))
    return writer
}

private let emptyPage = [UInt8](repeating: 0, count: 512)

/// Every check first (0x85, 0x83), then one backup of the state before the restore, then the
/// macros (0x05, reread) and the key map (0x03, reread).
@Test func restoreChecksFirstThenWritesBoth() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    var current = keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000)
    current = keymap(current, setting: 10, to: 0x0000_0004)
    let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: current)
    let writer = try await identified(transport, clock, root: root)
    var saved = pointing(realF99ProKeymap, key: 60, at: 0)       // F9 → M1 in the backup
    saved = keymap(saved, setting: 59, to: 0x0000_0004)          // Fn changed: skipped
    let macros = try page(["M1"]).bytes
    let backup = try #require(KeymapBlock(saved))
    let start = clock.now()

    let receipt = try await writer.restore(keymap: backup, macros: macros, restoresMacros: true, reference: try reference())

    let entries = Array(transport.entries.dropFirst(2))
    #expect(entries.map(\.call) == [.set(0x85), .get, .set(0x83), .get, .set(0x84), .get, .set(0x8A), .get,
                                    .set(0x05), .set(0x85), .get, .set(0x03), .set(0x83), .get])
    #expect(entries.map(\.backups) == [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1])
    #expect(entries.map { $0.at - start } == [.zero, .zero, .milliseconds(30), .milliseconds(30), .milliseconds(60),
                                              .milliseconds(60), .milliseconds(90), .milliseconds(90),
                                              .milliseconds(120), .milliseconds(220), .milliseconds(220),
                                              .milliseconds(250), .milliseconds(350), .milliseconds(350)])
    let expected = pointing(realF99ProKeymap, key: 60, at: 0)
    #expect(transport.macros == macros && transport.keymap == expected)
    #expect(receipt.skips == [RestoreSkip(index: 59, reason: .locked)] && receipt.skipped == [59])
    let folder = try #require(receipt.backup)
    #expect(receipt.macros == MacroSaveReceipt(backup: folder, page: try page(["M1"])))
    #expect(receipt.keymap?.keymap.bytes == expected && receipt.keymap?.backup == folder && receipt.wroteAnything)
    // One backup: what the keyboard had before the restore.
    #expect(try BackupStore(root: root).list().count == 1)
    #expect(try Data(contentsOf: folder.appendingPathComponent("macros.bin")) == Data(emptyPage))
    #expect(try Data(contentsOf: folder.appendingPathComponent("keymap-0.bin")) == Data(current))
}

/// Only the asked parts; nothing differs: nothing written; a backup page that is not Tecla's is
/// refused before anything is sent.
@Test func restoreParts() async throws {
    let macros = try page(["M1"]).bytes
    do {  // Key map only.
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000))
        let writer = try await identified(transport, clock, root: root)
        let receipt = try await writer.restore(keymap: try reference(), macros: macros, restoresMacros: false, reference: try reference())
        #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x03, 0x83])
        #expect(transport.keymap == realF99ProKeymap && transport.macros == emptyPage)
        #expect(receipt.macros == nil && receipt.keymap?.wroteAnything == true)
    }
    do {  // Macros only, and the same again: nothing more is written.
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        let writer = try await identified(transport, clock, root: root)
        let receipt = try await writer.restore(keymap: nil, macros: macros, restoresMacros: true, reference: try reference())
        #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x05, 0x85])
        #expect(receipt.keymap == nil && receipt.macros?.wroteAnything == true && receipt.skips.isEmpty)
        let again = try await writer.restore(keymap: try reference(), macros: macros, restoresMacros: true, reference: try reference())
        #expect(!again.wroteAnything && again.backup == nil)
        #expect(again.macros?.wroteAnything == false && again.keymap?.wroteAnything == false)
        #expect(transport.setCommands.suffix(2) == [0x85, 0x83])
        #expect(try BackupStore(root: root).list().count == 1)
    }
    for bad in [[UInt8](repeating: 0xFF, count: 512), Array(macros.prefix(511))] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        let writer = try await identified(transport, clock, root: root)
        await #expect(throws: MacroError.unreadablePage) {
            try await writer.restore(keymap: try reference(), macros: bad, restoresMacros: true, reference: try reference())
        }
        #expect(transport.setCommands == [0x82])
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

/// Everything that can refuse does so before the first write: an implausible map, an unreadable
/// page on the keyboard, or a key left using a macro that goes. Nothing is backed up or written,
/// not even the macros.
@Test func restoreRefusesBeforeAnyWrite() async throws {
    let macros = try page(["M1"]).bytes
    let cases: [(map: [UInt8], onKeyboard: [UInt8], restoreKeys: Bool, restoring: [UInt8])] = [
        ([UInt8](repeating: 0, count: 504), emptyPage, true, macros),
        (keymap(realF99ProKeymap, setting: 59, to: 0x0000_0004), emptyPage, false, macros),
        (realF99ProKeymap, [UInt8](repeating: 0xFF, count: 512), true, macros),
        // F9 uses macro 0 and is not restored (keys not asked): emptying the page is refused.
        (pointing(realF99ProKeymap, key: 60, at: 0), try page(["X"]).bytes, false, emptyPage),
    ]
    for (map, onKeyboard, restoreKeys, restoring) in cases {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: map)
        transport.macros = onKeyboard
        let writer = try await identified(transport, clock, root: root)
        await #expect(throws: (any Error).self) {
            try await writer.restore(keymap: restoreKeys ? try reference() : nil, macros: restoring, restoresMacros: true,
                                     reference: try reference())
        }
        // An unreadable page on the keyboard stops it before the 0x83.
        let reads: [UInt8] = MacroPage.read(onKeyboard) == nil ? [0x85] : [0x85, 0x83]
        #expect(transport.setCommands == [0x82] + reads)
        #expect(transport.macros == onKeyboard && transport.keymap == map)
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

/// The exact errors of the refusals above.
@Test func restoreRefusalErrors() async throws {
    let macros = try page(["M1"]).bytes
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: keymap(realF99ProKeymap, setting: 59, to: 0x0000_0004))
    let writer = try await identified(transport, clock, root: root)
    await #expect(throws: KeymapError.implausibleBlock(indices: [59])) {
        try await writer.restore(keymap: nil, macros: macros, restoresMacros: true, reference: try reference())
    }
    transport.keymap = realF99ProKeymap
    transport.macros = [UInt8](repeating: 0xFF, count: 512)
    await #expect(throws: MacroError.unreadablePage) {
        try await writer.restore(keymap: nil, macros: macros, restoresMacros: true, reference: try reference())
    }
    transport.keymap = pointing(realF99ProKeymap, key: 60, at: 0)
    transport.macros = macros
    await #expect(throws: MacroError.inUse(index: 0)) {
        try await writer.restore(keymap: nil, macros: emptyPage, restoresMacros: true, reference: try reference())
    }
    #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x85, 0x85, 0x83])
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

/// A key the restore puts back from the backup only needs its macro on the new page; restoring
/// macros and keys together may empty a page a key uses now, since the key goes back too.
@Test func restoreMacrosRespectsTheKeys() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: pointing(realF99ProKeymap, key: 60, at: 0))
    transport.macros = try page(["M1"]).bytes
    let writer = try await identified(transport, clock, root: root)
    let receipt = try await writer.restore(keymap: try reference(), macros: emptyPage, restoresMacros: true, reference: try reference())
    #expect(transport.macros == emptyPage && transport.keymap == realF99ProKeymap && receipt.skips.isEmpty)
    #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x05, 0x85, 0x03, 0x83])
}

/// Keys only: a key pointing at a macro is put back only when the page on the keyboard is the
/// backup's (byte for byte, after the marker); otherwise it is skipped with its own reason.
@Test func restoreKeysOnlyAndMacroKeys() async throws {
    let backupPage = try page(["Copy", "Paste"]).bytes
    let saved = pointing(realF99ProKeymap, key: 60, at: 1)
    for (onKeyboard, restored) in [(backupPage, true), (try page(["Paste", "Lock"]).bytes, false)] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000))
        transport.macros = onKeyboard
        let writer = try await identified(transport, clock, root: root)
        let backup = try #require(KeymapBlock(saved))
        let receipt = try await writer.restore(keymap: backup, macros: backupPage, restoresMacros: false, reference: try reference())
        #expect(transport.macros == onKeyboard)
        #expect(Array(transport.keymap[12..<16]) == [0x00, 0x00, 0x00, 0x39])
        if restored {
            #expect(Array(transport.keymap[240..<244]) == [0x03, 0x01, 0x01, 0x01] && receipt.skips.isEmpty)
        } else {
            #expect(Array(transport.keymap[240..<244]) == [0x00, 0x00, 0x00, 0x42])
            #expect(receipt.skips == [RestoreSkip(index: 60, reason: .macroNotFromBackup)])
        }
    }
}

/// After the first write only a transport failure or an unconfirmed write stops a restore: the
/// error says what was restored and what was not, and names the backup from before the restore.
@Test func restoreStoppedHalfwayNamesWhatHappened() async throws {
    let macros = try page(["M1"]).bytes
    let cases: [(setUp: (FakeCableTransport) -> Void, macros: RestorePart, keys: RestorePart, sets: [UInt8])] = [
        ({ $0.failSet[0x03] = CableError.disconnected }, .restored, .notConfirmed, [0x05, 0x85, 0x03]),
        ({ $0.corruptsWrite = 0x03 }, .restored, .notConfirmed, [0x05, 0x85, 0x03, 0x83]),
        ({ $0.corruptsWrite = 0x05 }, .notConfirmed, .notSent, [0x05, 0x85]),
        ({ $0.failGetsAfterWrite = CableError.noResponse }, .notConfirmed, .notSent, [0x05, 0x85]),
    ]
    for (setUp, macrosPart, keysPart, sets) in cases {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let current = keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000)
        let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: current)
        setUp(transport)
        let writer = try await identified(transport, clock, root: root)
        do {
            _ = try await writer.restore(keymap: try reference(), macros: macros, restoresMacros: true, reference: try reference())
            Issue.record("debía fallar")
        } catch let RestoreError.notCompleted(backup, gotMacros, gotKeys) {
            #expect(gotMacros == macrosPart && gotKeys == keysPart, "\(sets)")
            #expect(try Data(contentsOf: backup.appendingPathComponent("macros.bin")) == Data(emptyPage))
            #expect(try Data(contentsOf: backup.appendingPathComponent("keymap-0.bin")) == Data(current))
            #expect(try BackupStore(root: root).list().count == 1)
            let text = ErrorText.message(for: RestoreError.notCompleted(backup: backup, macros: gotMacros, keys: gotKeys))
            #expect(!text.contains("No se ha escrito nada") && text.contains(backup.lastPathComponent))
        }
        #expect(Array(transport.setCommands.dropFirst(5)) == sets)
    }
    // Only the key map, not confirmed: the same error, macros untouched.
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000))
    transport.ignoresWrites = true
    let writer = try await identified(transport, clock, root: root)
    await #expect(throws: RestoreError.self) {
        try await writer.restore(keymap: try reference(), macros: nil, restoresMacros: false, reference: try reference())
    }
    do {
        _ = try await writer.restore(keymap: try reference(), macros: nil, restoresMacros: false, reference: try reference())
    } catch let RestoreError.notCompleted(_, gotMacros, gotKeys) {
        #expect(gotMacros == .unchanged && gotKeys == .notConfirmed)
    }
}

/// Once the macros are written, the key map is restored too: a cancellation as the 0x05 leaves,
/// or typing from then on, does not stop it halfway. Before the 0x05 a cancellation stops
/// everything, with nothing written.
@Test func restoreIsNotLeftHalfDone() async throws {
    let macros = try page(["M1"]).bytes
    let saved = pointing(realF99ProKeymap, key: 60, at: 0)
    for stop in ["cancel at 0x05", "type after 0x05", "cancel at 0x8A"] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        let idle = stop == "type after 0x05"
            ? FakeIdle(live: { transport.setCommands.contains(0x05) ? (true, 0) : (false, 60) }) : FakeIdle()
        let writer = CableLightingWriter(transport: transport, idle: idle, backups: BackupStore(root: root), clock: clock)
        _ = try await writer.identify()
        let handle = TaskHandle()
        if stop.hasPrefix("cancel") {
            let command: UInt8 = stop == "cancel at 0x05" ? 0x05 : 0x8A
            transport.gate = { call in if call == .set(command) { handle.cancel() } }
        }
        let reference = try reference()
        let backup = try #require(KeymapBlock(saved))
        let (ready, readySink) = AsyncStream.makeStream(of: Void.self)
        let task = Task {
            for await _ in ready { break }
            return try await writer.restore(keymap: backup, macros: macros, restoresMacros: true, reference: reference)
        }
        handle.set(task)
        readySink.yield()
        if stop == "cancel at 0x8A" {
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A], "\(stop)")
            #expect(transport.macros == emptyPage && transport.keymap == realF99ProKeymap)
        } else {
            let receipt = try await task.value
            #expect(receipt.macros?.wroteAnything == true && receipt.keymap?.wroteAnything == true, "\(stop)")
            #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x05, 0x85, 0x03, 0x83], "\(stop)")
            #expect(transport.macros == macros && transport.keymap == saved, "\(stop)")
        }
    }
}

/// A keyboard that stamps `5A A5` into page bytes 126–127 on every write: the restore is still
/// confirmed, and a later restore of the same page finds nothing to change.
@Test func restoreWithAStampingFirmware() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root)
    transport.stampsMarker = true
    let writer = try await identified(transport, clock, root: root)
    let macros = try page(["M1"]).bytes
    let receipt = try await writer.restore(keymap: nil, macros: macros, restoresMacros: true, reference: try reference())
    #expect(receipt.wroteAnything && Array(transport.macros[126..<128]) == [0x5A, 0xA5])
    let again = try await writer.restore(keymap: nil, macros: macros, restoresMacros: true, reference: try reference())
    #expect(!again.wroteAnything)
}

/// Every refusal before a write says nothing was written, in each language; a restore stopped
/// halfway never does.
@Test func macroAndRestoreErrorTexts() {
    let backup = URL(fileURLWithPath: "/copias/2026-12-13_100000-f99Pro-cable")
    let texts: [(any Error, String)] = [
        (MacroError.badName, "El nombre de una macro lleva de 1 a 8 caracteres sin acentos y no se repite en otra macro. No se ha escrito nada."),
        (MacroError.tooManyMacros, "Caben 4 macros como mucho. No se ha escrito nada."),
        (MacroError.tooLong(used: 130), "Las macros ocupan 130 bytes y, por ahora, caben 126. No se ha escrito nada."),
        (MacroError.badEvent(index: 2), "El paso 3 de la macro no se puede guardar (espera de 10 a 1048575 ms y una tecla conocida). No se ha escrito nada."),
        (MacroError.unbalanced, "En una macro, cada tecla pulsada se suelta después, y solo una vez. No se ha escrito nada."),
        (MacroError.unreadablePage, "Este teclado tiene macros que Tecla no sabe leer. No las tocará. No se ha escrito nada."),
        (MacroError.inUse(index: 1), "Una tecla usa la macro 2. Cambia esa tecla antes. No se ha escrito nada."),
        (MacroError.notLast, "Solo se puede borrar la última macro. No se ha escrito nada."),
        (RestoreError.otherKeyboard, "La copia es de otro teclado. No se ha escrito nada."),
        (RestoreError.notCompleted(backup: backup, macros: .restored, keys: .notConfirmed),
         "La restauración no se completó. Las macros se restauraron y se comprobaron. Las teclas se enviaron, pero no se pudieron comprobar. No se ha reintentado. La copia de lo que tenía antes de restaurar está en «/copias/2026-12-13_100000-f99Pro-cable»."),
        (RestoreError.notCompleted(backup: backup, macros: .notConfirmed, keys: .notSent),
         "La restauración no se completó. Las macros se enviaron, pero no se pudieron comprobar. Las teclas no se enviaron. No se ha reintentado. La copia de lo que tenía antes de restaurar está en «/copias/2026-12-13_100000-f99Pro-cable»."),
        (RestoreError.notCompleted(backup: backup, macros: .unchanged, keys: .notConfirmed),
         "La restauración no se completó. Las teclas se enviaron, pero no se pudieron comprobar. No se ha reintentado. La copia de lo que tenía antes de restaurar está en «/copias/2026-12-13_100000-f99Pro-cable»."),
    ]
    for (error, text) in texts { #expect(ErrorText.message(for: error) == text) }
    #expect(CableSaveAvailability.macrosUnreadable.note(via: .cable) == "Este teclado tiene macros que Tecla no sabe leer. No las tocará.")
    for language in [AppLanguage.en, .pt, .zhHans, .ja] {
        Localization.withLanguage(language) {
            for (error, spanish) in texts {
                let text = ErrorText.message(for: error)
                #expect(!text.isEmpty && !text.hasPrefix("Error:") && text != spanish, "\(language) \(error)")
            }
            #expect(CableSaveAvailability.macrosUnreadable.note(via: .cable) != "Este teclado tiene macros que Tecla no sabe leer. No las tocará.")
        }
    }
}
