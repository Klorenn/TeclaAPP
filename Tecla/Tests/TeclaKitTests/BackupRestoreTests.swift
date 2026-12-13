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
    let bad = RestoreSource(manifest: manifest, blocks: ["keymap-0": Array(realF99ProKeymap.prefix(500)),
                                                         "macros": [UInt8](repeating: 0xFF, count: 512)])
    #expect(bad.keymap == nil && bad.macros == nil && bad.unusable == ["keymap-0", "macros"] && !bad.hasAnything)
}

// MARK: - Plan

/// One change per index that differs; locked keys and values that may not be written are
/// skipped and listed; a key pointing at a macro is restored only if that macro will exist.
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

    let none = try KeymapPlan.restoring(backup, onto: fresh, reference: reference, macroCount: 0)
    #expect(none.changes.map(\.index) == [3, 60])
    #expect(none.changes.map(\.action) == [backup[3], backup[60]])
    #expect(none.changes.map(\.expected) == [fresh[3], fresh[60]])
    #expect(none.skipped == [4, 10, 59, 61])
    let one = try KeymapPlan.restoring(backup, onto: fresh, reference: reference, macroCount: 1)
    #expect(one.changes.map(\.index) == [3, 60, 61] && one.skipped == [4, 10, 59])
    // What it plans goes through `apply`.
    let planned = try KeymapPlan.apply(one.changes, to: fresh, reference: reference, macroCount: 1)
    #expect(planned.changedIndices(from: fresh) == [3, 60, 61])
    // Nothing differs: no changes, nothing skipped.
    let same = try KeymapPlan.restoring(fresh, onto: fresh, reference: reference, macroCount: 0)
    #expect(same.changes.isEmpty && same.skipped.isEmpty)
    // A fresh read that is not this keyboard's map is refused as a whole.
    let zeros = try #require(KeymapBlock([UInt8](repeating: 0, count: 504)))
    let everyKey = (0..<KeymapBlock.entryCount).filter { reference[$0] != .empty }
    #expect(throws: KeymapError.implausibleBlock(indices: everyKey)) {
        try KeymapPlan.restoring(backup, onto: zeros, reference: reference, macroCount: 0)
    }
}

// MARK: - Restore by cable

private func identified(_ transport: FakeCableTransport, _ clock: VirtualClock, root: URL) async throws -> CableLightingWriter {
    let writer = CableLightingWriter(transport: transport, idle: FakeIdle(), backups: BackupStore(root: root), clock: clock)
    _ = try await writer.identify()
    clock.advance(by: .seconds(1))
    return writer
}

/// Macros first, then the key map, each through its own save: read, backup, one SET, reread.
@Test func restoreWritesMacrosThenKeymap() async throws {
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
    let receipt = try await writer.restore(keymap: backup, macros: macros, reference: try reference())

    #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x05, 0x85, 0x85, 0x83, 0x84, 0x8A, 0x03, 0x83])
    #expect(transport.macros == macros)
    let expected = pointing(realF99ProKeymap, key: 60, at: 0)
    #expect(transport.keymap == expected)
    #expect(receipt.skipped == [59])
    #expect(receipt.macros?.wroteAnything == true && receipt.keymap?.wroteAnything == true)
    #expect(receipt.macros?.page == (try page(["M1"])) && receipt.keymap?.keymap.bytes == expected)
    let manifests = try BackupStore(root: root).list()
    #expect(manifests.count == 2)
    #expect(manifests.allSatisfy { $0.blocks == ["keymap-0", "lighting", "macros", "palette"] })
    // The macro save backed up the empty page and the remapped keys; the keymap save, M1.
    let macroBackup = try #require(receipt.macros?.backup)
    let keymapBackup = try #require(receipt.keymap?.backup)
    #expect(macroBackup != keymapBackup)
    #expect(try Data(contentsOf: macroBackup.appendingPathComponent("macros.bin")) == Data([UInt8](repeating: 0, count: 512)))
    #expect(try Data(contentsOf: macroBackup.appendingPathComponent("keymap-0.bin")) == Data(current))
    #expect(try Data(contentsOf: keymapBackup.appendingPathComponent("macros.bin")) == Data(macros))
}

/// Only the asked parts; nothing differs: nothing written; a page that is not Tecla's is refused
/// before anything is sent.
@Test func restoreParts() async throws {
    let macros = try page(["M1"]).bytes
    do {  // Key map only.
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000))
        let writer = try await identified(transport, clock, root: root)
        let receipt = try await writer.restore(keymap: try reference(), macros: nil, reference: try reference())
        #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x03, 0x83])
        #expect(transport.keymap == realF99ProKeymap && receipt.macros == nil && receipt.keymap?.wroteAnything == true)
    }
    do {  // Macros only, and the same again: nothing more is written.
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        let writer = try await identified(transport, clock, root: root)
        let receipt = try await writer.restore(keymap: nil, macros: macros, reference: try reference())
        #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x05, 0x85])
        #expect(receipt.keymap == nil && receipt.macros?.wroteAnything == true && receipt.skipped.isEmpty)
        let again = try await writer.restore(keymap: try reference(), macros: macros, reference: try reference())
        #expect(!(again.macros?.wroteAnything ?? true) && !(again.keymap?.wroteAnything ?? true))
        #expect(transport.setCommands.suffix(3) == [0x85, 0x85, 0x83])
        #expect(try BackupStore(root: root).list().count == 1)
    }
    for bad in [[UInt8](repeating: 0xFF, count: 512), Array(macros.prefix(511))] {
        let clock = VirtualClock()
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FakeCableTransport(clock: clock, backupRoot: root)
        let writer = try await identified(transport, clock, root: root)
        await #expect(throws: MacroError.unreadablePage) {
            try await writer.restore(keymap: try reference(), macros: bad, reference: try reference())
        }
        #expect(transport.setCommands == [0x82])
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

/// Restoring macros never strands a key that is not being restored: a key outside the backup's
/// map (here, restoring macros only) that points at a macro that would go is refused; the same
/// key restored from the backup is fine.
@Test func restoreMacrosRespectsTheKeys() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: pointing(realF99ProKeymap, key: 60, at: 0))
    transport.macros = try page(["M1"]).bytes
    let writer = try await identified(transport, clock, root: root)
    let empty = [UInt8](repeating: 0, count: 512)
    await #expect(throws: MacroError.inUse(index: 0)) {
        try await writer.restore(keymap: nil, macros: empty, reference: try reference())
    }
    #expect(transport.setCommands == [0x82, 0x85, 0x83])
    // With the key map of the backup, F9 goes back to F9 after the macros: allowed.
    let receipt = try await writer.restore(keymap: try reference(), macros: empty, reference: try reference())
    #expect(transport.macros == empty && transport.keymap == realF99ProKeymap && receipt.skipped.isEmpty)
    #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x85, 0x83, 0x84, 0x8A, 0x05, 0x85, 0x85, 0x83, 0x84, 0x8A, 0x03, 0x83])
}

/// The keymap step fails after the macros were written: the error stands, and the macro page
/// written stays (the connection reads both again).
@Test func restoreKeymapFailureAfterMacros() async throws {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let transport = FakeCableTransport(clock: clock, backupRoot: root, keymap: keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000))
    transport.corruptsWrite = 0x03
    let writer = try await identified(transport, clock, root: root)
    let macros = try page(["M1"]).bytes
    do {
        _ = try await writer.restore(keymap: try reference(), macros: macros, reference: try reference())
        Issue.record("debía fallar")
    } catch let CableError.writeNotConfirmed(_, mismatch) {
        #expect(mismatch)
    }
    #expect(transport.macros == macros)
}

/// Every refusal says nothing was written, in each language.
@Test func macroAndRestoreErrorTexts() {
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
            return try await writer.restore(keymap: backup, macros: macros, reference: reference)
        }
        handle.set(task)
        readySink.yield()
        if stop == "cancel at 0x8A" {
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A], "\(stop)")
            #expect(transport.macros == [UInt8](repeating: 0, count: 512) && transport.keymap == realF99ProKeymap)
        } else {
            let receipt = try await task.value
            #expect(receipt.macros?.wroteAnything == true && receipt.keymap?.wroteAnything == true, "\(stop)")
            #expect(transport.setCommands == [0x82, 0x85, 0x83, 0x84, 0x8A, 0x05, 0x85, 0x85, 0x83, 0x84, 0x8A, 0x03, 0x83],
                    "\(stop)")
            #expect(transport.macros == macros && transport.keymap == saved, "\(stop)")
        }
    }
}
