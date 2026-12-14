#if canImport(SwiftUI)  // The Mac's menu and windows; on Linux and Windows the desktop window (desktop/) draws them.
import AppKit
import SwiftUI
import TeclaKit

/// «Diagnóstico»: the last 0x13 frames sent (→) and received (←), as hex; and, after a save
/// over the receiver, how many of its chunks the keyboard echoed (the log does not hold them all).
struct DiagnosticsView: View {
    let model: AppModel

    /// Only 0x13 frames (the log holds nothing else; this keeps it that way on screen).
    private var lines: [String] {
        model.diagnostics.filter { $0.dropFirst(2).hasPrefix("13") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(tr("→ enviada · ← recibida · últimas %ld tramas", DiagnosticsLog.capacity))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    copy()
                } label: {
                    Label(tr("Copiar diagnóstico"), systemImage: "doc.on.doc")
                }
                .disabled(lines.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)

            if let echo = model.lastSaveEcho {
                Text(tr("Eco del teclado en el último guardado: %@", echo))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }

            if lines.isEmpty {
                ContentUnavailableView(tr("Sin tramas todavía"), systemImage: "stethoscope",
                                       description: Text(tr("Aquí aparecen las tramas 0x13 que van y vienen del receptor.")))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(lines.indices, id: \.self) { index in
                                line(lines[index])
                                    .id(index)
                            }
                        }
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                    .onAppear { proxy.scrollTo(lines.count - 1, anchor: .bottom) }
                    .onChange(of: lines) { proxy.scrollTo(lines.count - 1, anchor: .bottom) }
                }
            }
        }
    }

    private func line(_ text: String) -> Text {
        let arrow = String(text.prefix(1))
        let styled = Text(arrow).foregroundStyle(arrow == "→" ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        return Text("\(styled)\(String(text.dropFirst(1)))")
    }

    private func copy() {
        var text = [tr("Tecla · diagnóstico"), StatusFormatter.detail(model.state, battery: model.battery)]
        if let identity = model.identity {
            text.append(tr("Código %@ · firmware %@", identity.code.hex, ModelCode(bytes: identity.firmware).hex))
        }
        if let echo = model.lastSaveEcho { text.append(tr("Eco del teclado en el último guardado: %@", echo)) }
        text.append("")
        text += lines
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text.joined(separator: "\n") + "\n", forType: .string)
    }
}
#endif
