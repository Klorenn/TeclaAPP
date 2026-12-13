import Foundation
import Testing
@testable import TeclaKit

/// A keyboard behind its receiver, call by call: the real F99 Pro data, unless an error or
/// another outcome is queued for the next save. Logs every call.
actor FakeReceiverSaveLink: ReceiverSaveLink {
    enum Call: String, Sendable { case read, keymap, perKey, apply, applyPerKey }

    private(set) var calls: [Call] = []
    /// The virtual time of each call, when the link was given a clock.
    private(set) var times: [Duration] = []
    private let clock: VirtualClock?
    private var readFailures: [any Error] = []
    private var perKeyFailures: [any Error] = []
    private var saveFailures: [any Error] = []
    private var writes = true
    private var keymap = realF99ProKeymap
    /// What a save leaves on the keyboard.
    private var saved = ReceiverLighting(block: realF99ProBlock, palettes: realF99ProReceiverPalettes)
    /// What the keyboard sent back during a save.
    private var echoes: [ReceiverBlockEcho] = []

    init(clock: VirtualClock? = nil) {
        self.clock = clock
    }

    func failRead(with error: any Error) { readFailures.append(error) }
    func failPerKeyRead(with error: any Error) { perKeyFailures.append(error) }
    func failSave(with error: any Error) { saveFailures.append(error) }
    func setNothingToWrite() { writes = false }
    func setKeymap(_ keymap: [UInt8]) { self.keymap = keymap }
    func setSaved(_ lighting: ReceiverLighting) { saved = lighting }
    func setEchoes(_ echoes: [ReceiverBlockEcho]) { self.echoes = echoes }

    func takeCalls() -> [Call] {
        defer {
            calls = []
            times = []
        }
        return calls
    }

    private func log(_ call: Call) {
        calls.append(call)
        if let clock { times.append(clock.now()) }
    }

    func read() async throws -> ReceiverLighting {
        log(.read)
        if !readFailures.isEmpty { throw readFailures.removeFirst() }
        return ReceiverLighting(block: realF99ProBlock, palettes: realF99ProReceiverPalettes)
    }

    func apply(_ change: LightingChange, color: (UInt8, UInt8, UInt8)?) async throws -> ReceiverSaveReceipt {
        log(.apply)
        if !saveFailures.isEmpty { throw saveFailures.removeFirst() }
        return ReceiverSaveReceipt(backup: writes ? URL(fileURLWithPath: "/copias/2026-12-12_100000-f99Pro-receptor") : nil,
                                   lighting: saved, echoes: writes ? echoes : [])
    }

    func readKeymap() async throws -> [UInt8] {
        log(.keymap)
        if !perKeyFailures.isEmpty { throw perKeyFailures.removeFirst() }
        return keymap
    }

    func readPerKey() async throws -> PerKeyColors {
        log(.perKey)
        return try #require(PerKeyColors.parse(realF99ProPerKey))
    }

    func applyPerKey(_ colors: PerKeyColors, ensureCustomMode: Bool) async throws -> ReceiverSaveReceipt {
        log(.applyPerKey)
        if !saveFailures.isEmpty { throw saveFailures.removeFirst() }
        var custom = realF99ProBlock
        custom[9] = 0x01
        custom[10] = 0x15
        return ReceiverSaveReceipt(backup: writes ? URL(fileURLWithPath: "/copias/2026-12-12_100000-f99Pro-receptor") : nil,
                                   lighting: ReceiverLighting(block: custom, palettes: nil, perKey: colors),
                                   echoes: writes ? echoes : [])
    }
}

private let estatico = LightingChange(mode: 1, brightness: nil, speed: nil, multicolor: false)
private let red = KeyColor(r: 255, g: 0, b: 0)
private let backup = URL(fileURLWithPath: "/copias/2026-12-12_100000-f99Pro-receptor")

@MainActor
@Test func receiverConnectionReadsThenIsReady() async throws {
    let link = FakeReceiverSaveLink()
    let connection = ReceiverConnection(model: .f99Pro, link: link)
    #expect(connection.saveAvailability == .reading)
    await connection.round()
    #expect(connection.saveAvailability == .ready)
    #expect(connection.lighting == LightingSummary.parse(realF99ProBlock, palette: realF99ProReceiverPalettes))
    #expect(connection.block == realF99ProBlock)
    // Then the keymap (layer 0) and the per-key colours, for painting.
    #expect(connection.perKeySaveAvailability == .ready)
    #expect(connection.keymap == realF99ProKeymap)
    #expect(connection.keymapNote == KeyIndexMap.note(for: realF99ProKeymap))
    #expect(connection.keyMaps[.iso] == KeyIndexMap.parse(realF99ProKeymap, physical: .iso))
    #expect(connection.keyMaps[.ansi] == KeyIndexMap.parse(realF99ProKeymap, physical: .ansi))
    #expect(connection.perKey == PerKeyColors.parse(realF99ProPerKey))
    // Read once: the next rounds read nothing, unless asked to read again (not the keymap).
    #expect(await link.takeCalls() == [.read, .keymap, .perKey])
    await connection.round()
    #expect(await link.takeCalls() == [])
    await connection.round(rereading: true)
    #expect(await link.takeCalls() == [.read, .perKey])
}

@MainActor
@Test func receiverConnectionPerKeyReadFailureTriesAgain() async throws {
    let link = FakeReceiverSaveLink()
    await link.failPerKeyRead(with: SessionError.deviceError)
    let connection = ReceiverConnection(model: .f99Pro, link: link)
    await connection.round()
    #expect(connection.saveAvailability == .ready)
    #expect(connection.perKeySaveAvailability == .reading)
    #expect(connection.perKeyReadError == ErrorText.message(for: SessionError.deviceError))
    await connection.round()
    #expect(connection.perKeySaveAvailability == .ready)
    #expect(connection.perKeyReadError == nil)
}

@MainActor
@Test func receiverConnectionSavesPerKey() async throws {
    let link = FakeReceiverSaveLink()
    let connection = ReceiverConnection(model: .f99Pro, link: link, clock: VirtualClock())
    var bytes = realF99ProPerKey
    bytes[0] = 0xFF
    let colors = try #require(PerKeyColors.parse(bytes))
    #expect(await connection.applyPerKey(colors, beforeSending: {}) == nil)  // not read yet
    await connection.round()
    _ = await link.takeCalls()
    let outcome = try #require(await connection.applyPerKey(colors, beforeSending: {}))
    #expect(outcome == CableSaveOutcome(text: "Guardado por el receptor y comprobado", isError: false,
                                        summary: "Colores por tecla · Guardado por el receptor y comprobado · copia previa \(backup.lastPathComponent)"))
    #expect(connection.perKey == colors)
    #expect(connection.lighting?.effect == 277)
    #expect(connection.palettes == realF99ProReceiverPalettes)  // not written: as read
    #expect(await link.takeCalls() == [.applyPerKey])
    // Not confirmed without a reread: the colours are read again at once.
    await link.failSave(with: ReceiverSaveError.writeNotConfirmed(backup: backup, reason: .interrupted, reread: nil, echoes: []))
    _ = await connection.applyPerKey(colors, beforeSending: {})
    #expect(await link.takeCalls() == [.applyPerKey, .read, .perKey])
    #expect(connection.perKey == PerKeyColors.parse(realF99ProPerKey))
}

@MainActor
@Test func receiverConnectionOnlyForWritableModels() async throws {
    let link = FakeReceiverSaveLink()
    let connection = ReceiverConnection(model: .h108, link: link)
    #expect(connection.saveAvailability == .unsupported)
    await connection.round()
    #expect(await connection.applyLighting(estatico, color: red, beforeSending: {}) == nil)
    #expect(await link.takeCalls().isEmpty)
}

@MainActor
@Test func receiverConnectionReadFailureTriesAgain() async throws {
    let link = FakeReceiverSaveLink()
    await link.failRead(with: SessionError.noResponse)
    let connection = ReceiverConnection(model: .f99Pro, link: link)
    await connection.round()
    #expect(connection.saveAvailability == .reading)
    #expect(connection.perKeySaveAvailability == .reading)
    #expect(connection.message == ErrorText.message(for: SessionError.noResponse))
    await connection.round()
    #expect(connection.saveAvailability == .ready)
    #expect(connection.message == nil)
}

@MainActor
@Test func receiverConnectionSaves() async throws {
    let link = FakeReceiverSaveLink()
    let connection = ReceiverConnection(model: .f99Pro, link: link)
    #expect(await connection.applyLighting(estatico, color: red, beforeSending: {}) == nil)  // not read yet
    await connection.round()
    _ = await link.takeCalls()
    var block = try estatico.applied(to: realF99ProBlock)
    block[0] = 0x00
    await link.setSaved(ReceiverLighting(block: block, palettes: nil))
    var availabilityBeforeSending: CableSaveAvailability?
    let saved = await connection.applyLighting(estatico, color: red) { [connection] in
        availabilityBeforeSending = connection.saveAvailability
    }
    let outcome = try #require(saved)
    #expect(availabilityBeforeSending == .saving)
    #expect(!connection.busy)
    #expect(outcome == CableSaveOutcome(text: "Guardado por el receptor y comprobado", isError: false,
                                        summary: "Guardado por el receptor y comprobado · copia previa \(backup.lastPathComponent)"))
    // From what was read back; the palettes, not written, as they were.
    #expect(connection.block == block)
    #expect(connection.lighting == LightingSummary.parse(block, palette: realF99ProReceiverPalettes))
    #expect(await link.takeCalls() == [.apply])
    await link.setNothingToWrite()
    let again = try #require(await connection.applyLighting(estatico, color: red, beforeSending: {}))
    #expect(again.text == "Ya estaba así; no se envió nada")
    #expect(!again.isError)
}

@MainActor
@Test func receiverConnectionMismatchShowsWhatTheKeyboardHolds() async throws {
    let link = FakeReceiverSaveLink()
    let connection = ReceiverConnection(model: .f99Pro, link: link)
    await connection.round()
    var reread = realF99ProBlock
    reread[10] = 0x02
    let error = ReceiverSaveError.writeNotConfirmed(backup: backup, reason: .mismatch,
                                                    reread: ReceiverLighting(block: reread, palettes: realF99ProReceiverPalettes),
                                                    echoes: [])
    await link.failSave(with: error)
    let outcome = try #require(await connection.applyLighting(estatico, color: red, beforeSending: {}))
    #expect(outcome.isError)
    #expect(outcome.text == ErrorText.message(for: error))
    #expect(connection.block == reread)
    #expect(connection.lighting?.effect == 2)
    #expect(connection.saveAvailability == .ready)
}

@MainActor
@Test func receiverConnectionUnconfirmedSaveReadsAgain() async throws {
    let link = FakeReceiverSaveLink()
    let connection = ReceiverConnection(model: .f99Pro, link: link, clock: VirtualClock())
    await connection.round()
    _ = await link.takeCalls()
    await link.failSave(with: ReceiverSaveError.writeNotConfirmed(backup: backup, reason: .interrupted, reread: nil, echoes: []))
    await link.failRead(with: SessionError.noResponse)
    let outcome = try #require(await connection.applyLighting(estatico, color: red, beforeSending: {}))
    #expect(outcome.isError)
    // What the keyboard holds is not known: read again at once (here it does not answer), and
    // «Aplicar» waits for that.
    #expect(await link.takeCalls() == [.apply, .read])  // it does not answer: nothing more is asked
    #expect(connection.lighting == nil)
    #expect(connection.saveAvailability == .reading)
    await connection.round()
    #expect(connection.saveAvailability == .ready)
}

/// After a save that left the keyboard's state unknown, the follow-up reads wait 500 ms (the
/// keyboard may still be busy with what it got), and «Aplicar» stays busy meanwhile. A save read
/// back, good or not, is followed by no read and no wait.
@MainActor
@Test func receiverConnectionSettlesBeforeReadingAfterAFailedSave() async throws {
    let clock = VirtualClock()
    let link = FakeReceiverSaveLink(clock: clock)
    let connection = ReceiverConnection(model: .f99Pro, link: link, clock: clock)
    await connection.round()
    _ = await link.takeCalls()
    let busyWhileSettling = BusyProbe()
    clock.onSleep = { [connection] _ in await busyWhileSettling.note(connection.busy) }

    await link.failSave(with: ReceiverSaveError.writeNotConfirmed(backup: backup, reason: .interrupted, reread: nil, echoes: []))
    let outcome = try #require(await connection.applyLighting(estatico, color: red, beforeSending: {}))
    #expect(outcome.isError)
    #expect(await link.calls == [.apply, .read])
    #expect(await link.times == [.zero, .milliseconds(500)])
    #expect(await busyWhileSettling.seen == [true])
    #expect(!connection.busy)
    #expect(connection.saveAvailability == .ready)

    // Read back and different: what the keyboard holds is known, so nothing is read or waited for.
    _ = await link.takeCalls()
    let mismatch = ReceiverSaveError.writeNotConfirmed(
        backup: backup, reason: .mismatch, reread: ReceiverLighting(block: realF99ProBlock, palettes: realF99ProReceiverPalettes),
        echoes: [])
    await link.failSave(with: mismatch)
    _ = await connection.applyLighting(estatico, color: red, beforeSending: {})
    #expect(await link.calls == [.apply])
    #expect(clock.now() == .milliseconds(500))

    // Nothing written (typing), or a good save: neither.
    await link.failSave(with: ReceiverSaveError.notSavedWhileTyping)
    _ = await connection.applyLighting(estatico, color: red, beforeSending: {})
    _ = await connection.applyLighting(estatico, color: red, beforeSending: {})
    #expect(await link.takeCalls() == [.apply, .apply, .apply])
    #expect(clock.now() == .milliseconds(500))
    #expect(await busyWhileSettling.seen == [true])

    // A per-key save interrupted settles too.
    let colors = try #require(PerKeyColors.parse(realF99ProPerKey))
    await link.failSave(with: ReceiverSaveError.writeNotConfirmed(backup: backup, reason: .interrupted, reread: nil, echoes: []))
    _ = await connection.applyPerKey(colors, beforeSending: {})
    #expect(await link.calls == [.applyPerKey, .read, .perKey])
    #expect(await link.times == [.milliseconds(500), .milliseconds(1000), .milliseconds(1000)])
    #expect(await busyWhileSettling.seen == [true, true])
}

/// What `connection.busy` was each time the clock slept.
private actor BusyProbe {
    private(set) var seen: [Bool] = []
    func note(_ busy: Bool) { seen.append(busy) }
}

/// The outcome carries what the keyboard echoed, for the diagnostics and `estado.txt`: with a
/// good save and with one not confirmed; nothing when nothing was written.
@MainActor
@Test func receiverConnectionOutcomeSaysWhatTheKeyboardEchoed() async throws {
    let link = FakeReceiverSaveLink()
    let connection = ReceiverConnection(model: .f99Pro, link: link, clock: VirtualClock())
    await connection.round()
    await link.setEchoes([ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 10, deviceError: false),
                          ReceiverBlockEcho(command: 0x09, sent: 37, echoed: 37, deviceError: false)])
    let saved = try #require(await connection.applyLighting(estatico, color: red, beforeSending: {}))
    #expect(!saved.isError)
    #expect(saved.echo == "10 de 10 trozos de 0x04 · 37 de 37 trozos de 0x09")
    #expect(saved.summary == "Guardado por el receptor y comprobado · copia previa \(backup.lastPathComponent)")

    // No echo at all and the reread matched: saved all the same.
    await link.setEchoes([ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 0, deviceError: false)])
    let silent = try #require(await connection.applyLighting(estatico, color: red, beforeSending: {}))
    #expect(!silent.isError && silent.text == "Guardado por el receptor y comprobado")
    #expect(silent.echo == "0 de 10 trozos de 0x04")

    let failed = ReceiverSaveError.writeNotConfirmed(
        backup: backup, reason: .mismatch, reread: ReceiverLighting(block: realF99ProBlock, palettes: realF99ProReceiverPalettes),
        echoes: [ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 10, deviceError: false),
                 ReceiverBlockEcho(command: 0x09, sent: 37, echoed: 36, deviceError: true)])
    await link.failSave(with: failed)
    let outcome = try #require(await connection.applyLighting(estatico, color: red, beforeSending: {}))
    #expect(outcome.isError && outcome.text == ErrorText.message(for: failed))
    #expect(outcome.echo == "10 de 10 trozos de 0x04 · 36 de 37 trozos de 0x09 (el teclado contestó con un error)")

    await link.setNothingToWrite()
    let nothing = try #require(await connection.applyLighting(estatico, color: red, beforeSending: {}))
    #expect(nothing.echo == nil)
    await link.failSave(with: ReceiverSaveError.notSavedWhileTyping)
    #expect(try #require(await connection.applyLighting(estatico, color: red, beforeSending: {})).echo == nil)
}

/// A read error is kept to be shown (never a silent «Leyendo…»), until a read works or the
/// keyboard is known to sleep.
@MainActor
@Test func receiverConnectionReadErrorIsKeptUntilItReadsOrSleeps() async throws {
    let link = FakeReceiverSaveLink()
    await link.failRead(with: SessionError.deviceError)
    let connection = ReceiverConnection(model: .f99Pro, link: link, clock: VirtualClock())
    await connection.round()
    #expect(connection.saveAvailability == .reading)
    #expect(connection.message == "El teclado contestó con un error.")
    connection.forget()
    #expect(connection.message == nil)
    await link.failRead(with: SessionError.noResponse)
    await connection.round()
    #expect(connection.message == ErrorText.message(for: SessionError.noResponse))
    await connection.round()
    #expect(connection.message == nil && connection.saveAvailability == .ready)

    // Held back by the typing, it says so too (it is tried again only at the next round).
    connection.forget()
    await link.failRead(with: SessionError.userTyping)
    await connection.round()
    #expect(connection.saveAvailability == .reading)
    #expect(connection.message == "Se estaba usando el teclado.")
    #expect(CableSaveAvailability.reading.note(via: .receiver, readError: connection.message)
            == "No se pudo leer la iluminación: Se estaba usando el teclado. Se vuelve a intentar cada 5 min.")
    // The keymap and the per-key colours the same.
    let other = FakeReceiverSaveLink()
    await other.failPerKeyRead(with: SessionError.userTyping)
    let painting = ReceiverConnection(model: .f99Pro, link: other, clock: VirtualClock())
    await painting.round()
    #expect(painting.message == nil && painting.saveAvailability == .ready)
    #expect(painting.perKeySaveAvailability == .reading)
    #expect(painting.perKeyReadError == "Se estaba usando el teclado.")
    painting.forget()
    #expect(painting.perKeyReadError == nil)
}

/// Beside «Aplicar»: the read error instead of «Leyendo…», only where it is the read that is
/// awaited over the receiver.
@Test func readErrorReplacesTheReadingNote() {
    let error = "El teclado contestó con un error."
    #expect(CableSaveAvailability.reading.note(via: .receiver, readError: error)
            == "No se pudo leer la iluminación: El teclado contestó con un error. Se vuelve a intentar cada 5 min.")
    #expect(CableSaveAvailability.reading.note(via: .receiver, readError: nil) == "Leyendo la iluminación del teclado por el receptor…")
    #expect(CableSaveAvailability.reading.note(via: .cable, readError: error) == "Leyendo la iluminación del teclado por el cable…")
    #expect(CableSaveAvailability.saving.note(via: .receiver, readError: error) == "Guardando en el teclado…")
    #expect(CableSaveAvailability.ready.note(via: .receiver, readError: error) == nil)
    #expect(CableSaveAvailability.identifying.note(via: .receiver, readError: error) == "Identificando el teclado por el receptor…")
}

@MainActor
@Test func receiverConnectionErrorsBeforeWritingKeepTheState() async throws {
    let link = FakeReceiverSaveLink()
    let connection = ReceiverConnection(model: .f99Pro, link: link)
    await connection.round()
    let before = connection.lighting
    await link.failSave(with: ReceiverSaveError.notSavedWhileTyping)
    let outcome = try #require(await connection.applyLighting(estatico, color: red, beforeSending: {}))
    #expect(outcome.isError)
    #expect(outcome.text == "No se guardó nada porque se estaba usando el teclado. Vuelve a intentarlo sin tocarlo.")
    #expect(connection.lighting == before)
}

@MainActor
@Test func receiverConnectionClosedKeepsNothing() async throws {
    let link = FakeReceiverSaveLink()
    let connection = ReceiverConnection(model: .f99Pro, link: link)
    connection.close()
    await connection.round()
    #expect(connection.lighting == nil)
    #expect(await link.takeCalls().isEmpty)
}

@Test func saveNotesByLink() {
    #expect(CableSaveAvailability.reading.note(via: .receiver) == "Leyendo la iluminación del teclado por el receptor…")
    #expect(CableSaveAvailability.unsupported.note(via: .receiver) == "Este modelo no admite guardar la iluminación por el receptor")
    #expect(CableSaveAvailability.reading.note(via: .cable) == "Leyendo la iluminación del teclado por el cable…")
    #expect(CableSaveAvailability.needsKeyboard.note(via: .receiver) == "Conecta el teclado por cable o por el receptor para guardar")
    #expect(CableSaveAvailability.needsCable.note(via: .cable) == "Conecta el cable para guardar en el teclado")
    #expect(CableSaveAvailability.ready.note(via: .receiver) == nil)
    #expect(CableSaveAvailability.saving.note(via: .receiver) == "Guardando en el teclado…")
}

// MARK: - Keymap reference

/// The layer-0 read over the receiver keeps the reference map too (the same layout as the
/// cable's, PTM §G.6), never replacing one already kept; the per-key colours take their indices
/// from it.
@MainActor @Test func receiverKeymapReadKeepsTheReference() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("tecla-ref-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let code = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])
    let references = KeymapReference(root: root)
    let link = FakeReceiverSaveLink()
    let connection = ReceiverConnection(model: .f99Pro, link: link, code: code, reference: references)
    await connection.round()
    let real = try #require(KeymapBlock(realF99ProKeymap))
    #expect(references.load(code: code) == real)

    var remapped = realF99ProKeymap
    remapped.replaceSubrange(12..<16, with: [0x00, 0x01, 0x00, 0x00])  // Caps Lock → Left Control
    let other = FakeReceiverSaveLink()
    await other.setKeymap(remapped)
    let later = ReceiverConnection(model: .f99Pro, link: other, code: code, reference: references)
    await later.round()
    #expect(later.keymap == remapped)
    #expect(references.load(code: code) == real)
    #expect(later.keyMaps[.iso] == KeyIndexMap.parse(realF99ProKeymap, physical: .iso))
    #expect(later.keyMaps[.ansi]?.index(of: 0x39) == 3)
    // Without a reference store (or a code), the live map, as before.
    let plain = ReceiverConnection(model: .f99Pro, link: other)
    await plain.round()
    #expect(plain.keyMaps[.ansi] == KeyIndexMap.parse(remapped, physical: .ansi))
}

/// A reference that cannot be kept, or a file that is not one, is said, not swallowed.
@MainActor @Test func receiverKeymapReferenceProblemsAreReported() async throws {
    let code = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])
    // The folder cannot be made: a file stands where it should be.
    let blocker = FileManager.default.temporaryDirectory.appendingPathComponent("tecla-ref-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: blocker) }
    try Data([0]).write(to: blocker)
    let connection = ReceiverConnection(model: .f99Pro, link: FakeReceiverSaveLink(), code: code,
                                        reference: KeymapReference(root: blocker))
    await connection.round()
    #expect(connection.keymapReferenceProblem?.hasPrefix("No se pudo guardar el mapa original de este teclado:") == true)
    #expect(connection.keyMaps[.ansi] == KeyIndexMap.parse(realF99ProKeymap, physical: .ansi))
    // A file that is not a reference.
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("tecla-ref-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data([1, 2, 3]).write(to: root.appendingPathComponent("keymap-0-030000000158.bin"))
    let other = ReceiverConnection(model: .f99Pro, link: FakeReceiverSaveLink(), code: code,
                                   reference: KeymapReference(root: root))
    await other.round()
    #expect(other.keymapReferenceProblem?.contains("keymap-0-030000000158.bin") == true)
}
