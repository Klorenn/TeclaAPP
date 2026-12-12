import AppKit
import SwiftUI
import TeclaKit

/// «Copias»: the backups on disk (newest first) and a manual backup (reads only).
struct BackupsView: View {
    let model: AppModel

    @State private var backups: [BackupManifest] = []
    /// Why the list could not be read (`ErrorText`), instead of showing «Sin copias».
    @State private var listError: String?
    @State private var working = false
    @State private var result: String?

    private var store: BackupStore { BackupStore(root: BackupStore.defaultRoot) }

    private var canBackUp: Bool {
        if case .connected = model.state { model.session != nil } else { false }
    }

    /// Keyed by the manifest date. Two backups in the same second (the store gives them folders
    /// `…` and `…-2`) also carry their order among those equal dates.
    private struct Row: Identifiable {
        struct ID: Hashable {
            let date: Date
            let sameSecond: Int
        }

        let id: ID
        let manifest: BackupManifest

        static func rows(_ manifests: [BackupManifest]) -> [Row] {
            var seen: [Date: Int] = [:]
            return manifests.map { manifest in
                let n = seen[manifest.date, default: 0]
                seen[manifest.date] = n + 1
                return Row(id: ID(date: manifest.date, sameSecond: n), manifest: manifest)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    backUp()
                } label: {
                    Label(tr("Hacer copia ahora"), systemImage: "arrow.down.doc")
                }
                .disabled(!canBackUp || working)
                if working {
                    ProgressView()
                        .controlSize(.small)
                    Text(tr("Leyendo el teclado…"))
                        .foregroundStyle(.secondary)
                } else if let result {
                    Text(result)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button(tr("Mostrar en Finder")) { showInFinder() }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)

            if let listError {
                ContentUnavailableView(tr("No se pudieron leer las copias"), systemImage: "exclamationmark.triangle",
                                       description: Text(listError))
            } else if backups.isEmpty {
                ContentUnavailableView(tr("Sin copias"), systemImage: "clock.arrow.circlepath",
                                       description: Text(tr("La primera copia se hace sola al conectar el teclado.")))
            } else {
                Table(Row.rows(backups)) {
                    TableColumn(tr("Fecha")) { row in
                        Text(row.manifest.date.formatted(date: .abbreviated, time: .shortened))
                    }
                    TableColumn(tr("Modelo")) { row in Text(row.manifest.model ?? tr("Desconocido")) }
                    TableColumn(tr("Canal")) { row in Text(Self.channelName(row.manifest.channel)) }
                }
            }

            Text(tr("Se guardan en ~/Library/Application Support/Tecla/Backups y nunca se borran."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
        }
        .task { await reload() }
    }

    private static func channelName(_ channel: String) -> String {
        switch channel {
        case "receptor": tr("Receptor 2.4G")
        case "cable": tr("Cable")
        default: channel
        }
    }

    private func reload() async {
        let store = store
        switch await Task.detached(operation: { Result { try store.list() } }).value {
        case .success(let list):
            backups = list
            listError = nil
        case .failure(let error):
            backups = []
            listError = ErrorText.message(for: error)
        }
    }

    private func backUp() {
        working = true
        result = nil
        Task {
            do {
                let folder = try await model.backupNow()
                result = tr("Copia guardada: %@", folder.lastPathComponent)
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
