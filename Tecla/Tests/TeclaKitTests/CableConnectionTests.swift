import Foundation
import Testing
@testable import TeclaKit

/// A keyboard on its cable, call by call: the real F99 Pro data, unless a failure is queued for
/// that call. Logs every call.
actor FakeCableLink: CableLink {
    enum Call: String, Sendable {
        case identify, battery, lighting, keymap, perKey, apply, applyPerKey, applyKeymap, macros, applyMacros, restore
    }

    private(set) var calls: [Call] = []
    private var failures: [Call: [CableError]] = [:]
    private var code: [UInt8] = [0x03, 0x00, 0x00, 0x00, 0x01, 0x58]
    private var battery = BatteryStatus(percent: 88, isCharging: false)
    private var writes = true
    private var keymap = realF99ProKeymap
    /// The changes of each keymap save, in order.
    private(set) var keymapChanges: [[KeymapChange]] = []
    private var keymapFailures: [any Error] = []
    private var macros = [UInt8](repeating: 0, count: 512)
    private var macroFailures: [any Error] = []
    /// The arguments of each restore, in order.
    private(set) var restores: [(keymap: KeymapBlock?, macros: [UInt8]?, restoresMacros: Bool)] = []
    /// The reference given to each macro save.
    private(set) var macroReferences: [KeymapBlock?] = []
    /// Runs as each keymap or macro page read starts, before it answers.
    private var onRead: (@Sendable (Call) async -> Void)?

    func fail(_ call: Call, with error: CableError, times: Int = 1) {
        failures[call, default: []] += Array(repeating: error, count: times)
    }

    func setCode(_ code: [UInt8]) { self.code = code }
    func setBattery(_ battery: BatteryStatus) { self.battery = battery }
    /// The next saves find the keyboard already holding what they ask for.
    func setNothingToWrite() { writes = false }
    func setKeymap(_ keymap: [UInt8]) { self.keymap = keymap }
    func failKeymapSave(with error: any Error) { keymapFailures.append(error) }
    func setMacros(_ macros: [UInt8]) { self.macros = macros }
    func setOnRead(_ hook: @escaping @Sendable (Call) async -> Void) { onRead = hook }
    /// The next macro save or restore throws `error`.
    func failMacroSave(with error: any Error) { macroFailures.append(error) }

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
        if let onRead { await onRead(.keymap) }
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
        // As the writer does: the plan from what the keyboard holds now.
        let fresh = try #require(KeymapBlock(keymap))
        do {
            let planned = try KeymapPlan.apply(changes, to: fresh, reference: reference,
                                               macroCount: MacroPage.parse(macros)?.macros.count ?? 0)
            keymap = planned.bytes
            return KeymapSaveReceipt(backup: URL(fileURLWithPath: "/copias/cable/2026-12-12_10-00-00"), keymap: planned)
        } catch .nothingToChange {
            return KeymapSaveReceipt(backup: nil, keymap: fresh)
        }
    }

    func readMacros() async throws -> [UInt8] {
        if let onRead { await onRead(.macros) }
        try next(.macros)
        return macros
    }

    /// As the writer does: refused for an unreadable page or by the keys; nothing written when equal.
    func applyMacros(_ page: MacroPage, reference: KeymapBlock?) async throws -> MacroSaveReceipt {
        try next(.applyMacros)
        macroReferences.append(reference)
        if !macroFailures.isEmpty { throw macroFailures.removeFirst() }
        guard let old = MacroPage.parse(macros) else { throw MacroError.unreadablePage }
        guard page.bytes != macros else { return MacroSaveReceipt(backup: nil, page: old) }
        try MacroPlan.check(page, replacing: old, keymap: try #require(KeymapBlock(keymap)))
        macros = page.bytes
        return MacroSaveReceipt(backup: URL(fileURLWithPath: "/copias/cable/2026-12-12_10-00-01"), page: page)
    }

    /// Macros, then keys, with one backup, as the writer does (without its checks on the keys of the macros).
    func restore(keymap backup: KeymapBlock?, macros page: [UInt8]?, restoresMacros: Bool,
                 reference: KeymapBlock) async throws -> RestoreReceipt {
        try next(.restore)
        restores.append((backup, page, restoresMacros))
        if !macroFailures.isEmpty { throw macroFailures.removeFirst() }
        let folder = URL(fileURLWithPath: "/copias/cable/2026-12-12_10-00-02")
        var macroReceipt: MacroSaveReceipt?
        if restoresMacros, let page {
            let parsed = try #require(MacroPage.read(page))
            macroReceipt = MacroSaveReceipt(backup: page == macros ? nil : folder, page: parsed)
            macros = page
        }
        guard let backup else { return RestoreReceipt(backup: macroReceipt?.backup, macros: macroReceipt, keymap: nil, skips: []) }
        let fresh = try #require(KeymapBlock(keymap))
        let count = MacroPage.read(macros)?.macros.count ?? 0
        let plan = try KeymapPlan.restoring(backup, onto: fresh, reference: reference, macroCount: count,
                                            macrosFromBackup: page == macros)
        guard !plan.changes.isEmpty else {
            return RestoreReceipt(backup: macroReceipt?.backup, macros: macroReceipt,
                                  keymap: KeymapSaveReceipt(backup: nil, keymap: fresh), skips: plan.skips)
        }
        let planned = try KeymapPlan.apply(plan.changes, to: fresh, reference: reference, macroCount: count)
        keymap = planned.bytes
        return RestoreReceipt(backup: folder, macros: macroReceipt, keymap: KeymapSaveReceipt(backup: folder, keymap: planned),
                              skips: plan.skips)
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

/// The first round: identity, then the battery, the lighting, the keymap, the per-key colours
/// and the macro page; then nothing more until something is due.
@MainActor @Test func cableRoundReadsEverythingOnce() async throws {
    let link = FakeCableLink()
    let clock = VirtualClock()
    let connection = CableConnection(link: link, clock: clock)
    #expect(connection.saveAvailability == .identifying)
    await connection.round()
    #expect(await link.takeCalls() == [.identify, .battery, .lighting, .keymap, .perKey, .macros])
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
    #expect(await link.takeCalls() == [.identify, .battery, .lighting, .keymap, .perKey, .macros])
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
    #expect(await link.takeCalls() == [.identify, .battery, .lighting, .keymap, .macros])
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
    #expect(await plain.applyKeymap([KeymapChange(index: 3, action: .key(usage: 0x39), expected: .key(usage: 0x39))]) {} == nil)
}

/// A keymap save: busy while it runs, the block the reread confirms, the texts.
@MainActor @Test func cableKeymapSaveOutcomes() async throws {
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let link = FakeCableLink()
    let connection = CableConnection(link: link, clock: VirtualClock(), reference: KeymapReference(root: root))
    await connection.round()
    _ = await link.takeCalls()
    let changes = [KeymapChange(index: 3, action: .modifier(bits: 0x01), expected: .key(usage: 0x39))]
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
    #expect(await link.takeCalls() == [.applyKeymap])

    let same = [KeymapChange(index: 3, action: .modifier(bits: 0x01), expected: .modifier(bits: 0x01))]
    let nothing = await connection.applyKeymap(same) {}
    #expect(nothing?.summary == "Teclas · Ya estaba así; no se envió nada")
    #expect(await link.takeCalls() == [.applyKeymap])
}

/// Any keymap save that fails or is refused reads the map again at once (the usual 0x83), so the
/// next save starts from what the keyboard holds: here the keyboard was remapped behind Tecla's
/// back, the first save is refused, and one decided on the block read again goes through.
@MainActor @Test func cableKeymapRefusedSaveReadsTheMapAgain() async throws {
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let link = FakeCableLink()
    let connection = CableConnection(link: link, clock: VirtualClock(), reference: KeymapReference(root: root))
    await connection.round()
    _ = await link.takeCalls()
    await link.setKeymap(capsRemapped)  // changed with the HUB meanwhile
    let draft = try #require(connection.keymapBlock)
    let refused = await connection.applyKeymap([KeymapChange(index: 3, action: .key(usage: 0x04), expected: draft[3])]) {}
    #expect(refused?.text == ErrorText.message(for: KeymapError.changedMeanwhile(indices: [3])))
    #expect(await link.takeCalls() == [.applyKeymap, .keymap])
    let current = try #require(connection.keymapBlock)
    #expect(current.bytes == capsRemapped && connection.keymapSaveAvailability == .ready)
    let saved = await connection.applyKeymap([KeymapChange(index: 3, action: .key(usage: 0x04), expected: current[3])]) {}
    #expect(saved?.isError == false)
    #expect(connection.keymapBlock?[3] == .key(usage: 0x04))

    // Not confirmed, or any other failure: the same; a read that fails leaves it to the next round.
    for error: any Error in [CableError.writeNotConfirmed(backup: URL(fileURLWithPath: "/copias/cable/x"), mismatch: true),
                             CableError.noResponse, KeymapError.implausibleBlock(indices: [59])] {
        _ = await link.takeCalls()
        await link.failKeymapSave(with: error)
        let failed = await connection.applyKeymap([KeymapChange(index: 3, action: .key(usage: 0x05),
                                                                expected: .key(usage: 0x04))]) {}
        #expect(failed?.isError == true)
        #expect(await link.takeCalls() == [.applyKeymap, .keymap], "\(error)")
        #expect(connection.keymapBlock?[3] == .key(usage: 0x04) && connection.lighting != nil)
    }
    await link.failKeymapSave(with: CableError.noResponse)
    await link.fail(.keymap, with: .noResponse)
    _ = await connection.applyKeymap([KeymapChange(index: 3, action: .key(usage: 0x05), expected: .key(usage: 0x04))]) {}
    #expect(connection.keymapBlock == nil && connection.keymapSaveAvailability == .reading)
    #expect(connection.keyMaps.count == 2)   // still painted by the reference
    _ = await link.takeCalls()
    await connection.round()
    #expect(await link.takeCalls() == [.keymap, .perKey])
    #expect(connection.keymapSaveAvailability == .ready)
}

/// A reference file that is not 504 bytes, or has no Fn, is reported and never replaced; the
/// keymap cannot be saved meanwhile.
@MainActor @Test func cableKeymapUnusableReferenceIsReported() async throws {
    let code = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])
    for content in [[UInt8]([1, 2, 3]), keymap(realF99ProKeymap, setting: 59, to: 0x0000_0004)] {
        let root = temporaryBackupRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("keymap-0-030000000158.bin")
        try Data(content).write(to: file)
        let references = KeymapReference(root: root)
        #expect(references.stored(code: code) == .unusable(file))
        #expect(references.load(code: code) == nil)
        let link = FakeCableLink()
        let connection = CableConnection(link: link, clock: VirtualClock(), reference: references)
        await connection.round()
        #expect(connection.keymapReference == nil)
        #expect(connection.keymapSaveAvailability == .referenceUnusable)
        #expect(connection.keymapReferenceProblem?.contains("keymap-0-030000000158.bin") == true)
        #expect(CableSaveAvailability.referenceUnusable.note(via: .cable)
                == "No se puede usar el mapa original de este teclado; no se cambian teclas")
        #expect(await connection.applyKeymap([KeymapChange(index: 3, action: .key(usage: 0x04),
                                                           expected: .key(usage: 0x39))]) {} == nil)
        #expect(try Data(contentsOf: file) == Data(content))
        // Painting goes by the live map meanwhile.
        #expect(connection.keyMaps[.ansi] == KeyIndexMap.parse(realF99ProKeymap, physical: .ansi))
    }
}

/// A first read with no Fn is not kept as the reference: the map is read again on the next round.
@MainActor @Test func cableKeymapImplausibleFirstReadIsNotKept() async throws {
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let code = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])
    let references = KeymapReference(root: root)
    let link = FakeCableLink()
    await link.setKeymap([UInt8](repeating: 0, count: 504))
    let clock = VirtualClock()
    let connection = CableConnection(link: link, clock: clock, reference: references)
    await connection.round()
    #expect(references.stored(code: code) == .absent)
    #expect(connection.keymapReference == nil && connection.keymapSaveAvailability == .reading)
    await link.setKeymap(realF99ProKeymap)
    _ = await link.takeCalls()
    clock.advance(by: .seconds(30))
    await connection.round()
    #expect(await link.takeCalls() == [.keymap, .perKey])
    #expect(references.load(code: code)?.bytes == realF99ProKeymap)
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
    #expect(await connection.applyKeymap([KeymapChange(index: 3, action: .key(usage: 0x04), expected: .key(usage: 0x39))]) {} == nil)
    #expect(await link.takeCalls() == [.identify, .battery])
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

// MARK: - Macros and restore

private let tapA = [MacroEvent(kind: .key, down: true, code: 0x04, delay: 10), MacroEvent(kind: .key, down: false, code: 0x04, delay: 10)]

private func macroPage(_ names: [String]) throws -> MacroPage {
    try MacroPage(macros: names.map { try Macro(name: $0, events: tapA) })
}

/// The macro page is read once, as empty, a page, or unreadable; a failed read is tried again on
/// the next round. An unreadable page blocks macro saves.
@MainActor @Test func cableMacroPageIsReadOnce() async throws {
    let cases: [([UInt8], MacroPageState, CableSaveAvailability)] = [
        ([UInt8](repeating: 0, count: 512), .empty, .ready),
        (try macroPage(["M1"]).bytes, .page(try macroPage(["M1"])), .ready),
        ([UInt8](repeating: 0xFF, count: 512), .unreadable, .macrosUnreadable),
    ]
    for (bytes, state, availability) in cases {
        let link = FakeCableLink()
        await link.setMacros(bytes)
        let connection = CableConnection(link: link, clock: VirtualClock())
        #expect(connection.macroPage == .unknown && connection.macroSaveAvailability == .identifying)
        await connection.round()
        #expect(connection.macroPage == state && connection.macroSaveAvailability == availability)
        #expect(MacroPageState(bytes) == state)
    }
    let none = try MacroPage(macros: [])
    let a = try macroPage(["A"])
    #expect(MacroPageState.empty.page == none && MacroPageState.unreadable.page == nil)
    #expect(MacroPageState.unknown.page == nil && MacroPageState.page(a).page == a)
    #expect(CableSaveAvailability.macrosUnreadable.note(via: .cable) == "Este teclado tiene macros que Tecla no sabe leer. No las tocará.")

    let link = FakeCableLink()
    await link.fail(.macros, with: .noResponse)
    let clock = VirtualClock()
    let connection = CableConnection(link: link, clock: clock)
    await connection.round()
    #expect(connection.macroPage == .unknown && connection.macroSaveAvailability == .reading)
    #expect(connection.macroReadError == ErrorText.message(for: CableError.noResponse) && connection.message == nil)
    _ = await link.takeCalls()
    clock.advance(by: .seconds(30))
    await connection.round()
    #expect(await link.takeCalls() == [.macros])
    #expect(connection.macroPage == .empty && connection.macroSaveAvailability == .ready && connection.macroReadError == nil)
}

/// A macro save: busy while it runs, the page the reread confirms, the texts; any failure or
/// refusal reads the page again at once.
@MainActor @Test func cableMacroSaveOutcomes() async throws {
    let link = FakeCableLink()
    let connection = await connected(link, VirtualClock())
    var busyBeforeSending = false
    let saved = await connection.applyMacros(try macroPage(["M1"])) {
        busyBeforeSending = connection.busy && connection.macroSaveAvailability == .saving
    }
    #expect(busyBeforeSending && !connection.busy)
    #expect(saved == CableSaveOutcome(text: "Guardado y comprobado", isError: false,
                                      summary: "Macros · Guardado y comprobado · copia previa 2026-12-12_10-00-01"))
    #expect(connection.macroPage == .page(try macroPage(["M1"])))
    #expect(await link.takeCalls() == [.applyMacros])
    let same = await connection.applyMacros(try macroPage(["M1"])) {}
    #expect(same?.summary == "Macros · Ya estaba así; no se envió nada")
    _ = await link.takeCalls()

    // A key uses M1: deleting it is refused, and the page is read again.
    await link.setKeymap(keymap(realF99ProKeymap, setting: 60, to: 0x0301_0100))
    let refused = await connection.applyMacros(try MacroPage(macros: [])) {}
    #expect(refused?.text == ErrorText.message(for: MacroError.inUse(index: 0)) && refused?.isError == true)
    #expect(await link.takeCalls() == [.applyMacros, .macros])
    #expect(connection.macroPage == .page(try macroPage(["M1"])))
    // Not confirmed: the same; a read that fails leaves it to the next round.
    await link.failMacroSave(with: CableError.writeNotConfirmed(backup: URL(fileURLWithPath: "/copias/cable/x"), mismatch: true))
    await link.fail(.macros, with: .noResponse)
    _ = await connection.applyMacros(try macroPage(["M1", "M2"])) {}
    #expect(await link.takeCalls() == [.applyMacros, .macros])
    #expect(connection.macroPage == .unknown && connection.macroSaveAvailability == .reading)
    #expect(await connection.applyMacros(try macroPage(["M1"])) {} == nil)
    await connection.round()
    #expect(await link.takeCalls() == [.macros])
    #expect(connection.macroSaveAvailability == .ready)
}

/// Only for a writable model identified by cable, once the page has been read.
@MainActor @Test func cableMacroSaveNeedsAWritableModel() async throws {
    let link = FakeCableLink()
    await link.setCode([0x03, 0x00, 0x00, 0x00, 0x03, 0x7C])   // AULA H108
    let connection = CableConnection(link: link, clock: VirtualClock())
    await connection.round()
    #expect(connection.macroSaveAvailability == .unsupported && connection.restoreAvailability == .unsupported)
    #expect(await connection.applyMacros(try macroPage(["M1"])) {} == nil)
    #expect(await link.takeCalls() == [.identify, .battery])
}

/// A restore: only a backup of this keyboard's model code, only the parts asked for, and both
/// the keymap and the page as the keyboard confirms them; keys left alone are returned.
@MainActor @Test func cableRestore() async throws {
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let link = FakeCableLink()
    let connection = CableConnection(link: link, clock: VirtualClock(), reference: KeymapReference(root: root))
    #expect(connection.restoreAvailability == .identifying)
    await connection.round()
    _ = await link.takeCalls()
    #expect(connection.restoreAvailability == .ready)
    var saved = keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000)  // Caps Lock → LCtrl
    saved = keymap(saved, setting: 59, to: 0x0000_0004)                // Fn changed: skipped
    saved = keymap(saved, setting: 60, to: 0x0301_0100)                // F9 → M1
    let blocks = ["keymap-0": saved, "macros": try macroPage(["M1"]).bytes]
    func source(_ code: String) -> RestoreSource {
        RestoreSource(manifest: BackupManifest(date: Date(), model: "F99 Pro", code: code, firmware: "", channel: "receptor",
                                               blocks: Array(blocks.keys), folder: URL(fileURLWithPath: "/copias/r")),
                      blocks: blocks)
    }

    let other = await connection.restore(source("03 00 00 00 00 CD"), keys: true, macros: true) {}
    #expect(other?.outcome.text == ErrorText.message(for: RestoreError.otherKeyboard) && other?.outcome.isError == true)
    #expect(await link.takeCalls() == [])
    #expect(await connection.restore(source("03 00 00 00 01 58"), keys: false, macros: false) {} == nil)

    var busyBeforeSending = false
    let done = await connection.restore(source("03 00 00 00 01 58"), keys: true, macros: true) {
        busyBeforeSending = connection.busy && connection.restoreAvailability == .saving
    }
    #expect(busyBeforeSending && !connection.busy)
    #expect(done == CableRestoreOutcome(outcome: CableSaveOutcome(
        text: "Guardado y comprobado", isError: false,
        summary: "Restaurar copia · Guardado y comprobado · copia previa 2026-12-12_10-00-02"),
        skips: [RestoreSkip(index: 59, reason: .locked)]))
    #expect(done?.skipped == [59])
    #expect(await link.takeCalls() == [.restore])
    let restored = await link.restores
    #expect(restored.count == 1 && restored.first?.keymap?.bytes == saved && restored.first?.macros == blocks["macros"])
    #expect(restored.first?.restoresMacros == true)
    #expect(connection.macroPage == .page(try macroPage(["M1"])))
    #expect(connection.keymapBlock?[3] == .modifier(bits: 0x01) && connection.keymapBlock?[60] == .macro(index: 0, count: 1))
    #expect(connection.keymapBlock?[59] == .fn)

    // Keys only: the macros are not sent.
    _ = await connection.restore(source("03 00 00 00 01 58"), keys: true, macros: false) {}
    let last = await link.restores.last
    #expect(last?.restoresMacros == false && last?.macros == blocks["macros"] && last?.keymap != nil)
    _ = await link.takeCalls()

    // Any failure reads both again at once.
    await link.failMacroSave(with: CableError.noResponse)
    let failed = await connection.restore(source("03 00 00 00 01 58"), keys: true, macros: true) {}
    #expect(failed?.outcome.isError == true && failed?.skipped == [])
    #expect(await link.takeCalls() == [.restore, .keymap, .macros])
    #expect(connection.restoreAvailability == .ready)

    // Stopped halfway: the text says what happened and names the backup from before.
    let before = URL(fileURLWithPath: "/copias/cable/2026-12-12_09-59-59")
    await link.failMacroSave(with: RestoreError.notCompleted(backup: before, macros: .restored, keys: .notConfirmed))
    let half = await connection.restore(source("03 00 00 00 01 58"), keys: true, macros: true) {}
    #expect(half?.outcome.isError == true && half?.outcome.text.contains("2026-12-12_09-59-59") == true)
    #expect(half?.outcome.text.contains("No se ha escrito nada") == false)
}

/// A macro save passes the reference map down, so the writer can check the 0x83 it reads.
@MainActor @Test func cableMacroSavePassesTheReference() async throws {
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let link = FakeCableLink()
    let connection = CableConnection(link: link, clock: VirtualClock(), reference: KeymapReference(root: root))
    await connection.round()
    _ = await connection.applyMacros(try macroPage(["M1"])) {}
    let plain = CableConnection(link: link, clock: VirtualClock())
    await plain.round()
    _ = await plain.applyMacros(try macroPage(["M2"])) {}
    let references = await link.macroReferences
    let real = KeymapBlock(realF99ProKeymap)
    #expect(real != nil && references == [real, nil])
}

/// A page stamped with the firmware's marker reads as the page.
@Test func macroPageStateToleratesTheMarker() throws {
    var stamped = try macroPage(["M1"]).bytes
    stamped[126] = 0x5A
    stamped[127] = 0xA5
    #expect(MacroPageState(stamped) == .page(try macroPage(["M1"])))
    var zeros = [UInt8](repeating: 0, count: 512)
    zeros[126] = 0x5A
    zeros[127] = 0xA5
    #expect(MacroPageState(zeros) == .empty)
}

// MARK: - A save that does not go through keeps what was read

/// What the connection published as each keymap or macro page read started.
@MainActor private final class Seen {
    var keymaps: [KeymapBlock?] = []
    var keymapAvailability: [CableSaveAvailability] = []
    var pages: [MacroPageState] = []
    var macroAvailability: [CableSaveAvailability] = []
}

@MainActor private func watch(_ connection: CableConnection, through link: FakeCableLink) async -> Seen {
    let seen = Seen()
    await link.setOnRead { call in
        await MainActor.run {
            switch call {
            case .keymap:
                seen.keymaps.append(connection.keymapBlock)
                seen.keymapAvailability.append(connection.keymapSaveAvailability)
            case .macros:
                seen.pages.append(connection.macroPage)
                seen.macroAvailability.append(connection.macroSaveAvailability)
            default:
                break
            }
        }
    }
    return seen
}

/// A keymap save that is refused, fails or is not confirmed keeps publishing the map read while
/// it is read again (no save can start meanwhile), so «Teclas» keeps its draft; the reread
/// replaces it. Only when that read fails too is the map unknown, with why.
@MainActor @Test func cableFailedKeymapSaveKeepsTheMapWhileItIsReadAgain() async throws {
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let link = FakeCableLink()
    let connection = CableConnection(link: link, clock: VirtualClock(), reference: KeymapReference(root: root))
    await connection.round()
    _ = await link.takeCalls()
    let before = try #require(connection.keymapBlock)
    let seen = await watch(connection, through: link)
    for error: any Error in [CableError.notSavedWhileTyping, CableError.noResponse, notConfirmed,
                             KeymapError.implausibleBlock(indices: [59])] {
        await link.failKeymapSave(with: error)
        let failed = await connection.applyKeymap([KeymapChange(index: 3, action: .key(usage: 0x04), expected: before[3])]) {}
        #expect(failed?.isError == true)
        #expect(await link.takeCalls() == [.applyKeymap, .keymap], "\(error)")
        #expect(seen.keymaps.last == before && seen.keymapAvailability.last == .reading, "\(error)")
        #expect(connection.keymapBlock == before && connection.keymapSaveAvailability == .ready, "\(error)")
    }
    await link.failKeymapSave(with: CableError.noResponse)
    await link.fail(.keymap, with: .unexpectedReply(command: 0x83))
    _ = await connection.applyKeymap([KeymapChange(index: 3, action: .key(usage: 0x04), expected: before[3])]) {}
    #expect(seen.keymaps.last == before)
    #expect(connection.keymapBlock == nil && connection.keymapSaveAvailability == .reading)
    #expect(connection.perKeyReadError == ErrorText.message(for: CableError.unexpectedReply(command: 0x83)))
}

/// The same for the macro page: a save given up while the user types, one refused by the keys,
/// or one not confirmed keeps the page read until the reread replaces it.
@MainActor @Test func cableFailedMacroSaveKeepsThePageWhileItIsReadAgain() async throws {
    let link = FakeCableLink()
    await link.setMacros(try macroPage(["M1"]).bytes)
    let connection = await connected(link, VirtualClock())
    let before = MacroPageState.page(try macroPage(["M1"]))
    #expect(connection.macroPage == before)
    let seen = await watch(connection, through: link)
    for error: any Error in [CableError.notSavedWhileTyping, CableError.noResponse, notConfirmed, MacroError.inUse(index: 0)] {
        await link.failMacroSave(with: error)
        let failed = await connection.applyMacros(try macroPage(["M1", "M2"])) {}
        #expect(failed?.isError == true)
        #expect(await link.takeCalls() == [.applyMacros, .macros], "\(error)")
        #expect(seen.pages.last == before && seen.macroAvailability.last == .reading, "\(error)")
        #expect(connection.macroPage == before && connection.macroSaveAvailability == .ready, "\(error)")
    }
    // Not confirmed, and the write did land: the reread shows it.
    await link.setMacros(try macroPage(["M1", "M2"]).bytes)
    await link.failMacroSave(with: notConfirmed)
    _ = await connection.applyMacros(try macroPage(["M1", "M2"])) {}
    #expect(seen.pages.last == before)
    #expect(connection.macroPage == .page(try macroPage(["M1", "M2"])))
    // The reread fails too: unknown, with why, in «Macros» only.
    await link.failMacroSave(with: CableError.noResponse)
    await link.fail(.macros, with: .noResponse)
    _ = await connection.applyMacros(try macroPage(["M1"])) {}
    #expect(connection.macroPage == .unknown && connection.macroSaveAvailability == .reading)
    #expect(connection.macroReadError == ErrorText.message(for: CableError.noResponse) && connection.message == nil)
}

/// A restore that does not go through keeps both the map and the page until they are read again.
@MainActor @Test func cableFailedRestoreKeepsTheMapAndThePageWhileTheyAreReadAgain() async throws {
    let root = temporaryBackupRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let link = FakeCableLink()
    let connection = CableConnection(link: link, clock: VirtualClock(), reference: KeymapReference(root: root))
    await connection.round()
    _ = await link.takeCalls()
    let keymapBefore = try #require(connection.keymapBlock)
    let pageBefore = connection.macroPage
    let blocks = ["keymap-0": keymap(realF99ProKeymap, setting: 3, to: 0x0001_0000), "macros": try macroPage(["M1"]).bytes]
    let source = RestoreSource(manifest: BackupManifest(date: Date(), model: "F99 Pro", code: "03 00 00 00 01 58", firmware: "",
                                                         channel: "cable", blocks: Array(blocks.keys),
                                                         folder: URL(fileURLWithPath: "/copias/r")),
                               blocks: blocks)
    let seen = await watch(connection, through: link)
    await link.failMacroSave(with: CableError.notSavedWhileTyping)
    let failed = await connection.restore(source, keys: true, macros: true) {}
    #expect(failed?.outcome.isError == true)
    #expect(await link.takeCalls() == [.restore, .keymap, .macros])
    #expect(seen.keymaps == [keymapBefore] && seen.pages == [pageBefore])
    #expect(seen.keymapAvailability == [.reading] && seen.macroAvailability == [.reading])
    #expect(connection.keymapBlock == keymapBefore && connection.macroPage == pageBefore)
    #expect(connection.restoreAvailability == .ready)
}

/// A macro page that cannot be read says so in «Macros» only (not in the menu or the header), and
/// is tried at most `macroReadAttempts` times on one connection; a new connection starts again.
@MainActor @Test func cableMacroPageReadFailuresStayInMacrosAndStop() async throws {
    let link = FakeCableLink()
    await link.fail(.macros, with: .noResponse, times: CableConnection.macroReadAttempts)
    let clock = VirtualClock()
    let connection = CableConnection(link: link, clock: clock)
    await connection.round()
    #expect(connection.message == nil)
    #expect(connection.macroReadError == ErrorText.message(for: CableError.noResponse) && !connection.macroReadStopped)
    #expect(connection.lighting != nil && connection.saveAvailability == .ready)
    for _ in 0 ..< CableConnection.macroReadAttempts + 2 {
        clock.advance(by: .seconds(30))
        await connection.round()
    }
    #expect(await link.takeCalls().filter { $0 == .macros }.count == CableConnection.macroReadAttempts)
    #expect(connection.macroPage == .unknown && connection.macroReadStopped && connection.message == nil)

    let again = CableConnection(link: link, clock: clock)
    await again.round()
    #expect(again.macroPage == .empty && again.macroReadError == nil && !again.macroReadStopped)
}
