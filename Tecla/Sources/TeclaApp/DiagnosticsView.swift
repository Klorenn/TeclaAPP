import AppKit
import SwiftUI
import TeclaKit

/// «Diagnóstico»: the last 0x13 frames sent (→) and received (←), as hex.
struct DiagnosticsView: View {
    let model: AppModel

    /// Only 0x13 frames (the log holds nothing else; this keeps it that way on screen).
    private var lines: [String] {
        model.diagnostics.filter { $0.dropFirst(2).hasPrefix("13") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("→ enviada · ← recibida · últimas \(DiagnosticsLog.capacity) tramas")
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    copy()
                } label: {
                    Label("Copiar diagnóstico", systemImage: "doc.on.doc")
                }
                .disabled(lines.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)

            if lines.isEmpty {
                ContentUnavailableView("Sin tramas todavía", systemImage: "stethoscope",
                                       description: Text("Aquí aparecen las tramas 0x13 que van y vienen del receptor."))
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
        var text = ["Tecla · diagnóstico", StatusFormatter.detail(model.state, battery: model.battery)]
        if let identity = model.identity {
            text.append("Código \(identity.code.hex) · firmware \(ModelCode(bytes: identity.firmware).hex)")
        }
        text.append("")
        text += lines
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text.joined(separator: "\n") + "\n", forType: .string)
    }
}
