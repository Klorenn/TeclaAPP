import Foundation
import Testing
@testable import TeclaKit

/// A keyboard behind its receiver, call by call: the real F99 Pro data, unless an error or
/// another outcome is queued for the next save. Logs every call.
actor FakeReceiverSaveLink: ReceiverSaveLink {
    enum Call: String, Sendable { case read, apply }

    private(set) var calls: [Call] = []
    private var readFailures: [any Error] = []
    private var saveFailures: [any Error] = []
    private var writes = true
    /// What a save leaves on the keyboard.
    private var saved = ReceiverLighting(block: realF99ProBlock, palettes: realF99ProReceiverPalettes)

    func failRead(with error: any Error) { readFailures.append(error) }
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
    // Read once: the next rounds read nothing, unless asked to read again.
    await connection.round()
    #expect(await link.takeCalls() == [.read])
    await connection.round(rereading: true)
    #expect(await link.takeCalls() == [.read])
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
    #expect(await link.takeCalls() == [.apply, .read])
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
