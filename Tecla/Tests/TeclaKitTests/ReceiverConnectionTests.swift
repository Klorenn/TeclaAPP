import Foundation
import Testing
@testable import TeclaKit

/// A keyboard behind its receiver, call by call: the real F99 Pro data, unless an error or
/// another outcome is queued for the next save. Logs every call.
actor FakeReceiverSaveLink: ReceiverSaveLink {
    enum Call: String, Sendable { case read, keymap, perKey, apply, applyPerKey }

    private(set) var calls: [Call] = []
    private var readFailures: [any Error] = []
    private var perKeyFailures: [any Error] = []
    private var saveFailures: [any Error] = []
    private var writes = true
    /// What a save leaves on the keyboard.
    private var saved = ReceiverLighting(block: realF99ProBlock, palettes: realF99ProReceiverPalettes)

    func failRead(with error: any Error) { readFailures.append(error) }
    func failPerKeyRead(with error: any Error) { perKeyFailures.append(error) }
    func failSave(with error: any Error) { saveFailures.append(error) }
    func setNothingToWrite() { writes = false }
    func setSaved(_ lighting: ReceiverLighting) { saved = lighting }

    func takeCalls() -> [Call] {
        defer { calls = [] }
        return calls
    }

    func read() async throws -> ReceiverLighting {
        calls.append(.read)
        if !readFailures.isEmpty { throw readFailures.removeFirst() }
        return ReceiverLighting(block: realF99ProBlock, palettes: realF99ProReceiverPalettes)
    }

    func apply(_ change: LightingChange, color: (UInt8, UInt8, UInt8)?) async throws -> ReceiverSaveReceipt {
        calls.append(.apply)
        if !saveFailures.isEmpty { throw saveFailures.removeFirst() }
        return ReceiverSaveReceipt(backup: writes ? URL(fileURLWithPath: "/copias/2026-12-12_100000-f99Pro-receptor") : nil,
                                   lighting: saved)
    }

    func readKeymap() async throws -> [UInt8] {
        calls.append(.keymap)
        if !perKeyFailures.isEmpty { throw perKeyFailures.removeFirst() }
        return realF99ProKeymap
    }

    func readPerKey() async throws -> PerKeyColors {
        calls.append(.perKey)
        return try #require(PerKeyColors.parse(realF99ProPerKey))
    }

    func applyPerKey(_ colors: PerKeyColors, ensureCustomMode: Bool) async throws -> ReceiverSaveReceipt {
        calls.append(.applyPerKey)
        if !saveFailures.isEmpty { throw saveFailures.removeFirst() }
        var custom = realF99ProBlock
        custom[9] = 0x01
        custom[10] = 0x15
        return ReceiverSaveReceipt(backup: writes ? URL(fileURLWithPath: "/copias/2026-12-12_100000-f99Pro-receptor") : nil,
                                   lighting: ReceiverLighting(block: custom, palettes: nil, perKey: colors))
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
    let connection = ReceiverConnection(model: .f99Pro, link: link)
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
    await link.failSave(with: ReceiverSaveError.writeNotConfirmed(backup: backup, reason: .interrupted, reread: nil))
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
                                                    reread: ReceiverLighting(block: reread, palettes: realF99ProReceiverPalettes))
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
    let connection = ReceiverConnection(model: .f99Pro, link: link)
    await connection.round()
    _ = await link.takeCalls()
    await link.failSave(with: ReceiverSaveError.writeNotConfirmed(backup: backup, reason: .noAck, reread: nil))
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
