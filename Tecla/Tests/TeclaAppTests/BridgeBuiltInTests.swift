import Foundation
import Testing
@testable import TeclaApp
import TeclaKit

@MainActor
private struct Pair {
    let aula: BridgeRig
    let server: BridgeServer
    let device: SimulatedBlade
    let blade: BuiltInKeyboardModel
    let io = MemoryBridgeIO()
    let memory: BladeMemory

    init(rgb: Bool = true, both: Bool = true, denied: Bool = false) async throws {
        let m = try #require(BladeCatalog.model(productID: rgb ? 0x0253 : 0x0252))
        let simulated = SimulatedBlade(model: m)
        device = simulated
        aula = try BridgeRig(start: both)
        memory = BladeMemory(folder: aula.folder)
        blade = BuiltInKeyboardModel(events: {
            AsyncStream { continuation in
                continuation.yield(denied ? .unusable(m, .notPermitted, interfaces: []) : .found(m, simulated))
            }
        }, idle: NobodyTyping(), memory: memory, platform: .linux, openRazerLoaded: { true })
        server = BridgeServer(model: aula.model, prefs: aula.prefs, io: io,
                              config: BridgeConfig(demo: true, blade: blade, platform: .linux))
        blade.start()
        if both { try await aula.waitForKeyboard() }
        try await until("Blade") { denied ? blade.model != nil : blade.editable }
        await send("hello")
    }

    var state: JSONValue { BridgeState.build(server) }

    @discardableResult
    func send(_ cmd: String, _ args: String = "") async -> Bool {
        _ = await server.handle(.line(#"{"id":1,"cmd":"\#(cmd)"\#(args)}"#))
        return io.messages.last { $0.isReply(to: 1) }?["ok"] == .bool(true)
    }

    func finish() async {
        io.close()
        await server.run()
        aula.io.close()
    }
}

@MainActor
@Test func bladeOnlyHasNoBatteryAndNoMatrix() async throws {
    let p = try await Pair(rgb: false, both: false)
    let s = p.state
    #expect(s["keyboards"]?.arrayValue?.count == 1)
    #expect(s["connection"]?["kind"] == .string("builtIn"))
    #expect(s["keyboard"]?["hasBattery"] == .bool(false))
    #expect(s["battery"] == .null)
    #expect(s.draft?["perKey"] == .null)
    #expect(s["lighting"]?["maxBrightness"] == .int(100))
    #expect(s["lighting"]?["maxSpeed"] == .int(2))
    #expect(s["lighting"]?["notes"]?.arrayValue?.count == 2)
    #expect(s["diagnostics"]?.stringValue?.contains("v1.5") == true)
    #expect(await p.send("lighting.select", #","effect":7"#) == false)
    #expect(await p.send("lighting.set", #","brightness":101"#) == false)
    #expect(await p.send("lighting.set", #","speed":3"#) == false)
    #expect(await p.send("keyboard.select", #","keyboard":"aula""#) == false)
    await p.finish()
}

@MainActor
@Test func bladeSwitchDraftConfirmationAndSave() async throws {
    let p = try await Pair()
    let before = p.device.received
    #expect(p.state["keyboards"]?.arrayValue?.count == 2)
    #expect(p.state["connection"]?["kind"] == .string("cable"))
    #expect(await p.send("lighting.set", #","brightness":8"#))
    #expect(await p.send("keyboard.select", #","keyboard":"builtIn""#))
    #expect(AppPreferences(defaults: PreferencesFile(url: p.aula.folder.appendingPathComponent("prefs.json"))).prefersBuiltIn)
    #expect(await p.send("lighting.set", #","keyboard":"aula","brightness":3"#) == false)
    #expect(await p.send("lighting.save", #","keyboard":"aula""#) == false)
    #expect(p.state.draft?["perKey"]?.arrayValue?.count == 96)
    #expect(await p.send("backup.now") == false)
    #expect(await p.send("lighting.select", #","effect":7"#))
    #expect(await p.send("lighting.set", #","brightness":80"#))
    let key = try #require(p.blade.keys.first { $0.cells.count == 3 })
    #expect(await p.send("lighting.paint", ##","keys":[\##(key.id)],"color":"#ff0000""##))
    #expect(await p.send("lighting.save"))
    #expect(p.state["confirm"]?.objectValue != nil)
    #expect(await p.send("keyboard.select", #","keyboard":"aula""#) == false)
    #expect(await p.send("confirm.cancel"))
    #expect(p.device.received == before)
    p.device.brightnessMask = 0
    #expect(await p.send("lighting.save"))
    #expect(await p.send("confirm.accept"))
    #expect(await p.send("keyboard.select", #","keyboard":"aula""#) == false)
    try await until("save") { !p.blade.busy }
    #expect(p.blade.result?.isError == false)
    #expect(p.blade.draft?.brightness == 0)
    for i in key.cells { #expect(p.device.rows[i / 16][i % 16].r == 255) }
    let saved = try #require(p.memory.load(productID: 0x0253))
    #expect(saved == p.blade.draft)
    #expect(await p.send("keyboard.select", #","keyboard":"aula""#))
    #expect(p.state.draft?["brightness"] == .int(8))
    #expect(p.aula.keyboard.receivedCommands.allSatisfy { $0 >= 0x80 })
    #expect(await p.send("keyboard.select", #","keyboard":"builtIn""#))
    p.device.statuses = [3]
    #expect(await p.send("lighting.select", #","effect":1"#))
    #expect(await p.send("lighting.save"))
    #expect(p.state["confirm"] == .null)
    await p.finish()
    #expect(p.blade.result?.isError == true)
    #expect(p.memory.load(productID: 0x0253) == saved)
}

@MainActor
@Test func bladeAccessFailureKeepsAulaAvailable() async throws {
    let p = try await Pair(denied: true)
    #expect(p.state["connection"]?["kind"] == .string("cable"))
    #expect(await p.send("keyboard.select", #","keyboard":"builtIn""#))
    #expect(p.state["connection"]?["kind"] == .string("noPermission"))
    #expect(p.state["connection"]?["help"]?["command"] == .string(LinuxUdevRule.installCommand))
    #expect(p.state["lighting"]?["available"] == .bool(false))
    #expect(await p.send("lighting.save") == false)
    #expect(p.device.received.isEmpty)
    await p.finish()
}

@MainActor
@Test func bladeDemoFactoryUsesOnlySimulatedDevices() async throws {
    let folder = try temporaryBridgeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(BridgeMain.builtIn(mode: "1", temporaryFolder: folder, demoIdle: NobodyTyping()) == nil)
    for mode in ["blade", "blade-rgb", "ambos"] {
        let blade = try #require(BridgeMain.builtIn(mode: mode, temporaryFolder: folder, demoIdle: NobodyTyping()))
        blade.start()
        try await until(mode) { blade.editable }
        #expect(blade.model?.perKey == (mode != "blade"))
        #expect(blade.code == (mode == "blade" ? "1532:0252" : "1532:0253"))
        await blade.waitToQuit()
    }
    #if os(macOS)
    #expect(BridgeMain.builtIn(mode: "", temporaryFolder: nil, demoIdle: NobodyTyping()) == nil)
    #endif
}

@MainActor
@Test func bladeMemoryRejectsCorruptionAndUnsupportedEffects() throws {
    let folder = try temporaryBridgeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let memory = BladeMemory(folder: folder)
    let file = folder.appendingPathComponent("integrado-0252.json")
    try memory.save(BladeLighting(effect: .custom), productID: 0x0252)
    #expect(memory.load(productID: 0x0252) == nil)
    try memory.save(BladeLighting(perKey: []), productID: 0x0252)
    #expect(memory.load(productID: 0x0252) == nil)
    try Data("bad".utf8).write(to: file)
    #expect(memory.load(productID: 0x0252) == nil)
    #expect(try Data(contentsOf: file) == Data("bad".utf8))
}
