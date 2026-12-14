#if canImport(SwiftUI)  // The Mac's menu and windows; on Linux and Windows the desktop window (desktop/) draws them.
import AppKit
import SwiftUI
import TeclaKit

/// «Copias»: the backups on disk (newest first) and a manual backup (reads only). A backup that
/// holds the key map or the macros can be restored by cable («Restaurar…», `RestoreSheet`).
struct BackupsView: View {
    let model: AppModel
    /// What «Restaurar…» needs, wired to the model.
    var restore = RestoreContext(availability: .needsCable)

    @State private var backups: [BackupManifest] = []
    /// Why the list could not be read (`ErrorText`), instead of showing «Sin copias».
    @State private var listError: String?
    @State private var working = false
    @State private var result: String?
    @State private var selected: Row.ID?
    /// The backup «Restaurar…» was opened for, with its blocks read.
    @State private var restoring: Restoring?

    private struct Restoring: Identifiable {
        let id = UUID()
        let manifest: BackupManifest
        let source: RestoreSource
    }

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
                Button(tr("Restaurar…")) { selectedManifest.map(openRestore) }
                    .disabled(selectedManifest.map(Self.canRestore) != true || working)
                    .help(tr("Pone en el teclado, por el cable, las teclas o las macros de la copia elegida"))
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
                Table(Row.rows(backups), selection: $selected) {
                    TableColumn(tr("Fecha")) { row in
                        Text(row.manifest.date.formatted(date: .abbreviated, time: .shortened))
                    }
                    TableColumn(tr("Modelo")) { row in Text(row.manifest.model ?? tr("Desconocido")) }
                    TableColumn(tr("Canal")) { row in Text(Self.channelName(row.manifest.channel)) }
                    TableColumn(tr("Se puede restaurar")) { row in Text(Self.contents(row.manifest)) }
                }
                .contextMenu(forSelectionType: Row.ID.self) { ids in
                    if let id = ids.first, let manifest = Row.rows(backups).first(where: { $0.id == id })?.manifest,
                       Self.canRestore(manifest) {
                        Button(tr("Restaurar…")) { openRestore(manifest) }
                    }
                }
            }

            Text(tr("Se guardan en %@ y nunca se borran.", ErrorText.displayPath(BackupStore.defaultRoot)))
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
        }
        .task { await reload() }
        .sheet(item: $restoring) { item in
            RestoreSheet(manifest: item.manifest, source: item.source, context: restore) { restoring = nil }
        }
    }

    private var selectedManifest: BackupManifest? {
        guard let selected else { return nil }
        return Row.rows(backups).first { $0.id == selected }?.manifest
    }

    /// Holds the key map or the macros.
    private static func canRestore(_ manifest: BackupManifest) -> Bool {
        manifest.blocks.contains(BackupStore.CableBlock.keymap.rawValue)
            || manifest.blocks.contains(BackupStore.CableBlock.macros.rawValue)
    }

    /// «Teclas, Macros»: what a restore could put back; «—» for none.
    private static func contents(_ manifest: BackupManifest) -> String {
        var parts: [String] = []
        if manifest.blocks.contains(BackupStore.CableBlock.keymap.rawValue) { parts.append(tr("Teclas")) }
        if manifest.blocks.contains(BackupStore.CableBlock.macros.rawValue) { parts.append(tr("Macros")) }
        return parts.isEmpty ? "—" : parts.joined(separator: ", ")
    }

    /// Reads the backup's blocks, then opens the sheet; a backup that cannot be read says why.
    private func openRestore(_ manifest: BackupManifest) {
        let store = store
        Task {
            switch await Task.detached(operation: { Result { try store.blocks(of: manifest) } }).value {
            case .success(let blocks):
                restoring = Restoring(manifest: manifest, source: RestoreSource(manifest: manifest, blocks: blocks))
            case .failure(let error):
                result = ErrorText.message(for: error)
            }
        }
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
#endif
