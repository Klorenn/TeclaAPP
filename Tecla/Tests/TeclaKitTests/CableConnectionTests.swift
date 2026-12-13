import Foundation
import Testing
@testable import TeclaKit

/// A keyboard on its cable, call by call: the real F99 Pro data, unless a failure is queued for
/// that call. Logs every call.
actor FakeCableLink: CableLink {
    enum Call: String, Sendable { case identify, battery, lighting, keymap, perKey, apply, applyPerKey, applyKeymap }

    private(set) var calls: [Call] = []
    private var failures: [Call: [CableError]] = [:]
    private var code: [UInt8] = [0x03, 0x00, 0x00, 0x00, 0x01, 0x58]
    private var battery = BatteryStatus(percent: 88, isCharging: false)
    private var writes = true
    private var keymap = realF99ProKeymap
    /// What the next keymap save leaves on the keyboard; `nil`: the block as read.
    private var keymapAfterSave: [UInt8]?
    /// The changes of each keymap save, in order.
    private(set) var keymapChanges: [[KeymapChange]] = []
    private var keymapFailures: [any Error] = []

    func fail(_ call: Call, with error: CableError, times: Int = 1) {
        failures[call, default: []] += Array(repeating: error, count: times)
    }

    func setCode(_ code: [UInt8]) { self.code = code }
    func setBattery(_ battery: BatteryStatus) { self.battery = battery }
    /// The next saves find the keyboard already holding what they ask for.
    func setNothingToWrite() { writes = false }
    func setKeymap(_ keymap: [UInt8]) { self.keymap = keymap }
    func setKeymapAfterSave(_ keymap: [UInt8]) { keymapAfterSave = keymap }
    func failKeymapSave(with error: any Error) { keymapFailures.append(error) }

    /// The calls since the last time, and forgets them.
    func takeCalls() -> [Call] {
        defer { calls = [] }
        return calls
    }

    private func next(_ call: Call) throws {
        calls.append(call)
        guard var queue = failures[call], !queue.isEmpty else { return }
        let error = queue.removeFirst()
        failures[call] = queue
        throw error
    }

    private var receipt: CableSaveReceipt {
        CableSaveReceipt(backup: writes ? URL(fileURLWithPath: "/copias/cable/2026-12-12_10-00-00") : nil,
                         lighting: CableLighting(block: realF99ProBlock, palette: Array(realF99ProReceiverPalettes.prefix(483))),
                         perKey: PerKeyColors.parse(realF99ProPerKey))
    }

    func identify() async throws -> Identity {
        try next(.identify)
        return Identity(code: ModelCode(bytes: code), firmware: [])
    }

    func readBatteryReply() async throws -> (status: BatteryStatus, raw: [UInt8]) {
        try next(.battery)
        return (battery, [UInt8(battery.percent), battery.isCharging ? 0x10 : 0x00])
    }

    func read() async throws -> (block: [UInt8], palette: [UInt8]) {
        try next(.lighting)
        return (realF99ProBlock, Array(realF99ProReceiverPalettes.prefix(483)))
    }

    func readKeymap() async throws -> [UInt8] {
        try next(.keymap)
        return keymap
    }

    func readPerKey() async throws -> PerKeyColors {
        try next(.perKey)
        return try #require(PerKeyColors.parse(realF99ProPerKey))
    }

    func apply(_ change: LightingChange, color: (UInt8, UInt8, UInt8)?) async throws -> CableSaveReceipt {
        try next(.apply)
        return receipt
    }

    func applyPerKey(_ colors: PerKeyColors, ensureCustomMode: Bool) async throws -> CableSaveReceipt {
        try next(.applyPerKey)
        return receipt
    }

    func applyKeymap(_ changes: [KeymapChange], reference: KeymapBlock) async throws -> KeymapSaveReceipt {
        try next(.applyKeymap)
        keymapChanges.append(changes)
        if !keymapFailures.isEmpty { throw keymapFailures.removeFirst() }
        let block = try #require(KeymapBlock(keymapAfterSave ?? keymap))
        return KeymapSaveReceipt(backup: writes ? URL(fileURLWithPath: "/copias/cable/2026-12-12_10-00-00") : nil,
                                 keymap: block)
    }
}

private let notConfirmed = CableError.writeNotConfirmed(backup: URL(fileURLWithPath: "/copias/cable/x"), mismatch: true)

@MainActor
private func connected(_ link: FakeCableLink, _ clock: VirtualClock) async -> CableConnection {
    let connection = CableConnection(link: link, clock: clock)
    await connection.round()
    _ = await link.takeCalls()
    return connection
}

/// The first round: identity, then the battery, the lighting, the keymap and the per-key
/// colours; then nothing more until something is due.
@MainActor @Test func cableRoundReadsEverythingOnce() async throws {
    let link = FakeCableLink()
    let clock = VirtualClock()
    let connection = CableConnection(link: link, clock: clock)
    #expect(connection.saveAvailability == .identifying)
    await connection.round()
    #expect(await link.takeCalls() == [.identify, .battery, .lighting, .keymap, .perKey])
    #expect(connection.model == .f99Pro)
    #expect(connection.battery == BatteryStatus(percent: 88, isCharging: false))
    #expect(connection.lighting != nil && connection.perKey != nil && connection.keymap != nil)
    #expect(connection.keyMaps.count == 2)
    #expect(connection.keymapNote?.hasPrefix("leído") == true)
    #expect(connection.message == nil)
    #expect(connection.saveAvailability == .ready && connection.perKeySaveAvailability == .ready)
    clock.advance(by: .seconds(30))
    await connection.round()
    #expect(await link.takeCalls() == [])
}

/// A keyboard that is not in the catalog is identified and named, and nothing else is read.
@MainActor @Test func cableUnknownModelIsOnlyIdentified() async {
    let link = FakeCableLink()
    await link.setCode([0x03, 0x00, 0x00, 0x00, 0x09, 0x99])
    let clock = VirtualClock()
    let connection = CableConnection(link: link, clock: clock)
    await connection.round()
    #expect(await link.takeCalls() == [.identify])
    #expect(connection.message == "Modelo desconocido por cable · código 03 00 00 00 09 99")
    #expect(connection.saveAvailability == .unsupported)
    clock.advance(by: .seconds(600))
    await connection.round()
    #expect(await link.takeCalls() == [])
}

/// A listed model that is not writable: identity and battery, no lighting reads.
@MainActor @Test func cableOtherListedModelGetsOnlyTheBattery() async {
    let link = FakeCableLink()
    await link.setCode([0x03, 0x00, 0x00, 0x00, 0x03, 0x7C])   // AULA H108
    let connection = CableConnection(link: link, clock: VirtualClock())
    await connection.round()
    #expect(await link.takeCalls() == [.identify, .battery])
    #expect(connection.saveAvailability == .unsupported)
}

/// Typing while identifying is retried on the next round, without a message (M6); any other
/// failure shows. Nothing else is asked before the identity.
@MainActor @Test func cableIdentifyRetriesQuietlyWhileTyping() async {
    let link = FakeCableLink()
    await link.fail(.identify, with: .userTyping)
    await link.fail(.identify, with: .noResponse)
    let clock = VirtualClock()
    let connection = CableConnection(link: link, clock: clock)
    await connection.round()
    #expect(await link.takeCalls() == [.identify])
    #expect(connection.message == nil && connection.identity == nil)
    await connection.round()
    #expect(await link.takeCalls() == [.identify])
    #expect(connection.message == ErrorText.message(for: CableError.noResponse))
    await connection.round()
    #expect(await link.takeCalls() == [.identify, .battery, .lighting, .keymap, .perKey])
    #expect(connection.message == nil)
}

/// The battery: every 300 s, every 60 s while charging and not full, again on the next round
/// (30 s) after a failure. The first reading of the connection is the firmware's new measure.
@MainActor @Test func cableBatteryCadence() async {
    let link = FakeCableLink()
    let clock = VirtualClock()
    let connection = CableConnection(link: link, clock: clock)
    var readings: [(BatteryStatus, Bool)] = []
    connection.onBattery = { status, raw, remeasured in
        #expect(raw == [UInt8(status.percent), status.isCharging ? 0x10 : 0x00])
        readings.append((status, remeasured))
    }
    await connection.round()
    _ = await link.takeCalls()
    // Not charging: 300 s.
    for _ in 0..<9 {
        clock.advance(by: .seconds(30))
        await connection.round()
    }
    #expect(await link.takeCalls() == [])
    clock.advance(by: .seconds(30))
    await connection.round()
    #expect(await link.takeCalls() == [.battery])
    // Charging: 60 s.
    await link.setBattery(BatteryStatus(percent: 89, isCharging: true))
    clock.advance(by: .seconds(300))
    await connection.round()
    clock.advance(by: .seconds(30))
    await connection.round()
    #expect(await link.takeCalls() == [.battery])
    clock.advance(by: .seconds(30))
    await connection.round()
    #expect(await link.takeCalls() == [.battery])
    // A failure is tried again 30 s later, and its message goes with the next reading.
    await link.fail(.battery, with: .noResponse)
    clock.advance(by: .seconds(60))
    await connection.round()
    #expect(connection.message == ErrorText.message(for: CableError.noResponse))
    clock.advance(by: .seconds(30))
    await connection.round()
    #expect(await link.takeCalls() == [.battery, .battery])
    #expect(connection.message == nil)
    #expect(readings.map(\.1) == [true, false, false, false, false])
    #expect(readings.map(\.0.percent) == [88, 88, 89, 89, 89])
}

/// The battery is not read while a save runs (the save would hold the cable anyway).
@MainActor @Test func cableBatteryWaitsForTheSave() async {
    let link = FakeCableLink()
    let clock = VirtualClock()
    let connection = await connected(link, clock)
    clock.advance(by: .seconds(300))
    _ = await connection.applyLighting(LightingChange(mode: 1, brightness: nil, speed: nil, multicolor: true), color: nil) {
        await connection.round()
    }
    #expect(await link.takeCalls() == [.apply])
}

/// The keymap is read once; the per-key colours until they are read. Painting stays unavailable
/// until both have been read (minor 8), and a failure says why on the drawing and is tried again
/// on each round (minor 6).
@MainActor @Test func cablePerKeyNeedsTheKeymapAndTheColours() async {
    let link = FakeCableLink()
    await link.fail(.keymap, with: .noResponse)
    let clock = VirtualClock()
    let connection = CableConnection(link: link, clock: clock)
    await connection.round()
    #expect(await link.takeCalls() == [.identify, .battery, .lighting, .keymap])
    #expect(connection.saveAvailability == .ready && connection.perKeySaveAvailability == .reading)
    #expect(connection.perKeyReadError == ErrorText.message(for: CableError.noResponse))
    await link.fail(.perKey, with: .unexpectedReply(command: 0x86))
    clock.advance(by: .seconds(30))
    await connection.round()
    #expect(await link.takeCalls() == [.keymap, .perKey])
    #expect(connection.keymap != nil && connection.perKey == nil)
    #expect(connection.perKeySaveAvailability == .reading)
    #expect(connection.perKeyReadError == ErrorText.message(for: CableError.unexpectedReply(command: 0x86)))
    clock.advance(by: .seconds(30))
    await connection.round()
    #expect(await link.takeCalls() == [.perKey])
    #expect(connection.perKeySaveAvailability == .ready && connection.perKeyReadError == nil)
    // Typing only waits for the next round.
    let quiet = FakeCableLink()
    await quiet.fail(.perKey, with: .userTyping)
    let other = CableConnection(link: quiet, clock: VirtualClock())
    await other.round()
    #expect(other.perKeyReadError == nil && other.message == nil && other.perKeySaveAvailability == .reading)
}

/// A save the reread could not confirm forgets what it may have changed, so the next round
/// reads it again: the lighting, and the per-key colours after a per-key save (not the keymap).
@MainActor @Test func cableFailedSaveIsReadAgain() async throws {
    let link = FakeCableLink()
    let clock = VirtualClock()
    let connection = await connected(link, clock)
    await link.fail(.apply, with: notConfirmed)
    let failed = await connection.applyLighting(LightingChange(mode: 1, brightness: 5, speed: nil, multicolor: true),
                                                color: nil) {}
    #expect(failed?.isError == true)
    #expect(connection.lighting == nil && connection.perKey != nil)
    #expect(connection.saveAvailability == .reading)
    clock.advance(by: .seconds(30))
    await connection.round()
    #expect(await link.takeCalls() == [.apply, .lighting])

    await link.fail(.applyPerKey, with: notConfirmed)
    let colors = try #require(PerKeyColors.parse(realF99ProPerKey))
    _ = await connection.applyPerKey(colors) {}
    #expect(connection.lighting == nil && connection.perKey == nil && connection.keymap != nil)
    clock.advance(by: .seconds(30))
    await connection.round()
    #expect(await link.takeCalls() == [.applyPerKey, .lighting, .perKey])

    // Any other failure leaves what was read.
    await link.fail(.apply, with: .notSavedWhileTyping)
    _ = await connection.applyLighting(LightingChange(mode: 1, brightness: 5, speed: nil, multicolor: true), color: nil) {}
    #expect(connection.lighting != nil)
}

/// One way to save for both: busy while it runs (after `beforeSending`), what the reread
/// confirms, and the texts (minor 1, M1).
@MainActor @Test func cableSaveOutcomes() async throws {
    let link = FakeCableLink()
    let connection = await connected(link, VirtualClock())
    let change = LightingChange(mode: 1, brightness: 5, speed: nil, multicolor: true)
    var busyBeforeSending = false
    let saved = await connection.applyLighting(change, color: KeyColor(r: 255, g: 0, b: 0)) {
        busyBeforeSending = connection.busy && connection.saveAvailability == .saving
    }
    #expect(busyBeforeSending && !connection.busy)
    #expect(saved == CableSaveOutcome(text: "Guardado y comprobado", isError: false,
                                      summary: "Guardado y comprobado · copia previa 2026-12-12_10-00-00"))
    let colors = try #require(PerKeyColors.parse(realF99ProPerKey))
    let perKey = await connection.applyPerKey(colors) {}
    #expect(perKey?.summary == "Colores por tecla · Guardado y comprobado · copia previa 2026-12-12_10-00-00")
    await link.setNothingToWrite()
    let nothing = await connection.applyLighting(change, color: nil) {}
    #expect(nothing == CableSaveOutcome(text: "Ya estaba así; no se envió nada", isError: false,
                                        summary: "Ya estaba así; no se envió nada"))
    await link.fail(.applyPerKey, with: .noResponse)
    let failed = await connection.applyPerKey(colors) {}
    let text = ErrorText.message(for: CableError.noResponse)
    #expect(failed == CableSaveOutcome(text: text, isError: true, summary: "Colores por tecla · " + text))
    #expect(await link.takeCalls() == [.apply, .applyPerKey, .apply, .applyPerKey])
}

/// No save before the reads it starts from.
@MainActor @Test func cableSaveWaitsForTheReads() async throws {
    let link = FakeCableLink()
    await link.fail(.perKey, with: .noResponse)
    let connection = CableConnection(link: link, clock: VirtualClock())
    let change = LightingChange(mode: 1, brightness: 5, speed: nil, multicolor: true)
    #expect(await connection.applyLighting(change, color: nil) {} == nil)
    await connection.round()
    _ = await link.takeCalls()
    let colors = try #require(PerKeyColors.parse(realF99ProPerKey))
    #expect(await connection.applyPerKey(colors) {} == nil)
    #expect(await connection.applyLighting(change, color: nil) {} != nil)
    #expect(await link.takeCalls() == [.apply])
}

/// A closed connection (the cable went away) drops what was still in flight and stops its rounds.
@MainActor @Test func cableClosedConnectionDropsLateResults() async {
    let link = FakeCableLink()
    let connection = CableConnection(link: link, clock: VirtualClock())
    var readings = 0
    connection.onBattery = { _, _, _ in readings += 1 }
    connection.close()
    await connection.round()
    #expect(connection.identity == nil && readings == 0)
    await connection.run()
    #expect(connection.identity == nil)
}

// MARK: - Keymap

private let capsRemapped = keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000)

/// The first layer-0 read by cable keeps the reference map for that model code; the keymap save
/// is ready once both are known.
@MainActor @Test func cableKeymapReferenceIsSavedOnTheFirstRead() async throws {
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let link = FakeCableLink()
    let references = KeymapReference(root: root)
    let connection = CableConnection(link: link, clock: VirtualClock(), reference: references)
    #expect(connection.keymapSaveAvailability == .identifying)
    await connection.round()
    let real = try #require(KeymapBlock(realF99ProKeymap))
    #expect(connection.keymapBlock == real && connection.keymapReference == real)
    #expect(references.load(code: ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])) == real)
    #expect(connection.keymapSaveAvailability == .ready)
}

/// A reference already kept is never replaced by a later read, and the per-key colours take
/// their indices from it: a remapped Caps Lock keeps its colour index.
@MainActor @Test func cableKeymapReferenceIsKeptAndPaintsByIt() async throws {
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let code = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])
    let references = KeymapReference(root: root)
    let real = try #require(KeymapBlock(realF99ProKeymap))
    try references.saveIfAbsent(real, code: code)
    let link = FakeCableLink()
    await link.setKeymap(capsRemapped)
    let connection = CableConnection(link: link, clock: VirtualClock(), reference: references)
    await connection.round()
    #expect(connection.keymapBlock?.bytes == capsRemapped)
    #expect(connection.keymapReference == real)
    #expect(references.load(code: code) == real)
    for physical in PhysicalLayout.allCases {
        let map = try #require(connection.keyMaps[physical])
        #expect(map.index(of: 0x39) == 3)   // kVK_CapsLock
        #expect(map.index(of: 0x3B) == 5)   // kVK_Control
        #expect(map == KeyIndexMap.parse(realF99ProKeymap, physical: physical))
    }
    // Without a reference, the live map: index 3 is now a second Left Control.
    let plain = CableConnection(link: link, clock: VirtualClock())
    await plain.round()
    #expect(plain.keyMaps[.ansi]?.index(of: 0x39) == nil)
    #expect(plain.keymapReference == nil && plain.keymapSaveAvailability == .reading)
    #expect(await plain.applyKeymap([KeymapChange(index: 3, action: .key(usage: 0x39), expected: nil)]) {} == nil)
}

/// A keymap save: busy while it runs, the block the reread confirms, the texts; a save the reread
/// could not confirm forgets the keymap, so the next round reads it again.
@MainActor @Test func cableKeymapSaveOutcomes() async throws {
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let link = FakeCableLink()
    let clock = VirtualClock()
    let connection = CableConnection(link: link, clock: clock, reference: KeymapReference(root: root))
    await connection.round()
    _ = await link.takeCalls()
    let changes = [KeymapChange(index: 3, action: .modifier(bits: 0x01), expected: .key(usage: 0x39))]
    await link.setKeymapAfterSave(capsRemapped)
    var busyBeforeSending = false
    let saved = await connection.applyKeymap(changes) {
        busyBeforeSending = connection.busy && connection.keymapSaveAvailability == .saving
    }
    #expect(busyBeforeSending && !connection.busy)
    #expect(saved == CableSaveOutcome(text: "Guardado y comprobado", isError: false,
                                      summary: "Teclas · Guardado y comprobado · copia previa 2026-12-12_10-00-00"))
    #expect(connection.keymapBlock?.bytes == capsRemapped && connection.keymap == capsRemapped)
    #expect(connection.keymapReference?.bytes == realF99ProKeymap)
    #expect(await link.keymapChanges == [changes])

    await link.setNothingToWrite()
    let nothing = await connection.applyKeymap(changes) {}
    #expect(nothing?.summary == "Teclas · Ya estaba así; no se envió nada")

    await link.failKeymapSave(with: KeymapError.locked(index: 59))
    let refused = await connection.applyKeymap(changes) {}
    #expect(refused?.isError == true && refused?.text == ErrorText.message(for: KeymapError.locked(index: 59)))
    #expect(connection.keymapBlock != nil)

    await link.failKeymapSave(with: CableError.writeNotConfirmed(backup: URL(fileURLWithPath: "/copias/cable/x"),
                                                                 mismatch: true))
    let failed = await connection.applyKeymap(changes) {}
    #expect(failed?.isError == true)
    #expect(connection.keymapBlock == nil && connection.keymap == nil && connection.lighting != nil)
    #expect(connection.keymapSaveAvailability == .reading)
    #expect(connection.keyMaps.count == 2)   // still painted by the reference
    _ = await link.takeCalls()
    clock.advance(by: .seconds(30))
    await connection.round()
    #expect(await link.takeCalls() == [.keymap, .perKey])
    #expect(connection.keymapSaveAvailability == .ready)
}

/// Only for a writable model identified by cable.
@MainActor @Test func cableKeymapSaveNeedsAWritableModel() async throws {
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let link = FakeCableLink()
    await link.setCode([0x03, 0x00, 0x00, 0x00, 0x03, 0x7C])   // AULA H108
    let connection = CableConnection(link: link, clock: VirtualClock(), reference: KeymapReference(root: root))
    await connection.round()
    #expect(connection.keymapSaveAvailability == .unsupported)
    #expect(await connection.applyKeymap([KeymapChange(index: 3, action: .key(usage: 0x04), expected: nil)]) {} == nil)
    #expect(await link.takeCalls() == [.identify, .battery])
    #expect(!FileManager.default.fileExists(atPath: root.path))
}
