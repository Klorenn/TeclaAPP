import AppKit
import SwiftUI
import TeclaKit

/// «Copias»: the backups on disk (newest first) and a manual backup (reads only).
struct BackupsView: View {
    let model: AppModel

    @State private var backups: [BackupManifest] = []
    @State private var working = false
    @State private var result: String?

    private var store: BackupStore { BackupStore(root: BackupStore.defaultRoot) }

    private var canBackUp: Bool {
        if case .connected = model.state { model.session != nil } else { false }
    }

    private struct Row: Identifiable {
        let id: Int
        let manifest: BackupManifest
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    backUp()
                } label: {
                    Label("Hacer copia ahora", systemImage: "arrow.down.doc")
                }
                .disabled(!canBackUp || working)
                if working {
                    ProgressView()
                        .controlSize(.small)
                    Text("Leyendo el teclado…")
                        .foregroundStyle(.secondary)
                } else if let result {
                    Text(result)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button("Mostrar en Finder") { showInFinder() }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)

            if backups.isEmpty {
                ContentUnavailableView("Sin copias", systemImage: "clock.arrow.circlepath",
                                       description: Text("La primera copia se hace sola al conectar el teclado."))
            } else {
                Table(backups.enumerated().map { Row(id: $0.offset, manifest: $0.element) }) {
                    TableColumn("Fecha") { row in
                        Text(row.manifest.date.formatted(date: .abbreviated, time: .shortened))
                    }
                    TableColumn("Modelo") { row in Text(row.manifest.model ?? "Desconocido") }
                    TableColumn("Canal") { row in Text(Self.channelName(row.manifest.channel)) }
                }
            }

            Text("Se guardan en ~/Library/Application Support/Tecla/Backups y nunca se borran.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
        }
        .task { await reload() }
    }

    private static func channelName(_ channel: String) -> String {
        switch channel {
        case "receptor": "Receptor 2.4G"
        case "cable": "Cable"
        default: channel
        }
    }

    private func reload() async {
        let store = store
        backups = await Task.detached { (try? store.list()) ?? [] }.value
    }

    private func backUp() {
        working = true
        result = nil
        Task {
            do {
                let folder = try await model.backupNow()
                result = "Copia guardada: \(folder.lastPathComponent)"
            } catch {
                result = ErrorText.message(for: error)
            }
            working = false
            await reload()
        }
    }

    private func showInFinder() {
        let root = BackupStore.defaultRoot
        if FileManager.default.fileExists(atPath: root.path) {
            NSWorkspace.shared.activateFileViewerSelecting([root])
        } else {
            NSWorkspace.shared.open(root.deletingLastPathComponent())
        }
    }
}
