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
            "Estado: \(StatusFormatter.detail(model.state, battery: model.battery))",
            "Batería: \(model.battery.map { "\($0.percent) %\($0.isCharging ? " (cargando)" : "")" } ?? "—")",
            "Modelo: \(model.identity.map { "\($0.code.hex) · firmware \($0.firmware.map { String(format: "%02X", $0) }.joined(separator: " "))" } ?? "—")",
            "Luces: \(model.lighting.map { "\($0.effectName) (\($0.effect)), brillo \($0.brightness), velocidad \($0.speed)" } ?? "—")",
        ]
        if let message = model.message { lines.append("Aviso: \(message)") }
        lines.append("")
        lines.append("Últimas tramas:")
        lines.append(contentsOf: model.diagnostics.suffix(30))
        return lines.joined(separator: "\n") + "\n"
    }

    static func write(_ text: String) {
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url, options: .atomic)
    }
}
