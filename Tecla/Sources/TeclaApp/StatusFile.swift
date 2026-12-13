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
        var lines = [
            "Estado: \(StatusFormatter.detail(model.state, battery: model.currentBattery))",
            "Batería: \(StatusFormatter.batteryText(model.currentBattery, estimate: model.batteryEstimate, now: model.batteryClock))",
            "Modelo: \(model.currentIdentity.map { "\($0.code.hex) · firmware \(firmware($0))" } ?? "—")",
            "Cable: \(cable(model))",
            "Luces: \(model.savedLighting.map { "\($0.effectName) (\($0.effect)), brillo \($0.brightness), velocidad \($0.speed)" } ?? "—")",
            "Colores por tecla: \(model.cablePerKey.map { "\($0.litIndices.count) de \(PerKeyColors.count) encendidas" } ?? "—")",
            "Mapa de teclas por cable: \(model.cableKeymapNote ?? "—")",
            "Guardar en el teclado: \(saveLink(model))",
            "Último guardado: \(model.lastSave ?? "—")",
        ]
        if let message = model.message { lines.append("Aviso: \(message)") }
        if let message = model.cableMessage { lines.append("Aviso del cable: \(message)") }
        if !model.recognizedKeyboards.isEmpty {
            lines.append("Reconocidos: \(model.recognizedKeyboards.map(\.name).joined(separator: ", "))")
        }
        lines.append("")
        lines.append("Últimas tramas:")
        lines.append(contentsOf: model.diagnostics.suffix(30))
        return lines.joined(separator: "\n") + "\n"
    }

    /// The receiver reports it; by cable it is not read («—»).
    private static func firmware(_ identity: Identity) -> String {
        identity.firmware.isEmpty ? "—" : identity.firmware.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    /// «por cable», «por el receptor» or «—», and whether «Aplicar» is ready.
    private static func saveLink(_ model: AppModel) -> String {
        let link = switch model.saveLink {
        case .cable?: "por cable"
        case .receiver?: "por el receptor"
        case nil: "—"
        }
        return model.saveAvailability.note(via: model.saveLink ?? .cable).map { "\(link) (\($0))" } ?? link
    }

    /// «03 00 00 00 01 58 (AULA F99 Pro)», «conectado, sin identificar» or «—».
    private static func cable(_ model: AppModel) -> String {
        guard !model.cableInterfaces.isEmpty else { return "—" }
        guard let identity = model.cableIdentity else { return "conectado, sin identificar" }
        return "\(identity.code.hex) (\(model.cableModel?.displayName ?? "modelo desconocido"))"
    }

    static func write(_ text: String) {
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url, options: .atomic)
    }
}
