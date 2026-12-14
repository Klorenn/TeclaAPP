#if canImport(SwiftUI)  // The Mac's menu and windows; on Linux and Windows the desktop window (desktop/) draws them.
import SwiftUI
import TeclaKit

/// «Teclado»: what was read from the keyboard, and the key layout of the drawing.
struct KeyboardInfoView: View {
    let model: AppModel
    @Bindable var keyLabels: KeyLabels

    var body: some View {
        Form {
            Section(tr("Teclado")) {
                LabeledContent(tr("Modelo"), value: modelName)
                LabeledContent(tr("Código")) { Text(model.currentIdentity?.code.hex ?? "—").textSelection(.enabled) }
                LabeledContent(tr("Firmware")) { Text(firmware).textSelection(.enabled) }
                LabeledContent(tr("Conexión"), value: connection)
                LabeledContent(tr("Modo de iluminación actual"), value: lighting)
            }
            if !model.recognizedKeyboards.isEmpty {
                OtherKeyboardsSection(keyboards: model.recognizedKeyboards, batteries: model.recognizedBatteries)
            }
            Section {
                Picker(tr("Distribución de teclas"), selection: $keyLabels.choice) {
                    ForEach(LayoutChoice.allCases) { choice in
                        Text(keyLabels.title(for: choice)).tag(choice)
                    }
                }
            } header: {
                Text(tr("Dibujo"))
            } footer: {
                Text(tr("Solo cambia el dibujo de esta ventana; no se envía nada al teclado."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var modelName: String {
        switch model.state {
        case .connected(let keyboard): keyboard.displayName
        case .cable(let keyboard?): keyboard.displayName
        case .unknownModel: tr("Desconocido")
        case .recognized(let keyboard): keyboard.name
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
        case .connected, .unknownModel: tr("Receptor 2.4G")
        case .connecting: tr("Receptor 2.4G · buscando el teclado…")
        case .keyboardAsleep: tr("Receptor 2.4G · teclado dormido o apagado")
        case .cable: tr("Cable USB")
        case .noReceiver: tr("Sin receptor")
        case .noPermission: tr("Sin permiso de Monitorización de entrada")
        case .recognized(let keyboard) where keyboard.isAula:
            keyboard.wireless ? tr("Receptor inalámbrico · solo reconocido") : tr("Cable USB · solo reconocido")
        case .recognized(let keyboard):
            tr("%@ · solo reconocido", keyboard.link.label)
        }
    }

    private var lighting: String {
        guard let lighting = model.savedLighting else { return "—" }
        return tr("%@ · brillo %ld · velocidad %ld", LightingSummary.name(for: lighting.effect), lighting.brightness,
                  lighting.speed)
    }
}
#endif
