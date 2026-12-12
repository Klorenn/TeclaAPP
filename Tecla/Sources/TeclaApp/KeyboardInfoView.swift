import SwiftUI
import TeclaKit

/// «Teclado»: what was read from the keyboard, and the key layout of the drawing.
struct KeyboardInfoView: View {
    let model: AppModel
    @Bindable var keyLabels: KeyLabels

    var body: some View {
        Form {
            Section("Teclado") {
                LabeledContent("Modelo", value: modelName)
                LabeledContent("Código") { Text(model.currentIdentity?.code.hex ?? "—").textSelection(.enabled) }
                LabeledContent("Firmware") { Text(firmware).textSelection(.enabled) }
                LabeledContent("Conexión", value: connection)
                LabeledContent("Modo de iluminación actual", value: lighting)
            }
            Section {
                Picker("Distribución de teclas", selection: $keyLabels.choice) {
                    ForEach(LayoutChoice.allCases) { choice in
                        Text(keyLabels.title(for: choice)).tag(choice)
                    }
                }
            } header: {
                Text("Dibujo")
            } footer: {
                Text("Solo cambia el dibujo de esta ventana; no se envía nada al teclado.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var modelName: String {
        switch model.state {
        case .connected(let keyboard): keyboard.displayName
        case .cable(let keyboard?): keyboard.displayName
        case .unknownModel: "Desconocido"
        case .recognized(let name, _): name
        default: "—"
        }
    }

    private var firmware: String {
        // The cable identity request does not carry the firmware version.
        guard let identity = model.currentIdentity, !identity.firmware.isEmpty else { return "—" }
        return ModelCode(bytes: identity.firmware).hex
    }

    private var connection: String {
        switch model.state {
        case .connected, .unknownModel: "Receptor 2.4G"
        case .connecting: "Receptor 2.4G · buscando el teclado…"
        case .keyboardAsleep: "Receptor 2.4G · teclado dormido o apagado"
        case .cable: "Cable USB"
        case .noReceiver: "Sin receptor"
        case .noPermission: "Sin permiso de Monitorización de entrada"
        case .recognized(_, let wireless): (wireless ? "Receptor inalámbrico" : "Cable USB") + " · solo reconocido"
        }
    }

    private var lighting: String {
        guard let lighting = model.savedLighting else { return "—" }
        return "\(lighting.effectName) · brillo \(lighting.brightness) · velocidad \(lighting.speed)"
    }
}
