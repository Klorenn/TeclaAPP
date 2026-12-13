import Foundation
import TeclaKit

/// Writes the app's current state to `~/Library/Application Support/Tecla/estado.txt`, so it can
/// be checked without seeing the menu bar (on a Mac with a notch the icon may be hidden).
/// Only vendor frames (0x13) ever reach `diagnostics`; keystrokes are dropped long before.
@MainActor
enum StatusFile {
    static let url = BackupStore.defaultRoot
        .deletingLastPathComponent()
        .appendingPathComponent("estado.txt")

    static func text(for model: AppModel) -> String {
        let lighting = model.savedLighting.map {
            tr("%1$@ (%2$ld), brillo %3$ld, velocidad %4$ld", LightingSummary.name(for: $0.effect), $0.effect,
               $0.brightness, $0.speed)
        }
        var lines = [
            tr("Estado: %@", StatusFormatter.detail(model.state, battery: model.currentBattery,
                                                         recognizedBattery: model.recognizedBattery)),
            tr("Batería: %@", StatusFormatter.batteryText(model.currentBattery, estimate: model.batteryEstimate,
                                                          now: model.batteryClock)),
            tr("Modelo: %@", model.currentIdentity.map { tr("%@ · firmware %@", $0.code.hex, firmware($0)) } ?? "—"),
            tr("Cable: %@", cable(model)),
            tr("Luces: %@", lighting ?? "—"),
            tr("Colores por tecla: %@", model.savePerKey.map {
                tr("%ld de %ld encendidas", $0.litIndices.count, PerKeyColors.count)
            } ?? "—"),
            tr("Mapa de teclas: %@", model.saveKeymapNote ?? "—"),
            tr("Macros: %@", macros(model)),
            tr("Guardar en el teclado: %@", saveLink(model)),
            tr("Último guardado: %@", model.lastSave ?? "—"),
        ]
        if let echo = model.lastSaveEcho { lines.append(tr("Eco del teclado en el último guardado: %@", echo)) }
        if let message = model.message { lines.append(tr("Aviso: %@", message)) }
        if let message = model.cableMessage { lines.append(tr("Aviso del cable: %@", message)) }
        if !model.recognizedKeyboards.isEmpty {
            lines.append(tr("Reconocidos: %@", model.recognizedKeyboards.map(\.name).joined(separator: ", ")))
        }
        lines.append("")
        lines.append(tr("Últimas tramas:"))
        lines.append(contentsOf: model.diagnostics.suffix(30))
        return lines.joined(separator: "\n") + "\n"
    }

    /// The receiver reports it; by cable it is not read («—»).
    private static func firmware(_ identity: Identity) -> String {
        identity.firmware.isEmpty ? "—" : identity.firmware.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    /// «por cable», «por el receptor» or «—», and why «Aplicar» is not ready (a read over the
    /// receiver that failed says so).
    private static func saveLink(_ model: AppModel) -> String {
        let link = switch model.saveLink {
        case .cable?: tr("por cable")
        case .receiver?: tr("por el receptor")
        case nil: "—"
        }
        return model.saveAvailability.note(via: model.saveLink ?? .cable, readError: model.saveReadError)
            .map { "\(link) (\($0))" } ?? link
    }

    /// «03 00 00 00 01 58 (AULA F99 Pro)», «conectado, sin identificar» or «—».
    private static func cable(_ model: AppModel) -> String {
        guard !model.cableInterfaces.isEmpty else { return "—" }
        guard let identity = model.cableIdentity else { return tr("conectado, sin identificar") }
        return "\(identity.code.hex) (\(model.cableModel?.displayName ?? tr("modelo desconocido")))"
    }

    /// By cable only: how many macros the page holds and the bytes they take, «ninguna en el
    /// teclado», data Tecla cannot read, why the read failed, or «—» (not read, or not by cable).
    private static func macros(_ model: AppModel) -> String {
        switch model.macroPage {
        case .empty: tr("ninguna en el teclado")
        case .page(let page):
            tr("%1$ld en el teclado, %2$ld de %3$ld bytes", page.macros.count, page.usedBytes, MacroPage.safeCapacity)
        case .unreadable: tr("datos que Tecla no entiende")
        case .unknown:
            if model.saveLink == .cable, let error = model.cable?.macroReadError { tr("sin leer (%@)", error) } else { "—" }
        }
    }

    static func write(_ text: String) {
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url, options: .atomic)
    }
}
