#if canImport(SwiftUI)  // Views and their snapshots: the Mac's interface only.
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import TeclaApp
import TeclaKit

/// Renders the «Iluminación» pane with fake data into `docs/capturas/`, so the window can be
/// shown without launching the app. Off by default: `TECLA_CAPTURAS=1 swift test --filter Captures`.
/// In English unless `TECLA_CAPTURAS_IDIOMA` names another `AppLanguage` (`es`, `pt-BR`,
/// `zh-Hans`, `ja`). The welcome, in every language, goes to `TECLA_CAPTURAS_BIENVENIDA` (else
/// a temporary folder): it is for checking, not for the docs. Nothing here creates an `AppModel`
/// or touches HID.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TECLA_CAPTURAS"] == "1"))
struct Captures {
    private static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("docs/capturas", isDirectory: true)

    private static let language = ProcessInfo.processInfo.environment["TECLA_CAPTURAS_IDIOMA"]
        .flatMap(AppLanguage.init(rawValue:)) ?? .en

    private static let welcomeFolder = ProcessInfo.processInfo.environment["TECLA_CAPTURAS_BIENVENIDA"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.temporaryDirectory.appendingPathComponent("tecla-bienvenida", isDirectory: true)

    @Test func lightingPane() throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        for physical in PhysicalLayout.allCases {
            for (appearance, suffix) in [(NSAppearance.Name.aqua, ""), (.darkAqua, "-oscuro")] {
                let png = try render(LightingCapture(physical: physical), size: CGSize(width: 860, height: 1060),
                                     appearance: appearance)
                try png.write(to: Self.folder.appendingPathComponent("iluminacion-\(physical.rawValue)\(suffix).png"))
            }
        }
        // By cable, after a save: «Aplicar» available and its result beside it.
        for (appearance, suffix) in [(NSAppearance.Name.aqua, ""), (.darkAqua, "-oscuro")] {
            let png = try render(LightingCapture(physical: .ansi, cable: true), size: CGSize(width: 860, height: 1060),
                                 appearance: appearance)
            try png.write(to: Self.folder.appendingPathComponent("iluminacion-cable\(suffix).png"))
        }
    }

    /// «Personalizado» by cable with the real keymap and per-key colours of the user's F99 Pro
    /// (docs/datos-reales): A W S D and the arrows in blue.
    @Test func customPane() throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let png = try render(CustomCapture(), size: CGSize(width: 860, height: 1060), appearance: .aqua)
        try png.write(to: Self.folder.appendingPathComponent("personalizado.png"))
    }

    /// «Teclas» by cable with the real layer 0 of the user's F99 Pro (docs/datos-reales): Caps
    /// Lock changed to Control, not applied yet, and selected. To `TECLA_CAPTURAS_TECLAS` when
    /// set (to check other languages without touching the docs), else `docs/capturas/teclas.png`.
    @Test func keysPane() throws {
        _ = NSApplication.shared
        let file = ProcessInfo.processInfo.environment["TECLA_CAPTURAS_TECLAS"].map { URL(fileURLWithPath: $0) }
            ?? Self.folder.appendingPathComponent("teclas.png")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let png = try render(KeysCapture(), size: CGSize(width: 860, height: 950), appearance: .aqua)
        try png.write(to: file)
    }

    /// «Macros» by cable: one macro «M1» (⌘C then ⌘V) selected. To `TECLA_CAPTURAS_MACROS` when
    /// set, else `docs/capturas/macros.png`.
    @Test func macrosPane() throws {
        _ = NSApplication.shared
        let file = ProcessInfo.processInfo.environment["TECLA_CAPTURAS_MACROS"].map { URL(fileURLWithPath: $0) }
            ?? Self.folder.appendingPathComponent("macros.png")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let png = try render(MacrosCapture(), size: CGSize(width: 860, height: 760), appearance: .aqua)
        try png.write(to: file)
    }

    /// The «Restaurar copia» sheet for a cable backup with keys and macros, by cable; for
    /// checking only: to `TECLA_CAPTURAS_RESTAURAR` when set, else a temporary file.
    @Test func restoreSheet() throws {
        _ = NSApplication.shared
        let file = ProcessInfo.processInfo.environment["TECLA_CAPTURAS_RESTAURAR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("tecla-restaurar.png")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let png = try render(RestoreCapture(), size: CGSize(width: 460, height: 400), appearance: .aqua)
        try png.write(to: file)
    }

    /// The settings header's battery: gauge, percent and estimate line, light mode, one fixed
    /// frame of the charging shine.
    @Test func batteryBadge() throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let size = CGSize(width: 240, height: 84)
        let charging = try render(BatteryCapture(battery: BatteryStatus(percent: 88, isCharging: true),
                                                 estimate: .chargingUntil(Date().addingTimeInterval(72 * 60 + 30))),
                                  size: size, appearance: .aqua)
        try charging.write(to: Self.folder.appendingPathComponent("bateria-cargando.png"))
        let discharging = try render(BatteryCapture(battery: BatteryStatus(percent: 87, isCharging: false),
                                                    estimate: .timeLeftApprox(46 * 3600)),
                                     size: size, appearance: .aqua)
        try discharging.write(to: Self.folder.appendingPathComponent("bateria-descargando.png"))
    }

    /// The real logo, from `Resources/`: an unbundled test run has only a generic icon.
    private static let logo = NSImage(contentsOf: URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/AppIcon-1024.png"))

    /// The first run's window in each language, light, at the size its content asks for (the
    /// window is `.contentSize`): nothing may be cut off, the longest language included.
    @Test func welcome() throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: Self.welcomeFolder, withIntermediateDirectories: true)
        for language in AppLanguage.allCases {
            // Unanswered, so it shows `language`; closing it changes nothing outside.
            let suite = "local.tecla.captures.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let prefs = AppPreferences(defaults: defaults, setCurrent: { _ in })
            let (png, size) = try renderFitting(
                WelcomeView(prefs: prefs, logo: Self.logo).background(Color(nsColor: .windowBackgroundColor)),
                appearance: .aqua, language: language)
            #expect(size.width == 520 && size.height > 400, "\(language): \(size)")
            try png.write(to: Self.welcomeFolder.appendingPathComponent("bienvenida-\(language.rawValue).png"))
        }
        print("Bienvenida: \(Self.welcomeFolder.path)")
    }

    /// In `Self.language`, for this task only (`Localization.withLanguage`): the tests running
    /// beside it keep Spanish.
    private func render(_ view: some View, size: CGSize, appearance: NSAppearance.Name) throws -> Data {
        try Localization.withLanguage(Self.language) {
            try snapshot(NSHostingView(rootView: view.frame(width: size.width, height: size.height)), size: size,
                         appearance: appearance)
        }
    }

    /// At the size `view` asks for, in `language` for this task only; returns that size too.
    private func renderFitting(_ view: some View, appearance: NSAppearance.Name,
                               language: AppLanguage) throws -> (Data, CGSize) {
        try Localization.withLanguage(language) {
            let host = NSHostingView(rootView: view)
            let size = host.fittingSize
            return (try snapshot(host, size: size, appearance: appearance), size)
        }
    }

    private func snapshot(_ host: NSView, size: CGSize, appearance: NSAppearance.Name) throws -> Data {
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))  // let SwiftUI settle
        // 2× (Retina), whatever screen the offscreen window would belong to.
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}

/// Header plus «Iluminación» with an AULA F99 Pro on «Ondas al pulsar», brightness 7; by
/// receiver («Aplicar» off), or by cable just after «Guardado y comprobado».
private struct LightingCapture: View {
    let physical: PhysicalLayout
    var cable = false
    @State private var preview = PreviewController { nil }

    var body: some View {
        VStack(spacing: 0) {
            StatusHeader(state: cable ? .cable(.f99Pro) : .connected(.f99Pro),
                         battery: BatteryStatus(percent: cable ? 88 : 87, isCharging: cable), message: nil,
                         estimate: cable ? .chargingUntil(Date().addingTimeInterval(72 * 60 + 30))
                                         : .timeLeftApprox(46 * 3600))
            Divider()
            LightingView(keys: KeyboardLayout.keys(for: .f99Pro, physical: physical), keyboard: .f99Pro,
                         saved: LightingSummary(effect: 7, effectName: "Ondas al pulsar", brightness: 7, speed: 2),
                         canPreview: !cable, preview: preview,
                         save: KeyboardSave(availability: .ready, result: cable ? tr("Guardado y comprobado") : nil))
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Header plus «Iluminación» on «Personalizado» by cable, ISO drawing, with the keymap and the
/// per-key colours read from the keyboard; «Aplicar» available.
private struct CustomCapture: View {
    @State private var preview = PreviewController { nil }

    var body: some View {
        let physical = PhysicalLayout.iso
        VStack(spacing: 0) {
            StatusHeader(state: .cable(.f99Pro), battery: BatteryStatus(percent: 88, isCharging: true), message: nil,
                         estimate: .chargingUntil(Date().addingTimeInterval(72 * 60 + 30)))
            Divider()
            LightingView(keys: KeyboardLayout.keys(for: .f99Pro, physical: physical), keyboard: .f99Pro,
                         saved: LightingSummary(effect: 277, effectName: "Personalizado", brightness: 0, speed: 0),
                         savedPerKey: PerKeyColors.parse(realData("f99pro-receptor-perkey.bin")),
                         keyMap: KeyIndexMap.parse(realData("f99pro-receptor-keymap0.bin"), physical: physical),
                         canPreview: false, preview: preview,
                         save: KeyboardSave(availability: .ready, perKeyAvailability: .ready))
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Header plus «Teclas» by cable, ANSI drawing, reference and keyboard both the real layer 0;
/// Caps Lock (index 3) set to Control in the draft and selected; «Aplicar» available.
private struct KeysCapture: View {
    var body: some View {
        let physical = PhysicalLayout.ansi
        let block = KeymapBlock(realData("f99pro-receptor-keymap0.bin"))
        var draft = block.map { KeymapDraft(base: $0, reference: $0, selection: 3) }
        draft?.assign(.modifier(bits: 0x01), to: 3)
        return VStack(spacing: 0) {
            StatusHeader(state: .cable(.f99Pro), battery: BatteryStatus(percent: 88, isCharging: true), message: nil,
                         estimate: .chargingUntil(Date().addingTimeInterval(72 * 60 + 30)))
            Divider()
            KeysView(keys: KeyboardLayout.keys(for: .f99Pro, physical: physical), keyboard: .f99Pro, block: block,
                     reference: block,
                     keyMap: KeyIndexMap.parse(realData("f99pro-receptor-keymap0.bin"), physical: physical),
                     save: KeymapSave(availability: .ready), draft: draft)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// The macro «M1» of the captures: ⌘C, then ⌘V.
private let captureMacro: MacroPage? = {
    func step(_ kind: MacroEvent.Kind, _ down: Bool, _ code: UInt8, _ delay: UInt32) -> MacroEvent {
        MacroEvent(kind: kind, down: down, code: code, delay: delay)
    }
    let events = [step(.modifier, true, 0xE3, 20), step(.key, true, 0x06, 30), step(.key, false, 0x06, 20),
                  step(.modifier, false, 0xE3, 200), step(.modifier, true, 0xE3, 20), step(.key, true, 0x19, 30),
                  step(.key, false, 0x19, 20), step(.modifier, false, 0xE3, 10)]
    return try? MacroPage(macros: [try Macro(name: "M1", events: events)])
}()

/// Header plus «Macros» by cable with `captureMacro` on the keyboard and selected.
private struct MacrosCapture: View {
    var body: some View {
        VStack(spacing: 0) {
            StatusHeader(state: .cable(.f99Pro), battery: BatteryStatus(percent: 88, isCharging: true), message: nil,
                         estimate: .chargingUntil(Date().addingTimeInterval(72 * 60 + 30)))
            Divider()
            MacrosView(state: captureMacro.map(MacroPageState.page) ?? .unknown,
                       keymap: KeymapBlock(realData("f99pro-receptor-keymap0.bin")), physical: .ansi,
                       save: MacroSave(availability: .ready))
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// «Restaurar copia» for a cable backup whose layer 0 has Caps Lock as Control, with `captureMacro`.
private struct RestoreCapture: View {
    var body: some View {
        let real = realData("f99pro-receptor-keymap0.bin")
        var backup = real
        backup.replaceSubrange(12 ..< 16, with: [0x00, 0x01, 0x00, 0x00])
        let manifest = BackupManifest(date: Date(timeIntervalSince1970: 1_797_000_000), model: "AULA F99 Pro",
                                      code: "03 00 00 00 01 58", firmware: "", channel: "cable",
                                      blocks: ["keymap-0", "lighting", "macros"], folder: URL(fileURLWithPath: "/"))
        let source = RestoreSource(manifest: manifest,
                                   blocks: ["keymap-0": backup, "macros": captureMacro?.bytes ?? []])
        return RestoreSheet(manifest: manifest, source: source,
                            context: RestoreContext(keymap: KeymapBlock(real), reference: KeymapBlock(real),
                                                    macroPage: .empty, keyboardCode: "03 00 00 00 01 58",
                                                    availability: .ready)) {}
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// `BatteryBadge` on the window background, with the shine stopped a little past the middle.
private struct BatteryCapture: View {
    let battery: BatteryStatus
    let estimate: BatteryEstimate

    var body: some View {
        BatteryBadge(battery: battery, estimate: estimate, gaugePhase: 0.6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}
#endif
