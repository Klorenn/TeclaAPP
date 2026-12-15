import TeclaKit

/// «Diagnóstico»: the text «Copiar diagnóstico» copies, on the Mac (`DiagnosticsView`) and in
/// the desktop window (`state.diagnostics`).
@MainActor
enum DiagnosticsText {
    /// Only 0x13 frames (the log holds nothing else; this keeps it that way on screen).
    static func frames(_ model: AppModel) -> [String] {
        model.diagnostics.filter { $0.dropFirst(2).hasPrefix("13") }
    }

    /// The status, the identity, the last save's echo, then the frames; one per line.
    static func text(for model: AppModel) -> String {
        var text = [tr("Tecla · diagnóstico"), StatusFormatter.detail(model.state, battery: model.battery)]
        if let identity = model.identity {
            text.append(tr("Código %@ · firmware %@", identity.code.hex, ModelCode(bytes: identity.firmware).hex))
        }
        if let echo = model.lastSaveEcho { text.append(tr("Eco del teclado en el último guardado: %@", echo)) }
        text.append("")
        text += frames(model)
        return text.joined(separator: "\n") + "\n"
    }
}
