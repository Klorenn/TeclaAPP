import AppKit
import SwiftUI
import TeclaKit

/// «Aplicar» in «Macros» as the window wires it to the model. Macro saves go by cable only.
struct MacroSave {
    /// Where the page shown comes from: only by cable can it be changed.
    var link: SaveLink? = .cable
    var availability: CableSaveAvailability
    /// «Guardado y comprobado», or the error of the last macro save.
    var result: String?
    var resultIsError = false
    /// Grows by one with each confirmed macro save.
    var confirmedSaves = 0
    /// The first macro save of the run asks first.
    var needsConfirmation = true
    /// The user said yes to that question: `false` if the save can no longer go by cable.
    var confirm: @MainActor () -> Bool = { true }
    /// Starts the save. The model runs it and keeps its task (`AppModel.saves`).
    var apply: @MainActor (MacroPage) -> Void = { _ in }
    /// Changes with each connection: another keyboard, or the same one again.
    var connection = ""
    /// Why the macro page could not be read by cable (`CableConnection.macroReadError`), and
    /// whether it is no longer tried on this connection (`macroReadStopped`).
    var readError: String?
    var readStopped = false

    static let unavailable = MacroSave(link: nil, availability: .needsCable)

    /// While the page is awaited and its last read failed: why, and whether it is tried again.
    var readNote: String? {
        guard availability == .reading, let readError else { return nil }
        return readStopped
            ? tr("No se pudieron leer las macros: %@ Desconecta el cable y vuelve a conectarlo para intentarlo de nuevo.", readError)
            : tr("No se pudieron leer las macros: %@ Se vuelve a intentar cada 30 s.", readError)
    }

    var isByCable: Bool { link == .cable }
}

/// «Macros»: the macros on the keyboard on the left (name and steps; «+» adds one at the end,
/// «−» removes the last), the one picked on the right (name, steps as press and release with
/// their waits, a key added from a menu, «Grabar» from the Mac's keyboard) and how many of the
/// page's bytes they use (`MacroPage.safeCapacity`). «Aplicar» saves the page by cable, after a backup.
struct MacrosView: View {
    /// The keyboard's macro page (by cable).
    let state: MacroPageState
    /// Layer 0 on the keyboard: a macro a key points at cannot be removed.
    let keymap: KeymapBlock?
    /// The Mac keyboard's layout, for recording keys by place.
    let physical: PhysicalLayout
    let save: MacroSave

    @State private var draft: MacroDraft?
    @State private var confirming = false
    @State private var recording: MacroRecording?
    /// Why recording stopped by itself, or that a key was left out.
    @State private var recordNote: String?

    /// `draft`: a draft to start from instead of the page as it is (for captures).
    init(state: MacroPageState, keymap: KeymapBlock?, physical: PhysicalLayout, save: MacroSave = .unavailable,
         draft: MacroDraft? = nil) {
        self.state = state
        self.keymap = keymap
        self.physical = physical
        self.save = save
        _draft = State(initialValue: draft ?? state.page.map { MacroDraft(base: $0) })
    }

    /// Changes can be made now (they are saved with «Aplicar» once it is ready).
    private var canEdit: Bool { save.isByCable && save.availability != .saving && draft != nil }

    var body: some View {
        Group {
            if let draft, !draft.items.isEmpty {
                editor(draft)
            } else {
                placeholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .onChange(of: state) { follow() }
        .onChange(of: save.connection) {
            stopRecording()
            draft = state.page.map { MacroDraft(base: $0) }
        }
        .onChange(of: save.confirmedSaves) {
            // Saved and read back: start again from the keyboard, on the same macro.
            draft = state.page.map { MacroDraft(base: $0, selection: draft?.selection) }
        }
        .onChange(of: canEdit) { if !canEdit { stopRecording() } }
        // What the recording publishes (`MacroRecording`): it holds nothing of this view.
        .onChange(of: recording?.events) { takeRecordedSteps() }
        .onChange(of: recording?.leftOut) {
            if recording?.leftOut == true, recordNote == nil {
                recordNote = tr("Se dejó fuera una tecla que las macros no pueden guardar (por ejemplo, ⌘ derecho o la tecla junto a ⇧ izquierdo).")
            }
        }
        .onChange(of: recording?.isFull) {
            guard recording?.isFull == true else { return }
            recordNote = tr("La grabación se detuvo: no caben más pasos en los %ld bytes.", MacroPage.safeCapacity)
            stopRecording()
        }
        .onChange(of: recording?.ended) {
            guard recording?.ended == true else { return }
            takeRecordedSteps()
            recording = nil
        }
        .onDisappear { stopRecording() }
    }

    /// A new value from the keyboard: the draft moves onto it, keeping the edits that still hold
    /// (`MacroDraft.following`); it waits while the page is not known. A recording stops first.
    private func follow() {
        if draft?.base != state.page { stopRecording() }
        draft = MacroDraft.following(draft, state: state)
    }

    // MARK: - States without macros

    /// No cable, not read yet, a page Tecla cannot read, or no macros yet.
    @ViewBuilder private var placeholder: some View {
        if state == .unreadable {
            ContentUnavailableView(tr("Este teclado tiene macros que Tecla no sabe leer. No las tocará."),
                                   systemImage: "exclamationmark.triangle")
        } else if draft != nil {
            ContentUnavailableView {
                Label(tr("Sin macros"), systemImage: "record.circle")
            } description: {
                Text(tr("Una macro repite unas pulsaciones de teclas al pulsar una sola tecla. Créala aquí, pulsa «Aplicar» y después asígnala a una tecla en «Teclas»."))
            } actions: {
                Button(tr("Crear macro")) { draft?.add() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canEdit)
            }
        } else if let note = unavailableNote {
            ContentUnavailableView {
                Label(note.text, systemImage: note.symbol)
            } description: {
                if save.isByCable, save.availability == .reading, save.readNote == nil { ProgressView().controlSize(.small) }
            }
        }
    }

    /// Why there is no page to show.
    private var unavailableNote: (text: String, symbol: String)? {
        if !save.isByCable { return (tr("Conecta el cable para cambiar macros"), "cable.connector") }
        if let note = save.readNote { return (note, "exclamationmark.triangle") }
        return switch save.availability {
        case .unsupported: (tr("Este modelo no admite cambiar macros por cable"), "exclamationmark.triangle")
        case .needsCable, .needsKeyboard: (tr("Conecta el cable para cambiar macros"), "cable.connector")
        default: (tr("Leyendo las macros del teclado por el cable…"), "hourglass")
        }
    }

    // MARK: - Editor

    private func editor(_ draft: MacroDraft) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !save.isByCable {
                    Label(tr("Conecta el cable para cambiar macros"), systemImage: "cable.connector")
                        .foregroundStyle(.secondary)
                }
                HStack(alignment: .top, spacing: 16) {
                    SettingsCard(tr("Macros")) { macroList(draft) }
                        .frame(width: 240)
                    SettingsCard(tr("Macro elegida")) {
                        if let selected = draft.selection, draft.items.indices.contains(selected) {
                            macroEditor(selected, in: draft)
                        } else {
                            Text(tr("Elige una macro de la lista"))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 120)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: List

    private func macroList(_ draft: MacroDraft) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 2) {
                ForEach(draft.items.indices, id: \.self) { index in listRow(index, draft.items[index], in: draft) }
            }
            Divider()
            HStack(spacing: 4) {
                Button {
                    self.draft?.add()
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 16, height: 16)
                }
                .disabled(!canEdit || !draft.canAdd || recording != nil)
                .help(draft.canAdd ? tr("Añade una macro al final") : tr("Caben %ld macros como mucho", MacroPage.maxMacros))
                .accessibilityLabel(tr("Añade una macro al final"))
                Button {
                    self.draft?.removeLast()
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 16, height: 16)
                }
                .disabled(!canEdit || draft.keyUsingLast(keymap: keymap) != nil || recording != nil)
                .help(draft.keyUsingLast(keymap: keymap) != nil
                      ? tr("Una tecla usa la última macro; cámbiala en «Teclas» antes de quitarla.")
                      : tr("Quita la última macro; solo se puede quitar la última"))
                .accessibilityLabel(tr("Quita la última macro; solo se puede quitar la última"))
                Spacer()
            }
            .buttonStyle(.borderless)
        }
    }

    private func listRow(_ index: Int, _ item: MacroDraft.Item, in draft: MacroDraft) -> some View {
        let isSelected = draft.selection == index
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return Button {
            guard recording == nil else { return }
            self.draft?.selection = index
        } label: {
            HStack(spacing: 8) {
                Text(item.name.isEmpty ? "—" : item.name)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(tr("Pasos: %ld", item.events.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.16)) : AnyShapeStyle(.clear)))
            .overlay(shape.strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: The macro picked

    private func macroEditor(_ macro: Int, in draft: MacroDraft) -> some View {
        let item = draft.items[macro]
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(tr("Nombre"))
                        .foregroundStyle(.secondary)
                    TextField(tr("Nombre"), text: Binding(get: { item.name },
                                                          set: { self.draft?.rename(macro, to: $0) }))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 140)
                        .disabled(!canEdit || recording != nil)
                }
                if !draft.nameIsValid(macro) {
                    Label(Self.nameRule, systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }
            steps(macro, item, in: draft)
            HStack(spacing: 10) {
                addKeyMenu(macro)
                    .disabled(!canEdit || recording != nil || draft.eventCapacity(of: macro) - 4 * item.events.count < 8)
                Spacer()
                recordButton(macro, in: draft)
            }
            if let recordNote {
                Label(recordNote, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            usage(draft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func steps(_ macro: Int, _ item: MacroDraft.Item, in draft: MacroDraft) -> some View {
        if item.events.isEmpty {
            Text(recording != nil ? tr("Pulsa las teclas que quieres grabar…")
                                   : tr("Sin pasos todavía: añade una tecla o grábalas."))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 80)
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(item.events.indices, id: \.self) { step in
                        stepRow(step, item.events[step], macro: macro, in: draft)
                        if step < item.events.count - 1 { Divider() }
                    }
                }
            }
            .frame(maxHeight: 300)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stepRow(_ step: Int, _ event: MacroEvent, macro: Int, in draft: MacroDraft) -> some View {
        let editable = canEdit && recording == nil
        return HStack(spacing: 8) {
            Text("\(step + 1)")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .frame(width: 22, alignment: .trailing)
            Image(systemName: event.down ? "arrow.down.circle" : "arrow.up.circle")
                .foregroundStyle(.secondary)
            Text(Self.label(event))
                .lineLimit(1)
            Spacer(minLength: 8)
            // Text, so every keystroke reaches the draft: «Aplicar» never sends a wait other
            // than the one shown (a number field only commits on Return or losing focus).
            TextField(tr("Espera"), text: Binding(get: { draft.delayText(at: step, in: macro) }, set: { text in
                self.draft?.setDelayText(text, at: step, in: macro)
            }))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 80)
                .overlay {
                    if MacroDraft.parseDelay(draft.delayText(at: step, in: macro)) == nil {
                        RoundedRectangle(cornerRadius: 5).strokeBorder(.red, lineWidth: 1)
                    }
                }
                .disabled(!editable)
                .help(tr("Espera tras este paso, en milisegundos (de %ld a %ld)",
                         Int(MacroEvent.minDelay), Int(MacroEvent.maxDelay)))
            Text(verbatim: "ms")
                .foregroundStyle(.secondary)
            Button {
                self.draft?.move(step, by: -1, in: macro)
            } label: {
                Image(systemName: "chevron.up")
            }
            .disabled(!editable || !draft.canMove(step, by: -1, in: macro))
            .help(tr("Sube este paso"))
            .accessibilityLabel(tr("Sube este paso"))
            Button {
                self.draft?.move(step, by: 1, in: macro)
            } label: {
                Image(systemName: "chevron.down")
            }
            .disabled(!editable || !draft.canMove(step, by: 1, in: macro))
            .help(tr("Baja este paso"))
            .accessibilityLabel(tr("Baja este paso"))
            Button {
                self.draft?.removePair(at: step, in: macro)
            } label: {
                Image(systemName: "minus.circle")
            }
            .disabled(!editable)
            .help(tr("Quita esta pulsación y su suelta"))
            .accessibilityLabel(tr("Quita esta pulsación y su suelta"))
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
    }

    /// «Pulsar ⇧ Mayús», «Soltar A».
    nonisolated static func label(_ event: MacroEvent) -> String {
        let name = keyName(event.kind, code: event.code)
        return event.down ? tr("Pulsar %@", name) : tr("Soltar %@", name)
    }

    /// The key's name as «Teclas» writes it (`KeyActionText`). Modifier codes are the library's
    /// (`MacroEvent.modifierCodes`, HID order: E0 ⌃ … E3 ⌘, E4…E6 the right ones), each the
    /// keymap's modifier bit of the same place.
    nonisolated static func keyName(_ kind: MacroEvent.Kind, code: UInt8) -> String {
        switch kind {
        case .key: KeyActionText.label(.key(usage: code))
        case .modifier:
            if let bit = MacroEvent.modifierCodes.firstIndex(of: code) {
                KeyActionText.label(.modifier(bits: 1 << UInt8(bit)))
            } else {
                KeyActionText.label(.key(usage: code))
            }
        }
    }

    /// «Añadir tecla»: the keys a macro can press, grouped as in «Teclas».
    private func addKeyMenu(_ macro: Int) -> some View {
        Menu {
            ForEach(Self.addableGroups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.keys, id: \.code) { key in
                        Button(Self.keyName(key.kind, code: key.code)) {
                            draft?.addPress(key.kind, code: key.code, to: macro)
                        }
                    }
                }
            }
        } label: {
            Label(tr("Añadir tecla"), systemImage: "plus")
        }
        .fixedSize()
        .help(tr("Añade una pulsación y su suelta al final"))
    }

    struct AddableKey {
        let kind: MacroEvent.Kind
        let code: UInt8
    }

    /// `KeyActionText.groups` narrowed to the keys and modifiers the library writes in a macro.
    nonisolated static var addableGroups: [(title: String, keys: [AddableKey])] {
        KeyActionText.groups.compactMap { entry in
            let keys: [AddableKey] = entry.actions.compactMap { action in
                switch action {
                case .key(let usage) where MacroEvent.keyCodes.contains(usage):
                    AddableKey(kind: .key, code: usage)
                case .modifier(let bits) where bits.nonzeroBitCount == 1:
                    MacroEvent.modifierCodes.indices.contains(bits.trailingZeroBitCount)
                        ? AddableKey(kind: .modifier, code: MacroEvent.modifierCodes[bits.trailingZeroBitCount]) : nil
                default: nil
                }
            }
            return keys.isEmpty ? nil : (entry.group.title, keys)
        }
    }

    // MARK: Recording

    private func recordButton(_ macro: Int, in draft: MacroDraft) -> some View {
        Group {
            if recording != nil {
                Button {
                    stopRecording()
                } label: {
                    Label(tr("Detener"), systemImage: "stop.circle")
                }
                .help(tr("Termina la grabación"))
            } else {
                Button {
                    startRecording(macro, in: draft)
                } label: {
                    Label(tr("Grabar"), systemImage: "record.circle")
                }
                .disabled(!canEdit || draft.eventCapacity(of: macro) < 8)
                .help(tr("Graba lo que pulses en el teclado del Mac en lugar de los pasos de esta macro; se detiene con «Detener»"))
            }
        }
    }

    private func startRecording(_ macro: Int, in draft: MacroDraft) {
        recordNote = nil
        let recorder = MacroRecorder(physical: physical, capacity: draft.eventCapacity(of: macro))
        let session = MacroRecording(macro: macro, previous: draft.items[macro].events, recorder: recorder)
        // Only with a window to stop on when it stops being key: never a capture with no
        // automatic end.
        guard let window = NSApp.keyWindow else {
            recordNote = tr("Haz clic en la ventana de Tecla y vuelve a pulsar «Grabar».")
            return
        }
        self.draft?.setEvents([], in: macro)
        recording = session
        session.start(in: window)
    }

    /// The steps recorded so far into the draft (the macro's own if stopped before any key).
    private func takeRecordedSteps() {
        guard let recording, let events = recording.events else { return }
        draft?.setEvents(events.isEmpty ? recording.previous : events, in: recording.macro)
    }

    private func stopRecording() {
        guard let recording else { return }
        recording.stop()
        takeRecordedSteps()
        self.recording = nil
    }

    // MARK: - Bytes

    private func usage(_ draft: MacroDraft) -> some View {
        let used = draft.usedBytes
        let capacity = MacroPage.safeCapacity
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(tr("%ld de %ld bytes", used, capacity))
                    .monospacedDigit()
                    .foregroundStyle(used > capacity ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .fixedSize()
                ProgressView(value: Double(min(used, capacity)), total: Double(capacity))
                    .tint(used > capacity ? .red : .accentColor)
            }
            if MacroPage.safeCapacity < MacroPage.byteCount {
                Text(tr("Por ahora caben %ld bytes, hasta comprobar en un teclado real que puede usar los %ld.",
                        MacroPage.safeCapacity, MacroPage.byteCount))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.callout)
    }

    // MARK: - Footer

    private var problem: MacroDraft.Problem? { draft?.problem(keymap: keymap) }

    private var footer: some View {
        HStack(spacing: 12) {
            Button(tr("Deshacer")) {
                stopRecording()
                draft?.discard()
            }
            .disabled(!canEdit || draft?.hasChanges != true)
            .help(tr("Vuelve las macros a lo leído del teclado; no cambia el teclado"))
            Spacer(minLength: 16)
            footerNote
            Button(tr("Aplicar")) {
                if save.needsConfirmation { confirming = true } else { apply() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!save.isByCable || save.availability != .ready || draft?.canSave(keymap: keymap) != true
                      || recording != nil)
            .help(tr("Guarda las macros en el teclado"))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .alert(tr("%@ (experimental)", tr("¿Guardar las macros en el teclado?")), isPresented: $confirming) {
            Button(tr("Guardar")) { if save.confirm() { apply() } }
            Button(tr("Cancelar"), role: .cancel) {}
        } message: {
            Text(tr("Se guardarán las macros en el teclado, por el cable, y después se vuelve a leer para comprobarlo. Antes se hace una copia de lo que tiene ahora.")
                 + "\n\n"
                 + tr("Las macros son experimentales: todavía no se han probado con un teclado real. «Restaurar…» en «Copias» vuelve a poner las de una copia."))
        }
    }

    /// While saving, a spinner; a problem of the draft; then the result; otherwise why «Aplicar» is off.
    @ViewBuilder private var footerNote: some View {
        if save.availability == .saving {
            ProgressView().controlSize(.small)
        }
        if save.availability != .saving, draft?.hasChanges == true, let problem {
            Label(text(for: problem), systemImage: "exclamationmark.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
        } else if save.availability == .saving || save.result == nil, let note = availabilityNote {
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

    private func text(for problem: MacroDraft.Problem) -> String {
        let name = { (macro: Int) in
            self.draft.flatMap { $0.items.indices.contains(macro) ? $0.items[macro].name : nil } ?? ""
        }
        return switch problem {
        case .badName: Self.nameRule
        case .noSteps(let macro): tr("La macro «%@» no tiene pasos todavía.", name(macro))
        case .badDelay(let macro, let step):
            tr("La espera del paso %ld de «%@» tiene que ser un número de %ld a %ld ms.",
               step + 1, name(macro), Int(MacroEvent.minDelay), Int(MacroEvent.maxDelay))
        case .tooLong(let used): tr("Las macros ocupan %ld bytes y, por ahora, caben %ld.", used, MacroPage.safeCapacity)
        case .inUse(let macro):
            tr("Una tecla apunta a la macro %ld y así cambiaría lo que hace; cambia esa tecla en «Teclas» antes.", macro + 1)
        case .refused(let error): Self.text(for: error)
        }
    }

    /// The other reasons the library refuses a page, said before saving (not «No se ha escrito nada»).
    private static func text(for error: MacroError) -> String {
        switch error {
        case .notLast: tr("Así una macro cambiaría de lugar; solo se puede quitar la última y sin mover las demás.")
        case .badName: nameRule
        case .tooManyMacros: tr("Caben %ld macros como mucho", MacroPage.maxMacros)
        case .unbalanced: tr("En una macro, cada tecla pulsada se suelta después, y solo una vez.")
        default: ErrorText.message(for: error)
        }
    }

    /// The name rule, with the library's own limit.
    private static var nameRule: String {
        tr("De 1 a %ld caracteres sin acentos, distinto en cada macro", Macro.maxNameLength)
    }

    /// Why «Aplicar» cannot save, in the words of macros.
    private var availabilityNote: String? {
        guard save.isByCable else { return tr("Conecta el cable para cambiar macros") }
        return switch save.availability {
        case .ready: nil
        case .needsCable, .needsKeyboard: tr("Conecta el cable para cambiar macros")
        case .reading: save.readNote ?? tr("Leyendo las macros del teclado por el cable…")
        case .unsupported: tr("Este modelo no admite cambiar macros por cable")
        case .saving, .identifying, .referenceUnusable, .macrosUnreadable: save.availability.note(via: .cable)
        }
    }

    private func apply() {
        guard let draft, draft.canSave(keymap: keymap), let page = try? draft.page() else { return }
        save.apply(page)
    }
}

/// A local key monitor while «Grabar» is on: key downs (not auto-repeats), key ups and modifier
/// changes go to `MacroRecorder` and are kept from the window (no ⌘W, no space on a button). It
/// never uses a global monitor, so it needs no permission and hears nothing outside Tecla. It
/// stops when told, when the window it started in stops being key, or when the recording is full.
///
/// It publishes what it recorded (`events`, `leftOut`, `isFull`, `ended`) for the view to take,
/// and holds no closure of the view: the view keeps it in its state, so a closure back to the
/// view would be a cycle and this `deinit` (the monitor's last backstop) would never run. The
/// monitor and the observer capture it weakly.
@MainActor @Observable
final class MacroRecording {
    let macro: Int
    /// The macro's steps before recording: they stay if it stops before any key.
    let previous: [MacroEvent]
    /// The steps so far, with whatever is still held released at the end; `nil` before any key.
    private(set) var events: [MacroEvent]?
    /// A key the library cannot write was left out.
    private(set) var leftOut = false
    /// A press did not fit: nothing more is taken, and the view stops it.
    private(set) var isFull = false
    /// It stopped by itself: the window stopped being key.
    private(set) var ended = false
    @ObservationIgnored private var recorder: MacroRecorder
    // Also removed in `deinit`, which is not on the main actor: both calls may be made from any thread.
    @ObservationIgnored nonisolated(unsafe) private var monitor: Any?
    @ObservationIgnored nonisolated(unsafe) private var observer: (any NSObjectProtocol)?

    init(macro: Int, previous: [MacroEvent], recorder: MacroRecorder) {
        self.macro = macro
        self.previous = previous
        self.recorder = recorder
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Starts listening while `window` is key.
    func start(in window: NSWindow) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            // Local monitors run on the main thread. While recording, every key event is kept.
            let kept = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return false }
                self.handle(event)
                return true
            }
            return kept ? nil : event
        }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.stop()
                self.ended = true
            }
        }
    }

    private func handle(_ event: NSEvent) {
        let outcome: MacroRecorder.Outcome
        switch event.type {
        case .keyDown:
            guard !event.isARepeat else { return }
            outcome = recorder.key(event.keyCode, down: true, at: event.timestamp)
        case .keyUp:
            outcome = recorder.key(event.keyCode, down: false, at: event.timestamp)
        case .flagsChanged:
            outcome = recorder.flagsChanged(event.keyCode, flags: event.modifierFlags.rawValue, at: event.timestamp)
        default:
            return
        }
        guard outcome != .ignored else { return }
        events = recorder.events(endingAt: event.timestamp)
        if outcome == .leftOut { leftOut = true }
        if outcome == .full { isFull = true }
    }

    /// Ends the recording: whatever is still held is released now.
    func stop() {
        guard monitor != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        events = recorder.events(endingAt: ProcessInfo.processInfo.systemUptime)
    }
}
