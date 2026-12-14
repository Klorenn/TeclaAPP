#if canImport(SwiftUI)  // The Mac's menu and windows; on Linux and Windows the desktop window (desktop/) draws them.
import SwiftUI
import TeclaKit

/// «Iluminación» while the header shows another brand's keyboard: Tecla only recognises it,
/// so there is no editor, only why.
struct OtherBrandLightingNote: View {
    let keyboard: RecognizedKeyboard

    var body: some View {
        ContentUnavailableView {
            Label(tr("Tecla aún no puede cambiar las luces de este teclado"), systemImage: "lightbulb.slash")
        } description: {
            Text(tr("%@ está conectado y Tecla lo reconoce, pero de momento solo puede cambiar las luces de los teclados AULA compatibles.",
                    keyboard.name))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// «Otros teclados conectados»: every recognised keyboard Tecla cannot configure, with its
/// brand, connection and battery if one is known.
struct OtherKeyboardsSection: View {
    let keyboards: [RecognizedKeyboard]
    var batteries: [RecognizedKeyboard: RecognizedBattery] = [:]

    var body: some View {
        Section(tr("Otros teclados conectados")) {
            ForEach(keyboards, id: \.self) { keyboard in
                VStack(alignment: .leading, spacing: 2) {
                    Text(keyboard.name)
                        .textSelection(.enabled)
                    Text(Self.details(keyboard, battery: batteries[keyboard]))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// «Logitech · Bluetooth · 81 %», «Marca desconocida · USB».
    static func details(_ keyboard: RecognizedKeyboard, battery: RecognizedBattery? = nil) -> String {
        ([keyboard.brand?.name ?? tr("Marca desconocida"), keyboard.link.label] + [battery?.text].compactMap { $0 })
            .joined(separator: " · ")
    }
}
#endif
