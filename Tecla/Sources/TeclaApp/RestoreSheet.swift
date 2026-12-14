#if canImport(SwiftUI)  // The Mac's menu and windows; on Linux and Windows the desktop window (desktop/) draws them.
import SwiftUI
import TeclaKit

/// What «Restaurar…» needs from the model, as plain values and closures.
struct RestoreContext {
    /// Layer 0 on the keyboard and its original, and the macro page, by cable: for counting the
    /// keys that would change.
    var keymap: KeymapBlock?
    var reference: KeymapBlock?
    var macroPage: MacroPageState = .unknown
    /// `ModelCode.hex` of the keyboard on the cable, once identified.
    var keyboardCode: String?
    var availability: CableSaveAvailability
    /// The first restore of the run asks first.
    var needsConfirmation = true
    var confirm: @MainActor () -> Bool = { true }
    var start: @MainActor (RestoreSource, _ keys: Bool, _ macros: Bool) -> Void = { _, _, _ in }
    /// The result of the last restore, with the keys it left alone (`SaveResults.restoreResult`).
    var result: SaveResults.Shown?
    /// The name of a key of layer 0 by its index, for the keys left alone.
    var keyName: (Int) -> String = { tr("posición %ld", $0) }
}

/// «Restaurar copia»: tick what to put back from one backup («Teclas», «Macros», only what it
/// has), see how many keys would change, and restore by cable. Afterwards it shows the result
/// and the keys left as they were, as the library reports them.
struct RestoreSheet: View {
    let manifest: BackupManifest
    let context: RestoreContext
    let close: () -> Void

    @State private var choice: RestoreChoice
    @State private var started = false
    @State private var confirming = false

    init(manifest: BackupManifest, source: RestoreSource, context: RestoreContext, close: @escaping () -> Void) {
        self.manifest = manifest
        self.context = context
        self.close = close
        _choice = State(initialValue: RestoreChoice(source: source))
    }

    private var otherKeyboard: Bool { choice.isOtherKeyboard(code: context.keyboardCode) }
    private var running: Bool { started && context.result == nil }
    private var finished: Bool { started && context.result != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Restaurar copia"))
                    .font(.title3.weight(.semibold))
                Text([manifest.date.formatted(date: .abbreviated, time: .shortened), manifest.model ?? tr("Desconocido")]
                    .joined(separator: " · "))
                    .foregroundStyle(.secondary)
            }
            if finished, let result = context.result {
                outcome(result)
            } else {
                choices
            }
            Spacer(minLength: 0)
            buttons
        }
        .padding(20)
        .frame(width: 460)
        .frame(minHeight: 300)
        .alert(tr("%@ (experimental)", tr("¿Restaurar la copia en el teclado?")), isPresented: $confirming) {
            Button(tr("Restaurar")) { if context.confirm() { restore() } }
            Button(tr("Cancelar"), role: .cancel) {}
        } message: {
            Text(tr("Se pondrá en el teclado, por el cable, lo elegido de esta copia, y después se vuelve a leer para comprobarlo. Antes se hace una copia de lo que tiene ahora.")
                 + "\n\n" + tr("Restaurar es experimental: todavía no se ha probado con un teclado real."))
        }
    }

    // MARK: - Before

    @ViewBuilder private var choices: some View {
        if otherKeyboard {
            // Only the library's own error: nothing here is about this keyboard.
            Label(ErrorText.message(for: RestoreError.otherKeyboard), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            ticks
        }
    }

    private var macrosBlocked: Bool { choice.macrosBlocked(macrosNow: context.macroPage) }

    private var ticks: some View {
        VStack(alignment: .leading, spacing: 12) {
            if choice.offersKeys {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(tr("Teclas"), isOn: $choice.keys)
                    if choice.keys { note(keysLine) }
                }
            }
            if choice.offersMacros {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(tr("Macros"), isOn: macrosBlocked ? .constant(false) : $choice.macros)
                        .disabled(macrosBlocked)
                    if macrosBlocked {
                        note(tr("Este teclado tiene macros que Tecla no sabe leer. No las tocará."),
                             symbol: "exclamationmark.triangle")
                    } else if choice.macros {
                        note(macrosLine)
                    }
                }
            }
            if choice.keysUnusable || choice.macrosUnusable {
                note(tr("Esta copia tiene un bloque que Tecla no sabe restaurar: %@",
                        [choice.keysUnusable ? tr("Teclas") : nil, choice.macrosUnusable ? tr("Macros") : nil]
                            .compactMap { $0 }.joined(separator: ", ")),
                     symbol: "exclamationmark.triangle")
            }
            Divider()
            if let cable = availabilityNote {
                note(cable, symbol: "cable.connector")
            }
            note(tr("Se restaura por el cable. Antes se hace una copia de lo que tiene ahora el teclado."), symbol: "arrow.down.doc")
            note(tr("Restaurar es experimental: todavía no se ha probado con un teclado real."), symbol: "flask")
        }
        .disabled(running)
    }

    private func note(_ text: String, symbol: String? = nil) -> some View {
        Group {
            if let symbol {
                Label(text, systemImage: symbol)
            } else {
                Text(text)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var keysLine: String {
        guard let preview = choice.keyPreview(current: context.keymap, reference: context.reference,
                                              macrosNow: context.macroPage) else {
            return tr("Se pondrán las teclas de la copia.")
        }
        var lines = [tr("Teclas que cambiarían: %ld", preview.changes)]
        if preview.skipped > 0 {
            lines.append(tr("Teclas que se quedarían como están (Fn, sin tecla, una acción que Tecla no escribe, o una macro que no estará): %ld",
                            preview.skipped))
        }
        return lines.joined(separator: "\n")
    }

    private var macrosLine: String {
        let names = choice.source.macroPage?.macros.map(\.name) ?? []
        return names.isEmpty ? tr("La copia no tiene macros: el teclado se quedará sin ellas.")
                             : tr("Macros de la copia: %@", names.joined(separator: ", "))
    }

    /// Why it cannot restore now, in the words of a restore.
    private var availabilityNote: String? {
        switch context.availability {
        case .ready: nil
        case .needsCable, .needsKeyboard: tr("Conecta el cable para restaurar")
        case .reading: tr("Leyendo el teclado por el cable…")
        case .unsupported: tr("Este modelo no admite restaurar por cable")
        case .saving, .identifying, .referenceUnusable, .macrosUnreadable: context.availability.note(via: .cable)
        }
    }

    // MARK: - After

    private func outcome(_ result: SaveResults.Shown) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(result.text, systemImage: result.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(result.isError ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            ForEach(Self.skipGroups(result.skips), id: \.reason) { group in
                note(Self.text(for: group.reason, keys: group.indices.map(context.keyName).joined(separator: ", ")))
            }
        }
    }

    /// The keys left alone, by the library's reason, in the order of the reasons met.
    static func skipGroups(_ skips: [RestoreSkip]) -> [(reason: RestoreSkip.Reason, indices: [Int])] {
        var groups: [(reason: RestoreSkip.Reason, indices: [Int])] = []
        for skip in skips {
            if let at = groups.firstIndex(where: { $0.reason == skip.reason }) {
                groups[at].indices.append(skip.index)
            } else {
                groups.append((skip.reason, [skip.index]))
            }
        }
        return groups
    }

    static func text(for reason: RestoreSkip.Reason, keys: String) -> String {
        switch reason {
        case .locked: tr("Se quedaron como estaban porque no se cambian (Fn, o sin tecla en el mapa original): %@", keys)
        case .notWritable: tr("Se quedaron como estaban porque la copia tiene una acción que Tecla no escribe: %@", keys)
        case .macroMissing: tr("Se quedaron como estaban porque apuntan a una macro que el teclado no tendrá: %@", keys)
        case .macroNotFromBackup:
            tr("Se quedaron como estaban porque apuntan a una macro y las macros del teclado no son las de la copia: %@", keys)
        }
    }

    // MARK: - Buttons

    private var buttons: some View {
        HStack {
            if running {
                ProgressView().controlSize(.small)
                Text(tr("Restaurando…"))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if finished {
                Button(tr("Cerrar")) { close() }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(tr("Cancelar"), role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(running)
                Button(tr("Restaurar")) {
                    if context.needsConfirmation { confirming = true } else { restore() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(running || !choice.canRestore(macrosNow: context.macroPage) || otherKeyboard
                          || context.availability != .ready)
            }
        }
    }

    private func restore() {
        guard choice.canRestore(macrosNow: context.macroPage), !otherKeyboard, context.availability == .ready
        else { return }
        started = true
        context.start(choice.source, choice.restoresKeys, choice.restoresMacros(macrosNow: context.macroPage))
    }
}
#endif
