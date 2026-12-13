import AppKit
import SwiftUI
import TeclaKit

/// «Personalizado»: the per-key colours being painted, by the keyboard's own indices (0…125).
/// A drawn key finds its index through its key code and the keyboard's keymap (`KeyIndexMap`);
/// a key the keymap lacks cannot be painted.
struct PerKeyDraft: Equatable {
    /// «Pintar» puts the chosen colour; «Borrar» puts black.
    enum Tool: Hashable {
        case paint, erase
    }

    var colors: PerKeyColors

    /// The colour index of `key`, if the keyboard's keymap has it.
    static func index(of key: KeyCap, in map: KeyIndexMap?) -> Int? {
        key.keyCode.flatMap { map?.index(of: $0) }
    }

    /// A click on `key`, or a drag across it: always sets the colour (no toggling).
    mutating func apply(_ tool: Tool, color: KeyColor, to key: KeyCap, map: KeyIndexMap?) {
        guard let index = Self.index(of: key, in: map) else { return }
        colors = colors.with(index: index, color: tool == .paint ? color : .black)
    }

    /// «Pintar todas»: every drawn key the keymap has, so the keyboard looks like the drawing.
    mutating func paintAll(_ keys: [KeyCap], color: KeyColor, map: KeyIndexMap?) {
        for key in keys { apply(.paint, color: color, to: key, map: map) }
    }

    /// «Apagar todas»: the 126 indices black, drawn or not, like the HUB's reset (CPT §3).
    mutating func turnOffAll() {
        colors = .black
    }

    /// The colour of each drawn key that has an index, by its position in `keys`.
    func drawnColors(_ keys: [KeyCap], map: KeyIndexMap?) -> [Int: KeyColor] {
        var drawn: [Int: KeyColor] = [:]
        for (position, key) in keys.enumerated() {
            if let index = Self.index(of: key, in: map) { drawn[position] = colors[index] }
        }
        return drawn
    }
}

/// «Aplicar» as the window wires it to the model.
struct KeyboardSave {
    /// Where the lighting is saved: by cable (preferred) or by radio through the receiver.
    var link: SaveLink? = .cable
    var availability: CableSaveAvailability
    /// «Guardado y comprobado», or the error of the last save.
    var result: String?
    var resultIsError = false
    /// Grows by one with each confirmed save.
    var confirmedSaves = 0
    /// The first save of the run over `link` asks first.
    var needsConfirmation = true
    /// The user said yes to the question that spoke of this link: save over it, ask again (the
    /// link changed while the question was open) or nothing (`SaveConfirmations`).
    var confirm: @MainActor (SaveLink) -> SaveConfirmations.Answer = { .save($0) }
    /// Starts the save over the link given (the one the user saw); nothing is sent if it is
    /// another by then. The model runs it and keeps its task (`AppModel.saves`).
    var apply: @MainActor (LightingChange, KeyColor?, SaveLink) -> Void = { _, _, _ in }
    /// Why the lighting could not be read over the receiver yet, while «Aplicar» waits for it.
    var readError: String?
    /// «Personalizado»: also needs the keymap and the per-key colours read over `link`.
    var perKeyAvailability: CableSaveAvailability = .needsKeyboard
    /// Why the keymap or the per-key colours could not be read yet (tried again every 30 s by
    /// cable, every 5 min over the receiver).
    var perKeyReadError: String?
    /// Changes with each connection of `link` (by cable, also each identity): another keyboard,
    /// or the same one again.
    var connection = ""
    /// Starts the save of the per-key colours, switching the keyboard to «Personalizado» if needed.
    var applyPerKey: @MainActor (PerKeyColors, SaveLink) -> Void = { _, _ in }

    static let unavailable = KeyboardSave(link: nil, availability: .needsKeyboard)

    /// By radio: the confirmation and the notes say so.
    var isByRadio: Bool { link == .receiver }
}

/// «Iluminación»: the drawing animates the chosen effect; the colour preview (0x88) reaches the
/// keyboard only while its switch is on, and «Aplicar» saves after a backup, by cable or by
/// radio through the receiver. On «Personalizado» the drawing shows the key colours read over
/// that link and is painted with clicks and drags.
struct LightingView: View {
    let keys: [KeyCap]
    let keyboard: KeyboardModel?
    let saved: LightingSummary?
    /// The per-key colours read by cable (0x86), or confirmed by the last save.
    let savedPerKey: PerKeyColors?
    /// The keyboard's own index of each key (0x83), for the drawn layout.
    let keyMap: KeyIndexMap?
    /// State `.connected(_)` with a session.
    let canPreview: Bool
    let preview: PreviewController
    let save: KeyboardSave

    @State private var draft: LightingDraft
    @State private var perKey: PerKeyDraft
    @State private var tool = PerKeyDraft.Tool.paint
    @State private var confirming = false
    /// The link the open question speaks of: the one there was when it opened.
    @State private var asked: SaveLink?

    init(keys: [KeyCap], keyboard: KeyboardModel?, saved: LightingSummary?, savedPerKey: PerKeyColors? = nil,
         keyMap: KeyIndexMap? = nil, canPreview: Bool, preview: PreviewController, save: KeyboardSave = .unavailable) {
        self.keys = keys
        self.keyboard = keyboard
        self.saved = saved
        self.savedPerKey = savedPerKey
        self.keyMap = keyMap
        self.canPreview = canPreview
        self.preview = preview
        self.save = save
        _draft = State(initialValue: LightingDraft(saved: saved))
        _perKey = State(initialValue: PerKeyDraft(colors: savedPerKey ?? .black))
    }

    private var savedDraft: LightingDraft { LightingDraft(saved: saved) }
    private var savedPerKeyDraft: PerKeyDraft { PerKeyDraft(colors: savedPerKey ?? .black) }

    private var hasChanges: Bool {
        LightingDraft.hasChanges(draft, saved: saved, perKey: perKey.colors, savedPerKey: savedPerKey)
    }

    /// What «Aplicar» needs now: the per-key reads too on «Personalizado».
    private var availability: CableSaveAvailability {
        draft.isCustom ? save.perKeyAvailability : save.availability
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                KeyboardStage(keys: keys, lighting: draft.isCustom ? nil : draft, painting: painting, notes: stageNotes)
                SettingsCard(tr("Efecto")) { effectGrid }
                VStack(alignment: .leading, spacing: 8) {
                    SettingsCard { levels }
                    Label(saveExplanation, systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                if draft.showsColor { SettingsCard(tr("Color")) { colour } }
                // The receiver preview (0x88) lights every key one colour: nothing to show on
                // «Personalizado», where each key has its own.
                if !draft.isCustom { SettingsCard { previewSwitch } }
            }
            .padding(24)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .onChange(of: saved) { old, new in
            // Follow the keyboard while the user has not touched anything.
            if draft == LightingDraft(saved: old) { draft = LightingDraft(saved: new) }
        }
        .onChange(of: savedPerKey) { old, new in
            if perKey.colors == (old ?? .black) { perKey = PerKeyDraft(colors: new ?? .black) }
        }
        .onChange(of: save.connection) {
            // Painted for another connection: start again from what this keyboard holds.
            perKey = savedPerKeyDraft
        }
        .onChange(of: save.confirmedSaves) {
            // Saved and read back: the controls start again from the keyboard.
            draft = savedDraft
            perKey = savedPerKeyDraft
        }
        .onChange(of: draft.color) {
            if preview.isActive, !draft.isCustom { preview.start(color: draft.color.channels) }
        }
        .onChange(of: draft.isCustom) { _, custom in
            if custom { preview.stop() }
        }
        .onDisappear { preview.stop() }
    }

    /// How «Aplicar» saves, by the link it uses.
    private var saveExplanation: String {
        switch save.link {
        case .cable?:
            tr("Los cambios se ven en el dibujo. «Aplicar» los guarda en el teclado por el cable, después de hacer una copia de lo que tiene.")
        case .receiver?:
            tr("Los cambios se ven en el dibujo. «Aplicar» los guarda en el teclado por radio, a través del receptor, después de hacer una copia de lo que tiene.")
        case nil:
            tr("Los cambios se ven en el dibujo. «Aplicar» los guarda en el teclado por el cable o por el receptor, después de hacer una copia de lo que tiene.")
        }
    }

    // MARK: - Drawing

    private var stageNotes: [StageNote] {
        var notes: [StageNote] = []
        if KeyboardLayout.isApproximate(for: keyboard) {
            notes.append(StageNote(text: tr("Dibujo aproximado"), symbol: "info.circle"))
        }
        if draft.isCustom { return notes + customNotes }
        if saved == nil {
            notes.append(StageNote(text: tr("Sin datos del teclado: se muestra un ejemplo"), symbol: "questionmark.circle"))
        }
        if !EffectSimulator.simulatedEffects.contains(draft.effect) {
            notes.append(StageNote(text: tr("Efecto aproximado: se muestra con color fijo"), symbol: "wand.and.stars"))
        }
        if draft.effect == EffectSimulator.reactiveEffect {
            notes.append(StageNote(text: tr("Haz clic en una tecla para encenderla"), symbol: "hand.tap"))
        }
        return notes
    }

    /// «Personalizado»: how to paint, or why the drawing cannot be painted yet.
    private var customNotes: [StageNote] {
        guard keyMap != nil, savedPerKey != nil else {
            return switch save.perKeyAvailability {
            case .needsCable: [StageNote(text: tr("Conecta el cable para ver y pintar las teclas"), symbol: "cable.connector")]
            case .needsKeyboard: [StageNote(text: tr("Conecta el teclado por cable o por el receptor para ver y pintar las teclas"),
                                            symbol: "cable.connector")]
            case .unsupported: [StageNote(text: tr("Este modelo no admite colores por tecla"), symbol: "exclamationmark.triangle")]
            default: save.perKeyReadError.map {
                [StageNote(text: save.isByRadio
                               ? tr("No se pudieron leer los colores de las teclas: %@ Se vuelve a intentar cada 5 min.", $0)
                               : tr("No se pudieron leer los colores de las teclas: %@ Se vuelve a intentar cada 30 s.", $0),
                           symbol: "exclamationmark.triangle")]
            } ?? [StageNote(text: save.isByRadio ? tr("Leyendo los colores de las teclas por el receptor…")
                                                 : tr("Leyendo los colores de las teclas por el cable…"),
                            symbol: "hourglass")]
            }
        }
        var notes = [StageNote(text: tr("Haz clic en una tecla para pintarla; arrastra para pintar varias"),
                               symbol: "paintbrush.pointed")]
        if keys.contains(where: { PerKeyDraft.index(of: $0, in: keyMap) == nil }) {
            notes.append(StageNote(text: tr("Las teclas atenuadas no tienen luz propia en este teclado"), symbol: "circle.dashed"))
        }
        return notes
    }

    /// What the drawing shows and paints on «Personalizado», once the keymap and the keyboard's
    /// colours have been read (painting over colours not yet read would later overwrite them).
    private var painting: KeyPainting? {
        guard draft.isCustom, keyMap != nil, savedPerKey != nil else { return nil }
        return KeyPainting(colors: perKey.drawnColors(keys, map: keyMap)) { position in
            paint(at: position)
        }
    }

    /// Not while a save runs: the draft goes back to what it confirms.
    private var canPaint: Bool { keyMap != nil && savedPerKey != nil && save.perKeyAvailability != .saving }

    private func paint(at position: Int) {
        guard canPaint, keys.indices.contains(position) else { return }
        perKey.apply(tool, color: draft.color, to: keys[position], map: keyMap)
    }

    // MARK: - Effect

    private var effects: [Int] {
        var list = LightingSummary.knownEffects
        for extra in [saved?.effect, draft.effect].compactMap({ $0 }) where !list.contains(extra) {
            list.append(extra)
        }
        return list
    }

    private var effectGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
            ForEach(effects, id: \.self) { effect in
                EffectTile(name: LightingSummary.name(for: effect), symbol: Self.symbol(for: effect),
                           isSelected: draft.effect == effect, isSaved: saved?.effect == effect) {
                    draft.select(effect, saved: saved)
                }
            }
        }
    }

    private static func symbol(for effect: Int) -> String {
        switch effect {
        case 277: "paintpalette.fill"
        case 1: "lightbulb.fill"
        case 2: "lungs.fill"
        case 3: "rainbow"
        case 4: "bolt.fill"
        case 5: "cloud.rain.fill"
        case 7: "dot.radiowaves.left.and.right"
        case 8: "sparkles"
        case 10: "water.waves"
        case 11: "wind"
        case EffectSimulator.reactiveEffect: "hand.tap.fill"
        case 13: "waveform"
        case 15: "fanblades.fill"
        case 16: "water.waves.and.arrow.down"
        case 17: "camera.macro"
        case 0: "lightbulb.slash"
        default: "questionmark.circle"
        }
    }

    // MARK: - Brightness and speed

    @ViewBuilder private var levels: some View {
        if draft.isCustom {
            // The firmware ignores brightness and speed on «Personalizado».
            Label(tr("En Personalizado cada tecla guarda su propio color"), systemImage: "paintpalette")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            sliders
        }
    }

    private var sliders: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
            levelRow(tr("Brillo"), value: $draft.brightness, max: EffectSimulator.maxBrightness,
                     low: "sun.min", high: "sun.max", enabled: draft.usesBrightness)
            levelRow(tr("Velocidad"), value: $draft.speed, max: EffectSimulator.maxSpeed,
                     low: "tortoise", high: "hare", enabled: draft.usesSpeed)
        }
    }

    private func levelRow(_ title: String, value: Binding<Int>, max: Int, low: String, high: String,
                          enabled: Bool) -> some View {
        GridRow {
            Text(title)
                .gridColumnAlignment(.trailing)
            HStack(spacing: 10) {
                Image(systemName: low).foregroundStyle(.secondary).frame(width: 24)
                Slider(value: Binding(get: { Double(value.wrappedValue) },
                                      set: { value.wrappedValue = Int($0.rounded()) }),
                       in: 0...Double(max), step: 1)
                    .accessibilityLabel(title)
                    .accessibilityValue(tr("%ld de %ld", value.wrappedValue, max))
                Image(systemName: high).foregroundStyle(.secondary).frame(width: 24)
            }
            .disabled(!enabled)
            Text("\(value.wrappedValue)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 22, alignment: .trailing)
        }
    }

    // MARK: - Colour

    private struct Swatch: Identifiable {
        let name: String
        let color: KeyColor
        var id: String { name }
    }

    /// Named in `Localization.current`, so built on each use.
    private static var swatches: [Swatch] {
        [
            Swatch(name: tr("Rojo"), color: KeyColor(r: 255, g: 0, b: 0)),
            Swatch(name: tr("Naranja"), color: KeyColor(r: 255, g: 110, b: 0)),
            Swatch(name: tr("Amarillo"), color: KeyColor(r: 255, g: 210, b: 0)),
            Swatch(name: tr("Verde"), color: KeyColor(r: 0, g: 255, b: 0)),
            Swatch(name: tr("Turquesa"), color: KeyColor(r: 0, g: 230, b: 200)),
            Swatch(name: tr("Azul"), color: KeyColor(r: 0, g: 70, b: 255)),
            Swatch(name: tr("Morado"), color: KeyColor(r: 150, g: 0, b: 255)),
            Swatch(name: tr("Blanco"), color: KeyColor(r: 255, g: 255, b: 255)),
        ]
    }

    private var colour: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ForEach(Self.swatches) { swatch in
                    SwatchButton(name: swatch.name, color: swatch.color, isSelected: draft.color == swatch.color) {
                        pick(swatch.color)
                    }
                }
                Divider().frame(height: 22).padding(.horizontal, 6)
                ColorPicker(tr("Otro color"), selection: Binding(get: { Color(draft.color) },
                                                             set: { pick(KeyColor($0)) }),
                            supportsOpacity: false)
                    .labelsHidden()
                    .help(tr("Otro color"))
                Spacer(minLength: 16)
                if !draft.isCustom {
                    Toggle(tr("Multicolor"), isOn: $draft.multicolor)
                        .toggleStyle(.switch)
                }
            }
            if draft.isCustom { paintTools }
            Text(draft.isCustom
                 ? tr("Elige un color y haz clic en las teclas para pintarlas")
                 : !draft.savesColor
                 ? tr("Este efecto no guarda un color propio; el color elegido se usa en la vista previa.")
                 : draft.multicolor
                 ? tr("Con «Multicolor» cada tecla lleva su propio color; el color elegido se usa en la vista previa.")
                 : tr("Todo el teclado del color elegido."))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    /// «Pintar» or «Borrar» for clicks and drags, and the whole keyboard at once.
    private var paintTools: some View {
        HStack(spacing: 12) {
            Picker(tr("Herramienta"), selection: $tool) {
                Label(tr("Pintar"), systemImage: "paintbrush.pointed").tag(PerKeyDraft.Tool.paint)
                Label(tr("Borrar"), systemImage: "eraser").tag(PerKeyDraft.Tool.erase)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help(tr("Pintar pone el color elegido; Borrar deja la tecla en negro"))
            Spacer(minLength: 16)
            Button(tr("Pintar todas")) { perKey.paintAll(keys, color: draft.color, map: keyMap) }
                .help(tr("Pinta del color elegido todas las teclas del dibujo"))
            Button(tr("Apagar todas")) { perKey.turnOffAll() }
                .help(tr("Deja todas las teclas en negro"))
        }
        .disabled(!canPaint)
    }

    /// Choosing a colour means using it: «Multicolor» turns off.
    private func pick(_ color: KeyColor) {
        draft.color = color
        draft.multicolor = false
    }

    // MARK: - Live preview

    private var previewSwitch: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("Vista previa en el teclado"))
                    Text(canPreview
                         ? tr("Pinta todo el teclado del color elegido. Se apaga sola a los 60 s y no se guarda nada.")
                         : tr("Necesita el teclado conectado por el receptor."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 16)
                Toggle(tr("Vista previa en el teclado"), isOn: Binding(
                    get: { preview.isActive },
                    set: { $0 ? preview.start(color: draft.color.channels) : preview.stop() }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!canPreview && !preview.isActive)
            }
            if let note = preview.note {
                Label(note, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 12) {
            Button(tr("Deshacer")) {
                draft = savedDraft
                perKey = savedPerKeyDraft
            }
            .disabled(!hasChanges || availability == .saving)
            .help(tr("Vuelve los controles a lo leído del teclado; no cambia el teclado"))
            Spacer(minLength: 16)
            footerNote
            Button(tr("Aplicar")) {
                guard let link = save.link else { return }
                if save.needsConfirmation { ask(link) } else { apply(over: link) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(availability != .ready || !hasChanges)
            .help(draft.isCustom ? tr("Guarda en el teclado el color de cada tecla")
                                 : tr("Guarda en el teclado el efecto, el brillo, la velocidad y el color"))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .alert(asked == .receiver ? tr("%@ (experimental)", tr("¿Guardar en el teclado por radio?")) : tr("¿Guardar en el teclado?"),
               isPresented: $confirming) {
            Button(tr("Guardar")) { confirmed() }
            Button(tr("Cancelar"), role: .cancel) {}
        } message: {
            Text(confirmationText)
        }
    }

    /// Opens the question for a save over `link`; its texts stay those of that link.
    private func ask(_ link: SaveLink) {
        asked = link
        confirming = true
    }

    /// «Guardar» in the question. The yes only counts for the link the question spoke of: if the
    /// cable was plugged in or pulled out while it was open, nothing is saved and the question
    /// opens again with the text of the link there is now.
    private func confirmed() {
        guard let asked else { return }
        switch save.confirm(asked) {
        case .save(let link): apply(over: link)
        case .askAgain(let link): Task { @MainActor in ask(link) }  // once this one has closed
        case .unavailable: break
        }
    }

    /// What the first save of the run asks; by radio it says so, that a copy is made first, and
    /// that saving by radio has not been tried on a real keyboard yet.
    private var confirmationText: String {
        guard asked == .receiver else { return confirmationBody }
        return confirmationBody + "\n\n"
            + tr("Guardar por radio es experimental: todavía no se ha probado con un teclado real.")
    }

    private var confirmationBody: String {
        switch (draft.isCustom, asked == .receiver) {
        case (true, false):
            tr("Se guardarán en el teclado «Personalizado» y el color de cada tecla. Antes se hace una copia de lo que tiene ahora.")
        case (false, false):
            tr("Se guardará en el teclado el efecto, el brillo, la velocidad y el color. Antes se hace una copia de lo que tiene ahora.")
        case (true, true):
            tr("Se guardarán en el teclado «Personalizado» y el color de cada tecla por radio, a través del receptor, trozo a trozo, y después se vuelve a leer para comprobarlo. Antes se hace una copia de lo que tiene ahora. Mantén el teclado cerca del receptor y no lo apagues mientras tanto. No escribas con el teclado durante unos segundos, mientras se guarda.")
        case (false, true):
            tr("Se guardará en el teclado el efecto, el brillo, la velocidad y el color por radio, a través del receptor, trozo a trozo, y después se vuelve a leer para comprobarlo. Antes se hace una copia de lo que tiene ahora. Mantén el teclado cerca del receptor y no lo apagues mientras tanto. No escribas con el teclado durante unos segundos, mientras se guarda.")
        }
    }

    /// While saving, a spinner; then the result (kept even if the cable went away meanwhile,
    /// since an error says where the backup is); otherwise why «Aplicar» is off.
    @ViewBuilder private var footerNote: some View {
        if availability == .saving {
            ProgressView().controlSize(.small)
        }
        if availability == .saving || save.result == nil, let note = availability.note(via: noteLink, readError: readError) {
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

    /// The link the notes speak of.
    private var noteLink: SaveLink { save.link ?? .cable }

    /// The lighting's read error, only while it is the lighting itself that «Aplicar» waits for.
    private var readError: String? { save.availability == .reading ? save.readError : nil }

    private func apply(over link: SaveLink) {
        if draft.isCustom {
            save.applyPerKey(perKey.colors, link)
            return
        }
        save.apply(draft.change(saved: saved), draft.colorToSave, link)
    }
}

private struct EffectTile: View {
    let name: String
    let symbol: String
    let isSelected: Bool
    let isSaved: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .frame(width: 20)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                Text(name)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isSaved {
                    Circle()
                        .fill(.secondary)
                        .frame(width: 6, height: 6)
                        .help(tr("Efecto guardado en el teclado"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.16)) : AnyShapeStyle(.fill.quaternary)))
            .overlay(shape.strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 1.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(isSaved ? tr("Efecto guardado en el teclado") : "")
    }
}

private struct SwatchButton: View {
    let name: String
    let color: KeyColor
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color(color))
                .overlay(Circle().strokeBorder(.separator, lineWidth: 1))
                .frame(width: 22, height: 22)
                .padding(3)
                .overlay(Circle().strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension Color {
    init(_ key: KeyColor) {
        self.init(.sRGB, red: Double(key.r) / 255, green: Double(key.g) / 255, blue: Double(key.b) / 255)
    }
}

extension KeyColor {
    /// The colour in sRGB; wide-gamut picks are clamped to what the LEDs take.
    @MainActor init(_ color: Color) {
        let srgb = NSColor(color).usingColorSpace(.sRGB) ?? .black
        func channel(_ value: CGFloat) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
        self.init(r: channel(srgb.redComponent), g: channel(srgb.greenComponent), b: channel(srgb.blueComponent))
    }

    var channels: (UInt8, UInt8, UInt8) { (r, g, b) }
}
