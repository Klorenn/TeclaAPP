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
    #expect(StatusFormatter.menuTitle(.init(percent: 87, isCharging: true)) == "87 %")
    #expect(StatusFormatter.detail(.connected(.f99Pro), battery: .init(percent: 87, isCharging: true))
            == "AULA F99 Pro · receptor 2.4G · 87 % · cargando")
    #expect(StatusFormatter.detail(.connected(.f99Pro), battery: nil) == "AULA F99 Pro · receptor 2.4G")
    #expect(StatusFormatter.detail(.unknownModel(ModelCode(bytes: [3,0,0,0,0,0x65])), battery: nil)
            == "Modelo desconocido (solo lectura) · código 03 00 00 00 00 65")
    #expect(StatusFormatter.detail(.keyboardAsleep, battery: nil) == "Teclado dormido o apagado")
    #expect(StatusFormatter.detail(.noPermission, battery: nil) == "Falta permiso de Monitorización de entrada")
    #expect(StatusFormatter.detail(.noReceiver, battery: nil) == "Sin receptor")
    #expect(StatusFormatter.detail(.connecting, battery: nil) == "Receptor conectado · buscando el teclado…")
    #expect(StatusFormatter.detail(.cable(nil), battery: nil) == "Conectado por cable")
    #expect(StatusFormatter.detail(.cable(.f99Pro), battery: nil) == "Conectado por cable · AULA F99 Pro")
    #expect(StatusFormatter.detail(.cable(.f99Pro), battery: .init(percent: 88, isCharging: true))
            == "Conectado por cable · AULA F99 Pro · 88 % · cargando")
    #expect(StatusFormatter.detail(.cable(nil), battery: .init(percent: 40, isCharging: false))
            == "Conectado por cable · 40 %")
}

@Test func cableBackupsAreMarkedAndNeverOverwritten() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("tecla-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = BackupStore(root: root)
    let id = Identity(code: ModelCode(bytes: [3, 0, 0, 0, 0x01, 0x58]), firmware: [])
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let blocks: [String: [UInt8]] = ["lighting": [1, 2], "palette": [3]]
    let first = try store.save(identity: id, model: .f99Pro, blocks: blocks, lighting: nil, date: date, channel: .cable)
    let second = try store.save(identity: id, model: .f99Pro, blocks: ["lighting": [9]], lighting: nil, date: date,
                                channel: .cable)
    #expect(first.lastPathComponent.hasSuffix("-f99Pro-cable"))
    #expect(second.lastPathComponent.hasSuffix("-f99Pro-cable-2"))
    #expect(try Data(contentsOf: first.appendingPathComponent("lighting.bin")) == Data([1, 2]))
    #expect(try Data(contentsOf: first.appendingPathComponent("palette.bin")) == Data([3]))
    #expect(try store.list().allSatisfy { $0.channel == "cable" })
    #expect(try store.list().first { $0.blocks == ["lighting", "palette"] } != nil)
}

/// «Teclado cargado»: once per charge, when a full reading follows a charging one that was not
/// full; again only after the charge stops and a new one starts. Each keyboard on its own.
@Test func chargeCompleteFiresOncePerCharge() {
    var policy = ChargeCompletePolicy()
    let charging = BatteryStatus(percent: 88, isCharging: true)
    let fullFlag = BatteryStatus(percent: 100, isCharging: true, isFull: true)
    let readings: [(BatteryStatus, String, Bool)] = [
        (fullFlag, "a", false),                                         // full with no charge seen
        (charging, "a", false),
        (fullFlag, "a", true),
        (fullFlag, "a", false),                                         // still full
        (BatteryStatus(percent: 100, isCharging: true), "a", false),
        // Unplugged, then a new charge: fires again; 100 % while charging counts as full.
        (BatteryStatus(percent: 99, isCharging: false), "a", false),
        (BatteryStatus(percent: 95, isCharging: true), "a", false),
        (BatteryStatus(percent: 100, isCharging: true), "a", true),
        // Charging stops before full: nothing later.
        (BatteryStatus(percent: 90, isCharging: true), "a", false),
        (BatteryStatus(percent: 91, isCharging: false), "a", false),
        (BatteryStatus(percent: 100, isCharging: false, isFull: true), "a", false),
        // Another keyboard keeps its own state.
        (charging, "b", false),
        (fullFlag, "b", true),
    ]
    let fired = readings.map { policy.evaluate($0.0, keyboard: $0.1) }
    #expect(fired == readings.map(\.2))
}

/// The live case: 88 % charging on the cable, the cable dropped, and the first reading after the
/// reconnect is 100 % full (`64 01`, full and not charging): one notification.
@Test func chargeCompleteAfterACableReconnect() throws {
    var policy = ChargeCompletePolicy()
    let charging = try #require(BatteryStatus.fromCable([88, 0x10]))
    let full = try #require(BatteryStatus.fromCable([100, 0x01]))
    // The cable drops between the two: no reading.
    let fired = [charging, full, full].map { policy.evaluate($0, keyboard: "03 00 00 00 01 58") }
    #expect(fired == [false, true, false])
    #expect(ChargeCompletePolicy.title == "Teclado cargado")
    #expect(ChargeCompletePolicy.body(model: .f99Pro) == "El AULA F99 Pro ya tiene la batería llena")
    #expect(ChargeCompletePolicy.body(model: nil) == "El teclado ya tiene la batería llena")
}

/// M10: the automatic receiver backup goes by the newest receiver backup only; a save by cable
/// (with its own backup) does not put it off.
@Test func latestDateByChannel() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("tecla-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = BackupStore(root: root)
    let id = Identity(code: ModelCode(bytes: [3, 0, 0, 0, 0x01, 0x58]), firmware: [])
    let older = Date(timeIntervalSince1970: 1_800_000_000)
    let newer = older.addingTimeInterval(86_400)
    #expect(store.latestDate(channel: .receiver) == nil)
    _ = try store.save(identity: id, model: .f99Pro, blocks: [:], lighting: nil, date: older, channel: .receiver)
    _ = try store.save(identity: id, model: .f99Pro, blocks: [:], lighting: nil, date: newer, channel: .cable)
    #expect(store.latestDate() == newer)
    #expect(store.latestDate(channel: .receiver) == older)
    #expect(store.latestDate(channel: .cable) == newer)
}

/// The backups made before each save over the receiver (lighting only) do not put off the
/// automatic receiver backup either: it goes by the newest full one.
@Test func latestFullReceiverBackup() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("tecla-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = BackupStore(root: root)
    let id = Identity(code: ModelCode(bytes: [3, 0, 0, 0, 0x01, 0x58]), firmware: [])
    let older = Date(timeIntervalSince1970: 1_800_000_000)
    let newer = older.addingTimeInterval(86_400)
    let full: Set<String> = ["keymap-0", "macros"]
    #expect(store.latestDate(channel: .receiver, holding: full) == nil)
    _ = try store.save(identity: id, model: .f99Pro, blocks: ["keymap-0": [1], "macros": [2], "lighting": [3]],
                       lighting: nil, date: older, channel: .receiver)
    _ = try store.save(identity: id, model: .f99Pro, blocks: ["lighting": [3], "palettes": [4]],
                       lighting: nil, date: newer, channel: .receiver)
    #expect(store.latestDate(channel: .receiver) == newer)
    #expect(store.latestDate(channel: .receiver, holding: full) == older)
    #expect(store.latestDate(channel: .cable, holding: []) == nil)
}

/// M8: once Input Monitoring is granted, what failed for lack of it is opened again by watching
/// the devices anew, but only while nothing is open (a new watch closes what the old one opened).
@Test func permissionRecheckWatchesAgain() {
    #expect(PermissionRecheck.shouldWatchAgain(granted: true, failedForPermission: true, anyOpen: false))
    #expect(!PermissionRecheck.shouldWatchAgain(granted: false, failedForPermission: true, anyOpen: false))
    #expect(!PermissionRecheck.shouldWatchAgain(granted: true, failedForPermission: false, anyOpen: false))
    #expect(!PermissionRecheck.shouldWatchAgain(granted: true, failedForPermission: true, anyOpen: true))
}

/// M7, round 2: a copy defers only to one launched before it (the lower process id when the
/// times tie or are unknown), so of two launched together exactly one quits; none outside a
/// bundle.
@Test func singleInstanceDefersOnlyToAnEarlierCopy() {
    typealias Copy = SingleInstance.Copy
    let id = "local.tecla.Tecla"
    let t = Date(timeIntervalSince1970: 1_800_000_000)
    let me = Copy(pid: 10, launched: t)
    let earlier = Copy(pid: 20, launched: t.addingTimeInterval(-5))
    let later = Copy(pid: 5, launched: t.addingTimeInterval(1))
    #expect(SingleInstance.copyToDeferTo(bundleID: id, own: me, running: [me]) == nil)
    #expect(SingleInstance.copyToDeferTo(bundleID: id, own: me, running: [me, earlier]) == 20)
    #expect(SingleInstance.copyToDeferTo(bundleID: id, own: me, running: [me, later]) == nil)
    #expect(SingleInstance.copyToDeferTo(bundleID: id, own: later, running: [me, later]) == 10)
    // The earliest of several.
    let first = Copy(pid: 30, launched: t.addingTimeInterval(-60))
    #expect(SingleInstance.copyToDeferTo(bundleID: id, own: me, running: [later, earlier, first, me]) == 30)
    // Launched at the same moment: the lower process id stays, the other quits.
    let twin = Copy(pid: 7, launched: t)
    #expect(SingleInstance.copyToDeferTo(bundleID: id, own: me, running: [me, twin]) == 7)
    #expect(SingleInstance.copyToDeferTo(bundleID: id, own: twin, running: [me, twin]) == nil)
    // Times unknown: by process id too.
    let unknownA = Copy(pid: 4, launched: nil), unknownB = Copy(pid: 9, launched: nil)
    #expect(SingleInstance.copyToDeferTo(bundleID: id, own: unknownB, running: [unknownA, unknownB]) == 4)
    #expect(SingleInstance.copyToDeferTo(bundleID: id, own: unknownA, running: [unknownA, unknownB]) == nil)
    #expect(SingleInstance.copyToDeferTo(bundleID: nil, own: me, running: [earlier, me]) == nil)
}

/// Round 2, MINOR 2: a dip below 100 % while still charging does not notify again; only a
/// reading that is not charging (and not full) re-arms it.
@Test func chargeCompleteIgnoresADipWhileCharging() {
    var policy = ChargeCompletePolicy()
    let fired = [98, 100, 99, 100].map { policy.evaluate(BatteryStatus(percent: $0, isCharging: true), keyboard: "a") }
    #expect(fired == [false, true, false, false])
    let again = [BatteryStatus(percent: 99, isCharging: false), BatteryStatus(percent: 99, isCharging: true),
                 BatteryStatus(percent: 100, isCharging: true)].map { policy.evaluate($0, keyboard: "a") }
    #expect(again == [false, false, true])
}
