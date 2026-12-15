import Foundation
import Testing
@testable import TeclaApp
import TeclaKit

// «Iluminación» through the bridge, against the simulated F99 Pro: the draft, the question, the
// save through the Mac's own path and the reread.

/// The commands the keyboard has been sent since `count` of them, writes only.
private func writes(_ keyboard: SimulatedCableKeyboard, after count: Int = 0) -> [UInt8] {
    keyboard.receivedCommands.dropFirst(count).filter { $0 < 0x80 }
}

@MainActor
private func ready() async throws -> BridgeRig {
    let rig = try BridgeRig()
    try await rig.waitForKeyboard()
    try await rig.request(#"{"id":1,"cmd":"hello"}"#, id: 1)
    return rig
}

@MainActor
@Test func selectSetAndPaintChangeTheDraft() async throws {
    let rig = try await ready()
    let draft0 = try #require(rig.lastState?.draft)
    #expect(draft0["effect"] == .int(1) && draft0["changed"] == .bool(false))
    #expect(draft0["brightness"] == .int(5) && draft0["speed"] == .int(3))

    var out = try await rig.request(#"{"id":2,"cmd":"lighting.select","effect":11}"#, id: 2)
    #expect(out.map(\.type) == ["reply", "state"])
    #expect(out[1]["state"]?.draft?["effect"] == .int(11))
    #expect(out[1]["state"]?.draft?["changed"] == .bool(true))
    #expect(out[1]["state"]?["lighting"]?["save"]?["enabled"] == .bool(true))

    out = try await rig.request(##"{"id":3,"cmd":"lighting.set","brightness":7,"speed":1,"color":"#00FF88"}"##, id: 3)
    let set = try #require(out[1]["state"]?.draft)
    #expect(set["brightness"] == .int(7) && set["speed"] == .int(1) && set["color"] == .string("#00ff88"))
    #expect(set["multicolor"] == .bool(false))

    // Back to what the keyboard holds.
    out = try await rig.request(#"{"id":4,"cmd":"lighting.revert"}"#, id: 4)
    #expect(out[1]["state"]?.draft == draft0)

    // «Personalizado»: painting changes the per-key colours of the keys named, and only those.
    out = try await rig.request(#"{"id":5,"cmd":"lighting.select","effect":277}"#, id: 5)
    #expect(out[1]["state"]?.draft?["custom"] == .bool(true))
    #expect(out[1]["state"]?.draft?["perKeyEditable"] == .bool(true))
    let keys = try #require(rig.lastState?["keyboard"]?["layout"]?["keys"]?.arrayValue)
    let esc = try #require(keys.first { $0["label"] == .string("Esc") })
    let escIndex = try #require(esc["index"]?.intValue)
    let before = try #require(rig.lastState?.draft?["perKey"]?.arrayValue)
    out = try await rig.request(##"{"id":6,"cmd":"lighting.paint","keys":[\##(esc["id"]!.intValue!)],"color":"#ff0000"}"##, id: 6)
    let after = try #require(out[1]["state"]?.draft?["perKey"]?.arrayValue)
    #expect(after[escIndex] == .string("#ff0000"))
    #expect(after.enumerated().filter { $0.element != before[$0.offset] }.map(\.offset) == [escIndex])
    // Black turns it off.
    out = try await rig.request(##"{"id":7,"cmd":"lighting.paint","keys":[\##(esc["id"]!.intValue!)],"color":"#000000"}"##, id: 7)
    #expect(out[1]["state"]?.draft?["perKey"]?.arrayValue?[escIndex] == .string("#000000"))
    #expect(writes(rig.keyboard).isEmpty)
}

/// A paint naming one key outside the layout paints nothing at all.
@MainActor
@Test func paintWithAnUnknownKeyIsRefusedWhole() async throws {
    let rig = try await ready()
    try await rig.request(#"{"id":2,"cmd":"lighting.select","effect":277}"#, id: 2)
    let before = rig.lastState?.draft
    let count = rig.lastState?["keyboard"]?["layout"]?["keys"]?.arrayValue?.count ?? 0
    let out = try await rig.request(##"{"id":3,"cmd":"lighting.paint","keys":[0,1,2,\##(count)],"color":"#00ff00"}"##, id: 3)
    #expect(out.first?["ok"] == .bool(false))
    try await rig.request(#"{"id":4,"cmd":"recheck"}"#, id: 4)
    #expect(rig.lastState?.draft == before)
}

@MainActor
@Test func saveAsksFirstAndSendsNothingUntilAccepted() async throws {
    let rig = try await ready()
    let sent = rig.keyboard.receivedCommands.count
    // Nothing changed: nothing to save, no question.
    let nothing = try await rig.request(#"{"id":9,"cmd":"lighting.save"}"#, id: 9)
    #expect(nothing.first?["ok"] == .bool(false) && nothing.count == 1)
    #expect(nothing.first?["error"] == .string("Sin cambios"))
    try await rig.request(#"{"id":2,"cmd":"lighting.select","effect":2}"#, id: 2)
    let out = try await rig.request(#"{"id":3,"cmd":"lighting.save"}"#, id: 3)
    #expect(out.first?["ok"] == .bool(true))
    let confirm = try #require(out[1]["state"]?["confirm"])
    #expect(confirm["title"] == .string("¿Guardar en el teclado?"))
    #expect(confirm["accept"] == .string("Guardar") && confirm["cancel"] == .string("Cancelar"))
    #expect(confirm["message"]?.stringValue?.contains("Antes se hace una copia de lo que tiene ahora.") == true)
    #expect(out[1]["state"]?["lighting"]?["save"]?["enabled"] == .bool(false))
    try await Task.sleep(for: .milliseconds(300))
    #expect(writes(rig.keyboard, after: sent).isEmpty)

    // Cancelled: nothing, and the question is gone.
    let cancelled = try await rig.request(#"{"id":4,"cmd":"confirm.cancel"}"#, id: 4)
    #expect(cancelled[1]["state"]?["confirm"] == .null)
    try await Task.sleep(for: .milliseconds(300))
    #expect(writes(rig.keyboard, after: sent).isEmpty)
    #expect(rig.lastState?.draft?["changed"] == .bool(true))
    #expect(!rig.model.saves.isRunning)
    #expect(try BackupStore(root: rig.model.backupRoot).list().isEmpty)
}

/// Read, change, save, reread: what the keyboard holds afterwards is what was saved, a backup of
/// what it had was made first, and the draft starts again from the keyboard.
@MainActor
@Test func lightingSaveRoundTrip() async throws {
    let rig = try await ready()
    try await rig.request(#"{"id":2,"cmd":"lighting.select","effect":2}"#, id: 2)
    try await rig.request(##"{"id":3,"cmd":"lighting.set","brightness":8,"speed":1,"color":"#00ff00"}"##, id: 3)
    try await rig.request(#"{"id":4,"cmd":"lighting.save"}"#, id: 4)
    let accepted = try await rig.request(#"{"id":5,"cmd":"confirm.accept"}"#, id: 5)
    #expect(accepted[1]["state"]?["confirm"] == .null)
    try await until("the save's result") { rig.lastState?["lighting"]?["save"]?["result"] != .null }
    let state = try #require(rig.lastState)
    #expect(state["lighting"]?["save"]?["result"]?["error"] == .bool(false), "\(String(describing: state["lighting"]?["save"]))")
    #expect(state["lighting"]?["save"]?["result"]?["text"] == .string("Guardado y comprobado"))
    #expect(state.draft?["changed"] == .bool(false))
    #expect(state.draft?["effect"] == .int(2))
    #expect(state.draft?["brightness"] == .int(8) && state.draft?["speed"] == .int(1))
    #expect(state.draft?["color"] == .string("#00ff00"))
    // The keyboard holds it, and the model's reread says the same.
    let held = try #require(rig.keyboard.lighting)
    #expect(held.effect == 2 && held.brightness == 8 && held.speed == 1)
    #expect(held.color == KeyColor(r: 0, g: 0xFF, b: 0))
    #expect(rig.model.cableLighting == held)
    // The backup was made before the write and is listed.
    let backups = try BackupStore(root: rig.model.backupRoot).list()
    #expect(backups.count == 1)
    #expect(state["backups"]?["items"]?.arrayValue?.count == 1)
    let blocks = try BackupStore(root: rig.model.backupRoot).blocks(of: backups[0])
    #expect(LightingSettings.parse(blocks["lighting"] ?? [])?.mode == 1)  // what it had before

    // The second save of the run does not ask again.
    try await rig.request(#"{"id":6,"cmd":"lighting.set","brightness":3}"#, id: 6)
    let second = try await rig.request(#"{"id":7,"cmd":"lighting.save"}"#, id: 7)
    #expect(second[1]["state"]?["confirm"] == .null)
    try await until("the second save") { rig.keyboard.lighting?.brightness == 3 && !rig.model.saves.isRunning }
    try await until("the draft back from the keyboard") { rig.lastState?.draft?["changed"] == .bool(false) }
    #expect(rig.keyboard.unknownFrames.isEmpty)
}

@MainActor
@Test func perKeySaveRoundTrip() async throws {
    let rig = try await ready()
    try await rig.request(#"{"id":2,"cmd":"lighting.select","effect":277}"#, id: 2)
    let keys = try #require(rig.lastState?["keyboard"]?["layout"]?["keys"]?.arrayValue)
    let lit = keys.filter { $0["index"] != .null }.prefix(5)
    let ids = lit.compactMap { $0["id"]?.intValue }
    let indices = lit.compactMap { $0["index"]?.intValue }
    try await rig.request(##"{"id":3,"cmd":"lighting.paint","keys":\##(ids),"color":"#123456"}"##, id: 3)
    #expect(rig.lastState?.draft?["changed"] == .bool(true))
    let painted = try #require(rig.lastState?.draft?["perKey"]?.arrayValue)
    try await rig.request(#"{"id":4,"cmd":"lighting.save"}"#, id: 4)
    #expect(rig.lastState?["confirm"]?["message"]?.stringValue?.contains("«Personalizado»") == true)
    try await rig.request(#"{"id":5,"cmd":"confirm.accept"}"#, id: 5)
    try await until("the save's result") { rig.lastState?["lighting"]?["save"]?["result"] != .null }
    let state = try #require(rig.lastState)
    #expect(state["lighting"]?["save"]?["result"]?["error"] == .bool(false))
    #expect(state.draft?["changed"] == .bool(false))
    #expect(state.draft?["perKey"]?.arrayValue == painted)
    for index in indices { #expect(rig.keyboard.perKeyColors[index] == KeyColor(r: 0x12, g: 0x34, b: 0x56)) }
    #expect(rig.keyboard.lightingSettings?.mode == 277)
    #expect(rig.model.cablePerKey == rig.keyboard.perKeyColors)
    #expect(try BackupStore(root: rig.model.backupRoot).list().count == 1)
}
