#if canImport(SwiftUI)  // The Mac's menu and windows; on Linux and Windows the desktop window (desktop/) draws them.
import SwiftUI
import TeclaKit

/// «Aplicar» in «Teclas» as the window wires it to the model. Keymap saves go by cable only.
struct KeymapSave {
    /// Where the map shown comes from: only by cable can it be changed.
    var link: SaveLink? = .cable
    var availability: CableSaveAvailability
    /// «Guardado y comprobado», or the error of the last keymap save.
    var result: String?
    var resultIsError = false
    /// Grows by one with each confirmed keymap save.
    var confirmedSaves = 0
    /// The first keymap save of the run asks first.
    var needsConfirmation = true
    /// The user said yes to that question: `false` if the save can no longer go by cable.
    var confirm: @MainActor () -> Bool = { true }
    /// Starts the save. The model runs it and keeps its task (`AppModel.saves`).
    var apply: @MainActor ([KeymapChange]) -> Void = { _ in }
    /// Why the keymap could not be read by cable yet (tried again every 30 s).
    var readError: String?
    /// Why the reference map cannot be used (`CableConnection.keymapReferenceProblem`), shown
    /// instead of «Leyendo…» while `availability` is `.referenceUnusable`.
    var referenceProblem: String?
    /// Changes with each connection (by cable, also each identity): another keyboard, or the
    /// same one again.
    var connection = ""

    static let unavailable = KeymapSave(link: nil, availability: .needsCable)

    /// The map can be edited: it came by cable. Saving may still have to wait (`availability`).
    var isByCable: Bool { link == .cable }
}

/// «Teclas»: the drawing on top (a click picks a key; changed keys in blue), under it the key
/// picked and what it does, and the actions it can be given. «Aplicar» saves layer 0 by cable,
/// after a backup. Over the receiver, or without a keyboard, it only shows.
struct KeysView: View {
    let keys: [KeyCap]
    let keyboard: KeyboardModel?
    /// Layer 0 as the keyboard has it (by cable, or as the receiver read it).
    let block: KeymapBlock?
    /// Each key's original (`KeymapReference`), by cable.
    let reference: KeymapBlock?
    /// The keyboard's index of each drawn key, from the reference map, so a remapped key keeps
    /// its place.
    let keyMap: KeyIndexMap?
    /// The keyboard's macro page (by cable): its macros are the ones a key may run.
    let macroPage: MacroPageState
    let save: KeymapSave

    @State private var draft: KeymapDraft?
    @State private var search = ""
    @State private var confirming = false

    /// `draft`: a draft to start from instead of `block` as it is (for captures).
    init(keys: [KeyCap], keyboard: KeyboardModel?, block: KeymapBlock?, reference: KeymapBlock?,
         keyMap: KeyIndexMap?, macroPage: MacroPageState = .unknown, save: KeymapSave = .unavailable,
         draft: KeymapDraft? = nil) {
        self.keys = keys
        self.keyboard = keyboard
        self.block = block
        self.reference = reference
        self.keyMap = keyMap
        self.macroPage = macroPage
        self.save = save
        _draft = State(initialValue: draft ?? block.map {
            KeymapDraft(base: $0, reference: reference, macroCount: macroPage.page?.macros.count ?? 0)
        })
    }

    /// The macros on the keyboard, in page order.
    private var macros: [Macro] { macroPage.page?.macros ?? [] }

    /// Changes can be made now (they are saved with «Aplicar» once it is ready).
    private var canEdit: Bool { save.isByCable && save.availability != .saving && draft != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                KeyboardStage(keys: keys, marks: marks, notes: stageNotes)
                HStack(alignment: .top, spacing: 16) {
                    SettingsCard(tr("Tecla elegida")) { selectedKey }
                        .frame(width: 290)
                    SettingsCard(tr("Acciones")) { actions }
                }
            }
            .padding(24)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .onChange(of: block) { follow() }
        .onChange(of: reference) { follow() }
        .onChange(of: macros.count) { follow() }
        .onChange(of: save.connection) {
            // Another keyboard, or the same one again: start from what it holds.
            draft = block.map { KeymapDraft(base: $0, reference: reference, macroCount: macros.count) }
        }
        .onChange(of: save.confirmedSaves) {
            // Saved and read back: start again from the keyboard, on the same key.
            draft = block.map {
                KeymapDraft(base: $0, reference: reference, macroCount: macros.count, selection: draft?.selection)
            }
        }
    }

    /// A new value from the keyboard: the draft moves onto it, keeping the edits that still hold
    /// (`KeymapDraft.following`); it waits while the map is not known.
    private func follow() {
        draft = KeymapDraft.following(draft, block: block, reference: reference, macroCount: macros.count)
    }

    // MARK: - Drawing

    private func index(ofPosition position: Int) -> Int? {
        keys[position].keyCode.flatMap { keyMap?.index(of: $0) }
    }

    private func position(ofIndex index: Int) -> Int? {
        keys.indices.first { self.index(ofPosition: $0) == index }
    }

    /// Only once the map is known: before, the drawing is a plain picture.
    private var marks: KeyMarks? {
        guard let draft, keyMap != nil else { return nil }
        var changed: Set<Int> = []
        var dimmed: Set<Int> = []
        for position in keys.indices {
            guard let index = index(ofPosition: position) else {
                dimmed.insert(position)
                continue
            }
            if draft.isPending(index) || draft.differsFromReference(index) { changed.insert(position) }
        }
        return KeyMarks(selected: draft.selection.flatMap(position(ofIndex:)), changed: changed, dimmed: dimmed) { position in
            if let index = index(ofPosition: position) { self.draft?.selection = index }
        }
    }

    private var stageNotes: [StageNote] {
        var notes: [StageNote] = []
        if KeyboardLayout.isApproximate(for: keyboard) {
            notes.append(StageNote(text: tr("Dibujo aproximado"), symbol: "info.circle"))
        }
        if !save.isByCable {
            notes.append(StageNote(text: tr("Conecta el cable para cambiar teclas"), symbol: "cable.connector"))
        } else if save.availability == .unsupported {
            notes.append(StageNote(text: tr("Este modelo no admite cambiar teclas por cable"), symbol: "exclamationmark.triangle"))
        } else if save.availability == .referenceUnusable {
            notes.append(StageNote(text: save.referenceProblem ?? tr("No se puede usar el mapa original de este teclado; no se cambian teclas"),
                                   symbol: "exclamationmark.triangle"))
        } else if draft == nil {
            notes.append(save.readError.map {
                StageNote(text: tr("No se pudieron leer las teclas: %@ Se vuelve a intentar cada 30 s.", $0),
                          symbol: "exclamationmark.triangle")
            } ?? StageNote(text: tr("Leyendo las teclas del teclado por el cable…"), symbol: "hourglass"))
        }
        if let marks, !marks.changed.isEmpty {
            notes.append(StageNote(text: tr("En azul, las teclas que no hacen lo original"), symbol: "square.fill",
                                   tint: KeyMarks.changedColor))
        }
        if let marks, !marks.dimmed.isEmpty {
            notes.append(StageNote(text: tr("Las teclas atenuadas no están en el mapa del teclado"), symbol: "circle.dashed"))
        }
        return notes
    }

    // MARK: - The key picked

    @ViewBuilder private var selectedKey: some View {
        if let draft, let index = draft.selection {
            details(of: index, in: draft)
        } else {
            Text(draft != nil ? tr("Haz clic en una tecla para cambiarla")
                 : save.isByCable && save.availability == .unsupported ? tr("Este modelo no admite cambiar teclas por cable")
                 : tr("Las teclas se muestran cuando se leen del teclado"))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
                .multilineTextAlignment(.center)
        }
    }

    private func details(of index: Int, in draft: KeymapDraft) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(position(ofIndex: index).map { keys[$0].label } ?? "—")
                .font(.title3.weight(.semibold))
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    rowTitle(tr("Ahora hace"))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(KeyActionText.label(draft.action(at: index)))
                        if draft.isPending(index) {
                            // The label kept whole when the line wraps («⇪ Bloq Mayús»).
                            Text(tr("Sin aplicar; en el teclado: %@",
                                    KeyActionText.label(draft.base[index]).replacingOccurrences(of: " ", with: "\u{00A0}")))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                GridRow {
                    rowTitle(tr("Original"))
                    Text(draft.original(at: index).map(KeyActionText.label) ?? "—")
                        .foregroundStyle(.secondary)
                }
            }
            if canEdit, let lock = draft.lock(at: index) {
                Label(Self.text(for: lock), systemImage: "lock")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button(tr("Restaurar esta tecla")) { self.draft?.restore(index) }
                    .disabled(!canEdit || !draft.differsFromReference(index) || draft.originalRefusal(at: index) != nil)
                    .help(tr("Vuelve a poner lo que hacía esta tecla al principio; se guarda con «Aplicar»"))
                if canEdit, draft.differsFromReference(index), let refusal = draft.originalRefusal(at: index) {
                    Label(Self.text(for: refusal), systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rowTitle(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .gridColumnAlignment(.trailing)
    }

    /// Why the original cannot be put back, as the library would refuse it.
    private static func text(for refusal: KeymapError) -> String {
        if case .macroMissing = refusal {
            return tr("Su original es una macro que el teclado ya no tiene; créala en «Macros» para poder volver a ponerla.")
        }
        return ErrorText.message(for: refusal)
    }

    private static func text(for lock: KeymapDraft.Lock) -> String {
        switch lock {
        case .fn: tr("Fn no se cambia: sin ella el teclado perdería su capa Fn.")
        case .noKey: tr("En este lugar el teclado no tiene tecla.")
        case .noReference: tr("Todavía no se conoce el mapa original de este teclado.")
        case .mapMismatch: tr("El mapa del teclado no coincide con el original en las teclas vacías o Fn, así que no se cambian teclas.")
        }
    }

    // MARK: - Actions

    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(tr("Buscar"), text: $search)
                .textFieldStyle(.roundedBorder)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(filteredGroups, id: \.group) { entry in
                            Section {
                                ForEach(entry.actions, id: \.raw) { action in actionRow(action) }
                            } header: {
                                groupHeader(entry.group.title)
                            }
                        }
                        if !filteredMacros.isEmpty || search.isEmpty {
                            Section {
                                macroRows
                            } header: {
                                groupHeader(tr("Macros"))
                            }
                        }
                        if filteredGroups.isEmpty && filteredMacros.isEmpty && !search.isEmpty {
                            Text(tr("Ninguna acción coincide con «%@»", search))
                                .foregroundStyle(.secondary)
                                .padding(8)
                        }
                    }
                }
                .frame(height: 300)
                .onAppear { reveal(in: proxy) }
                .onChange(of: draft?.selection) { reveal(in: proxy) }
            }
            .disabled(!canAssign)
        }
    }

    private func groupHeader(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .padding(.bottom, 2)
            .padding(.horizontal, 8)
    }

    /// The macros on the keyboard whose name matches the search, by index.
    private var filteredMacros: [(index: Int, macro: Macro)] {
        macros.enumerated().compactMap { index, macro in
            guard search.isEmpty || macro.name.localizedStandardContains(search)
                    || tr("Macros").localizedStandardContains(search) else { return nil }
            return (index, macro)
        }
    }

    /// One row per macro on the keyboard; the one the key runs has a stepper for how many times.
    /// With none, a line saying where to make one.
    @ViewBuilder private var macroRows: some View {
        if let note = macroNote {
            Text(note)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            ForEach(filteredMacros, id: \.index) { entry in macroRow(entry.index, entry.macro) }
        }
    }

    /// The line in place of the macros: still being read, a page Tecla cannot read, or none yet.
    private var macroNote: String? {
        switch macroPage {
        case .unknown:
            save.isByCable ? tr("Leyendo las macros del teclado por el cable…") : tr("Conecta el cable para cambiar macros")
        case .unreadable: tr("Este teclado tiene macros que Tecla no sabe leer. No las tocará.")
        case .empty, .page: macros.isEmpty ? tr("Crea primero una macro en «Macros»") : nil
        }
    }

    private func macroRow(_ macro: Int, _ entry: Macro) -> some View {
        let index = draft?.selection
        let count: Int? = index.flatMap { key in
            if case .macro(let at, let count) = draft?.action(at: key), Int(at) == macro { Int(count) } else { nil }
        }
        let isCurrent = count != nil
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return HStack(spacing: 8) {
            Button {
                if let index, !isCurrent { draft?.assign(.macro(index: UInt8(macro), count: 1), to: index) }
            } label: {
                HStack(spacing: 8) {
                    Text(entry.name)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let count, let index {
                Stepper(value: Binding(get: { count }, set: { new in
                    draft?.assign(.macro(index: UInt8(macro), count: UInt8(new)), to: index)
                }), in: 1...KeymapDraft.maxMacroRepeat) {
                    Text(tr("%ld veces", count))
                        .font(.callout)
                        .monospacedDigit()
                }
                .help(tr("Cuántas veces se ejecuta la macro con cada pulsación"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(isCurrent ? AnyShapeStyle(Color.accentColor.opacity(0.16)) : AnyShapeStyle(.clear)))
        .overlay(shape.strokeBorder(isCurrent ? Color.accentColor : .clear, lineWidth: 1))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    /// Something can be put on the key picked now.
    private var canAssign: Bool {
        guard canEdit, let draft, let index = draft.selection else { return false }
        return !draft.isLocked(index)
    }

    private var filteredGroups: [(group: KeyActionGroup, actions: [KeyAction])] {
        KeyActionText.groups.compactMap { entry in
            let actions = entry.actions.filter { KeyActionText.matches($0, query: search) }
            return actions.isEmpty ? nil : (entry.group, actions)
        }
    }

    /// Shows the action the key picked does, if it is in the list.
    private func reveal(in proxy: ScrollViewProxy) {
        guard let draft, let index = draft.selection else { return }
        let raw = draft.action(at: index).raw
        guard filteredGroups.contains(where: { $0.actions.contains { $0.raw == raw } }) else { return }
        proxy.scrollTo(raw, anchor: .center)
    }

    private func actionRow(_ action: KeyAction) -> some View {
        let index = draft?.selection
        let isCurrent = index.map { draft?.action(at: $0).raw == action.raw } ?? false
        let isOriginal = index.map { draft?.original(at: $0)?.raw == action.raw } ?? false
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return Button {
            if let index { draft?.assign(action, to: index) }
        } label: {
            HStack(spacing: 8) {
                Text(KeyActionText.label(action))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isOriginal {
                    Text(tr("Original"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(isCurrent ? AnyShapeStyle(Color.accentColor.opacity(0.16)) : AnyShapeStyle(.clear)))
            .overlay(shape.strokeBorder(isCurrent ? Color.accentColor : .clear, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 12) {
            Button(tr("Deshacer")) { draft?.discard() }
                .disabled(!canEdit || draft?.hasChanges != true)
                .help(tr("Vuelve las teclas a lo leído del teclado; no cambia el teclado"))
            Button(tr("Restaurar todas")) { draft?.restoreAll() }
                .disabled(!canEdit || (draft?.remappedCount ?? 0) == 0)
                .help(tr("Vuelve a poner cada tecla como era al principio; se guarda con «Aplicar»"))
            Spacer(minLength: 16)
            footerNote
            Button(tr("Aplicar")) {
                if save.needsConfirmation { confirming = true } else { apply() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!save.isByCable || save.availability != .ready || draft?.hasChanges != true)
            .help(tr("Guarda en el teclado las teclas cambiadas"))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .alert(tr("%@ (experimental)", tr("¿Guardar las teclas en el teclado?")), isPresented: $confirming) {
            Button(tr("Guardar")) { if save.confirm() { apply() } }
            Button(tr("Cancelar"), role: .cancel) {}
        } message: {
            Text(tr("Se guardarán en el teclado las teclas cambiadas, por el cable, y después se vuelve a leer para comprobarlo. Antes se hace una copia de lo que tiene ahora.")
                 + "\n\n"
                 + tr("Cambiar teclas es experimental: todavía no se ha probado con un teclado real. «Restaurar todas» vuelve a dejar cada tecla como era al principio."))
        }
    }

    /// While saving, a spinner; then the result; otherwise why «Aplicar» is off.
    @ViewBuilder private var footerNote: some View {
        if save.availability == .saving {
            ProgressView().controlSize(.small)
        }
        if save.availability == .saving || save.result == nil, let note = availabilityNote {
            Text(note)
                .font(.callout)
                .foregroundStyle(.secondary)
        } else if let result = save.result {
            Label(result, systemImage: save.resultIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(save.resultIsError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .lineLimit(3)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    /// Why «Aplicar» cannot save, in the words of keys rather than lighting.
    private var availabilityNote: String? {
        guard save.isByCable else { return tr("Conecta el cable para cambiar teclas") }
        return switch save.availability {
        case .ready: nil
        case .needsCable, .needsKeyboard: tr("Conecta el cable para cambiar teclas")
        case .reading: tr("Leyendo las teclas del teclado por el cable…")
        case .unsupported: tr("Este modelo no admite cambiar teclas por cable")
        case .referenceUnusable: save.referenceProblem ?? save.availability.note(via: .cable)
        case .saving, .identifying, .macrosUnreadable: save.availability.note(via: .cable)
        }
    }

    private func apply() {
        guard let draft, draft.hasChanges else { return }
        save.apply(draft.changes)
    }
}
#endif
