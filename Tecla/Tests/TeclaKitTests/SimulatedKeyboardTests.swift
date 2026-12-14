import Foundation
import Testing
@testable import TeclaKit

// The real cable code (`CableLightingWriter`, `CableConnection`) against the keyboard that exists
// only in memory: it must connect, read everything and save as with the real F99 Pro.

private func simWriter(_ keyboard: SimulatedCableKeyboard, _ clock: VirtualClock) -> CableLightingWriter {
    CableLightingWriter(transport: keyboard, idle: FakeIdle(), backups: BackupStore(root: temporaryBackupRoot()),
                        clock: clock)
}

/// A connection as the app makes one (`AppModel.connectCable`), on a virtual clock, after one round.
@MainActor
private func connected(_ keyboard: SimulatedCableKeyboard) async -> CableConnection {
    let clock = VirtualClock()
    let connection = CableConnection(link: simWriter(keyboard, clock), clock: clock,
                                     reference: KeymapReference(root: temporaryBackupRoot()))
    await connection.round()
    return connection
}

private let tapA = [MacroEvent(kind: .key, down: true, code: 0x04, delay: 10),
                    MacroEvent(kind: .key, down: false, code: 0x04, delay: 10)]

@Test func simulatedKeyboardIdentifiesAsTheF99Pro() async throws {
    let keyboard = SimulatedCableKeyboard()
    let writer = simWriter(keyboard, VirtualClock())
    let identity = try await writer.identify()
    #expect(identity.code == ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58]))
    #expect(await writer.model == .f99Pro)
    let battery = try await writer.readBatteryReply()
    #expect(battery.status == BatteryStatus(percent: 87, isCharging: false))
    #expect(battery.raw == [87, 0x00])
    #expect(keyboard.battery == BatteryStatus(percent: 87, isCharging: false))
    #expect(keyboard.unknownFrames.isEmpty)
}

/// The defaults agree with the captures of the real keyboard (docs/datos-reales) and are visible.
@Test func simulatedKeyboardDefaultsMatchTheRealCaptures() throws {
    let keyboard = SimulatedCableKeyboard()
    #expect(keyboard.keymap.bytes == realF99ProKeymap)
    #expect(keyboard.palette == Array(realF99ProReceiverPalettes.prefix(483)))
    #expect(keyboard.lightingBlock.count == 128)
    // The real block, but for the current effect and its levels.
    var real = realF99ProBlock
    real[9] = 0x00
    real[10] = 0x01
    real[58] = 5
    real[59] = 0x30
    #expect(keyboard.lightingBlock == real)
    let settings = try #require(keyboard.lightingSettings)
    #expect(settings == LightingSettings(mode: 1, brightness: 5, speed: 3, multicolor: false))
    #expect(keyboard.lighting?.color != nil)
    #expect(keyboard.perKeyColors.litIndices.count == PerKeyColors.count)
    for index in [9, 14, 15, 21, 83, 88, 89, 95] {
        #expect(keyboard.perKeyColors[index] == KeyColor(r: 0, g: 0, b: 0xFF))
    }
    #expect(MacroPage.isEmpty(keyboard.macroPage))
}

@MainActor
@Test func simulatedKeyboardIsReadWhollyAtConnect() async throws {
    let keyboard = SimulatedCableKeyboard()
    let connection = await connected(keyboard)
    #expect(connection.message == nil)
    #expect(connection.model == .f99Pro)
    #expect(connection.battery == BatteryStatus(percent: 87, isCharging: false))
    #expect(connection.lighting == LightingSummary.parse(keyboard.lightingBlock, palette: keyboard.palette))
    #expect(connection.lighting?.effect == 1)
    #expect(connection.perKey == keyboard.perKeyColors)
    #expect(connection.keymap == keyboard.keymap.bytes)
    #expect(connection.keymapReference == keyboard.keymap)
    #expect(connection.perKeyReadError == nil)
    #expect(connection.macroPage == .empty)
    #expect(connection.macroReadError == nil)
    #expect(connection.saveAvailability == .ready)
    #expect(connection.perKeySaveAvailability == .ready)
    #expect(connection.keymapSaveAvailability == .ready)
    #expect(connection.macroSaveAvailability == .ready)
    #expect(!connection.keyMaps.isEmpty)
    #expect(keyboard.unknownFrames.isEmpty)
}

@MainActor
@Test func simulatedKeyboardKeepsASavedLighting() async throws {
    let keyboard = SimulatedCableKeyboard()
    let connection = await connected(keyboard)
    let green = KeyColor(r: 0, g: 0xFF, b: 0)
    let outcome = await connection.applyLighting(LightingChange(mode: 2, brightness: 7, speed: 1, multicolor: false),
                                                 color: green, beforeSending: {})
    #expect(outcome?.isError == false)
    #expect(outcome?.text == tr("Guardado y comprobado"))
    #expect(keyboard.lightingSettings == LightingSettings(mode: 2, brightness: 7, speed: 1, multicolor: false))
    #expect(keyboard.lighting?.color == green)
    // A new connection reads what was saved.
    let again = await connected(keyboard)
    #expect(again.lighting == connection.lighting)
    #expect(again.lighting?.effect == 2)
    #expect(again.lighting?.color == green)
    #expect(keyboard.unknownFrames.isEmpty)
}

@MainActor
@Test func simulatedKeyboardKeepsSavedPerKeyColours() async throws {
    let keyboard = SimulatedCableKeyboard()
    let connection = await connected(keyboard)
    let colors = PerKeyColors.black.with(index: 9, color: KeyColor(r: 0xFF, g: 0, b: 0))
        .with(index: 125, color: KeyColor(r: 1, g: 2, b: 3))
    let outcome = await connection.applyPerKey(colors, beforeSending: {})
    #expect(outcome?.isError == false)
    #expect(keyboard.perKeyColors == colors)
    #expect(keyboard.lightingSettings?.mode == LightingSettings.customMode)
    let again = await connected(keyboard)
    #expect(again.perKey == colors)
    #expect(again.lighting?.effect == LightingSettings.customMode)
    #expect(keyboard.unknownFrames.isEmpty)
}

@MainActor
@Test func simulatedKeyboardKeepsASavedKeymapAndMacros() async throws {
    let keyboard = SimulatedCableKeyboard()
    let connection = await connected(keyboard)
    let block = try #require(connection.keymapBlock)
    let index = try #require((0..<KeymapBlock.entryCount).first { block[$0] == .key(usage: 0x04) })
    let keys = await connection.applyKeymap([KeymapChange(index: index, action: .key(usage: 0x05),
                                                          expected: .key(usage: 0x04))], beforeSending: {})
    #expect(keys?.isError == false)
    #expect(keyboard.keymap[index] == .key(usage: 0x05))
    let page = try MacroPage(macros: [Macro(name: "a", events: tapA)])
    let macros = await connection.applyMacros(page, beforeSending: {})
    #expect(macros?.isError == false)
    #expect(keyboard.macroPage == page.bytes)
    let again = await connected(keyboard)
    #expect(again.keymapBlock?[index] == .key(usage: 0x05))
    #expect(again.macroPage == .page(page))
    #expect(keyboard.unknownFrames.isEmpty)
}

/// The keymap reply carries, after the 504 bytes, the 6-byte tail the last 0x03 wrote (zeros at first).
@Test func simulatedKeyboardKeymapReplyCarriesTheTail() async throws {
    let keyboard = SimulatedCableKeyboard()
    let writer = simWriter(keyboard, VirtualClock())
    _ = try await writer.identify()
    let raw = try await writer.readKeymapRaw()
    #expect(raw.block == realF99ProKeymap)
    #expect(raw.tail == [UInt8](repeating: 0, count: 6))
    var frame = CableRequest.writeKeymap(block: realF99ProKeymap, tail: [1, 2, 3, 4, 5, 6]).bytes
    try await keyboard.setFeature(frame)
    frame = CableRequest.readKeymap.bytes
    try await keyboard.setFeature(frame)
    let reply = try await keyboard.getFeature()
    #expect(reply.count == CableRequest.frameLength)
    #expect(Array(reply[0..<8]) == Array(frame[0..<8]))
    #expect(Array(reply[512..<518]) == [1, 2, 3, 4, 5, 6])
    #expect(keyboard.unknownFrames.isEmpty)
}

/// As strict as the real transport: a frame `CableSafetyGate.checkShape` refuses is refused with
/// the same error, and changes nothing.
@Test func simulatedKeyboardRefusesWhatTheGateRefuses() async throws {
    let keyboard = SimulatedCableKeyboard()
    let block = keyboard.lightingBlock
    let perKey = keyboard.perKeyColors

    var notAllowed = [UInt8](repeating: 0, count: 520)
    notAllowed[0] = 0x06
    notAllowed[1] = 0x11
    await #expect(throws: CableError.blocked(.cableCommandNotAllowed(command: 0x11))) {
        try await keyboard.setFeature(notAllowed)
    }

    var write = CableRequest.writeLighting(Array(repeating: 0x00, count: 128)).bytes
    write[200] = 0x01  // past the block: not the allowed shape
    await #expect(throws: CableError.blocked(.frameShapeNotAllowed(command: 0x04))) {
        try await keyboard.setFeature(write)
    }

    var perKeyWrite = CableRequest.writePerKey(PerKeyColors.black.bytes).bytes
    perKeyWrite.removeLast()
    await #expect(throws: CableError.blocked(.malformedFrame)) {
        try await keyboard.setFeature(perKeyWrite)
    }

    let noFn = CableRequest.writeKeymap(block: [UInt8](repeating: 0, count: 504), tail: [0, 0, 0, 0, 0, 0]).bytes
    await #expect(throws: CableError.blocked(.frameShapeNotAllowed(command: 0x03))) {
        try await keyboard.setFeature(noFn)
    }

    #expect(keyboard.lightingBlock == block)
    #expect(keyboard.perKeyColors == perKey)
    #expect(keyboard.keymap.bytes == realF99ProKeymap)
    #expect(keyboard.unknownFrames.isEmpty)
    // A refused SET never reached the keyboard: nothing to answer yet.
    #expect(try await keyboard.getFeature() == [])
}

@Test func simulatedMonitorYieldsTheCableEachTime() async throws {
    let keyboard = SimulatedCableKeyboard()
    let monitor = SimulatedDeviceMonitor(keyboard: keyboard)
    for _ in 0..<2 {
        var events = monitor.events().makeAsyncIterator()
        guard case .connected(let info, .cable(let transport))? = await events.next() else {
            Issue.record("no cable connected")
            return
        }
        #expect(info == DeviceInfo(kind: .cable, vendorID: 0x258A, productID: 0x010C, usagePage: 0xFF00, usage: 0x01,
                                   product: "Gaming Keyboard", registryID: info.registryID))
        #expect(DeviceMatching.isCableControl(info))
        #expect(transport as? SimulatedCableKeyboard === keyboard)
        #expect(info == SimulatedDeviceMonitor.cableInfo)
    }
}

/// After the connected event the stream stays open (no disconnection) until it is cancelled.
@Test func simulatedMonitorStaysOpenUntilCancelled() async throws {
    actor Flag {
        var value = false
        func set() { value = true }
    }
    let monitor = SimulatedDeviceMonitor()
    let finished = Flag()
    let task = Task {
        var count = 0
        for await _ in monitor.events() { count += 1 }
        await finished.set()
        return count
    }
    try await Task.sleep(for: .milliseconds(100))
    #expect(await finished.value == false)
    task.cancel()
    #expect(await task.value == 1)
    #expect(await finished.value)
}
