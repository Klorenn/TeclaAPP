import Foundation
import Testing
@testable import TeclaKit

@Test func alertsOncePerDischarge() {
    var p = BatteryAlertPolicy()
    #expect(p.evaluate(.init(percent: 25, isCharging: false)) == nil)
    #expect(p.evaluate(.init(percent: 20, isCharging: false)) == .low20)
    #expect(p.evaluate(.init(percent: 19, isCharging: false)) == nil)
    #expect(p.evaluate(.init(percent: 10, isCharging: false)) == .low10)
    #expect(p.evaluate(.init(percent: 9,  isCharging: false)) == nil)
    #expect(p.evaluate(.init(percent: 9,  isCharging: true))  == nil)   // rearma
    #expect(p.evaluate(.init(percent: 20, isCharging: false)) == .low20)
}

@Test func backupRoundTrip() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("tecla-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = BackupStore(root: root)
    #expect(store.latestDate() == nil)
    let id = Identity(code: ModelCode(bytes: [3, 0, 0, 0, 0x01, 0x58]), firmware: [0x01, 0x0A])
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let lighting = LightingSummary(effect: 3, effectName: "Espectro", brightness: 4, speed: 2)
    let blocks: [String: [UInt8]] = ["keymap-0": [1, 2, 3], "lighting": [9, 8]]
    let dir = try store.save(identity: id, model: .f99Pro, blocks: blocks, lighting: lighting, date: date)
    let fm = FileManager.default
    for name in ["manifest.json", "lighting.bin", "keymap-0.bin", "settings.json"] {
        #expect(fm.fileExists(atPath: dir.appendingPathComponent(name).path), "missing \(name)")
    }
    #expect(dir.lastPathComponent.hasSuffix("-f99Pro-receptor"))
    #expect(try Data(contentsOf: dir.appendingPathComponent("keymap-0.bin")) == Data([1, 2, 3]))
    let m = try #require(store.list().first)
    #expect(m.code == "03 00 00 00 01 58")
    #expect(m.channel == "receptor")
    #expect(m.model == "AULA F99 Pro")
    #expect(m.blocks == ["keymap-0", "lighting"])
    #expect(store.latestDate() == date)

    // Same second: no overwrite; unknown model; ordering; broken folder skipped.
    let dir2 = try store.save(identity: id, model: nil, blocks: [:], lighting: nil, date: date)
    #expect(dir2 != dir)
    #expect(dir2.lastPathComponent.contains("desconocido"))
    let dir3 = try store.save(identity: id, model: .f99Pro, blocks: [:], lighting: nil, date: date)
    #expect(dir3.lastPathComponent.hasSuffix("-f99Pro-receptor-2"))
    try fm.createDirectory(at: root.appendingPathComponent("basura"), withIntermediateDirectories: true)
    let newer = date.addingTimeInterval(60)
    _ = try store.save(identity: id, model: .f99Pro, blocks: [:], lighting: nil, date: newer)
    let all = try store.list()
    #expect(all.count == 4)
    #expect(all.first?.date == newer)
    #expect(store.latestDate() == newer)
}

@Test func statusTexts() {
    #expect(StatusFormatter.menuTitle(nil) == "—")
    #expect(StatusFormatter.menuTitle(.init(percent: 87, isCharging: false)) == "87 %")
    #expect(StatusFormatter.menuTitle(.init(percent: 87, isCharging: true)) == "87 % ⚡")
    #expect(StatusFormatter.detail(.connected(.f99Pro), battery: .init(percent: 87, isCharging: true))
            == "AULA F99 Pro · receptor 2.4G · 87 % · cargando")
    #expect(StatusFormatter.detail(.connected(.f99Pro), battery: nil) == "AULA F99 Pro · receptor 2.4G")
    #expect(StatusFormatter.detail(.unknownModel(ModelCode(bytes: [3,0,0,0,0,0x65])), battery: nil)
            == "Modelo desconocido (solo lectura) · código 03 00 00 00 00 65")
    #expect(StatusFormatter.detail(.keyboardAsleep, battery: nil) == "Teclado dormido o apagado")
    #expect(StatusFormatter.detail(.noPermission, battery: nil) == "Falta permiso de Monitorización de entrada")
    #expect(StatusFormatter.detail(.noReceiver, battery: nil) == "Sin receptor")
    #expect(StatusFormatter.detail(.connecting, battery: nil) == "Receptor conectado · buscando el teclado…")
    #expect(StatusFormatter.detail(.cable, battery: nil) == "Conectado por cable · funciones por cable pendientes")
}
