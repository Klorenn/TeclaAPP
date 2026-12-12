import AppKit
import SwiftUI
import TeclaKit

/// What the «Iluminación» controls hold. The drawing and the preview use it; only «Aplicar»
/// saves it on the keyboard, by cable.
struct LightingDraft: Equatable {
    var effect: Int
    var brightness: Int
    var speed: Int
    var color: KeyColor
    var multicolor: Bool

    static let defaultColor = KeyColor(r: 255, g: 0, b: 0)

    /// The saved values; red when the colour is not known (multicolour, or no palette read).
    /// With no summary yet, an example (a still rainbow).
    init(saved: LightingSummary?) {
        effect = saved?.effect ?? 1
        brightness = Self.clampBrightness(saved?.brightness ?? EffectSimulator.maxBrightness)
        speed = Self.clampSpeed(saved?.speed ?? 2)
        color = saved?.color ?? Self.defaultColor
        multicolor = saved?.multicolor ?? true
    }

    /// Picks `effect` with the brightness, speed and colour the keyboard keeps for it, so that
    /// choosing an effect alone changes nothing else; values carry over when they are not known.
    mutating func select(_ effect: Int, saved: LightingSummary?) {
        self.effect = effect
        guard let levels = saved?.levels[effect] else { return }
        brightness = Self.clampBrightness(levels.brightness)
        speed = Self.clampSpeed(levels.speed)
        multicolor = levels.multicolor
        if let stored = levels.color { color = stored }
    }

    /// Brightness and speed mean nothing for «Apagado» and «Personalizado»; speed neither for «Estático».
    var usesBrightness: Bool { !LightingSettings.modesWithoutLevels.contains(effect) }
    var usesSpeed: Bool { usesBrightness && effect != 1 }
    /// The HUB hides the colour of these effects (PCH §7.4c).
    var showsColor: Bool { !LightingSummary.colorHiddenEffects.contains(effect) }
    /// «Apagado» and «Personalizado» keep no colour of their own: only bytes 9–10 are written.
    var savesColor: Bool { showsColor && usesBrightness }

    /// What «Aplicar» writes to the lighting block.
    var settings: LightingSettings {
        LightingSettings(mode: effect, brightness: brightness, speed: speed, multicolor: multicolor)
    }

    /// The colour «Aplicar» writes to the palette: only a single colour the effect keeps.
    var colorToSave: KeyColor? { savesColor && !multicolor ? color : nil }

    /// «Personalizado»: each key keeps its own colour, painted on the drawing.
    var isCustom: Bool { effect == LightingSettings.customMode }

    /// Whether «Aplicar» has something to save. On «Personalizado» only the effect and the key
    /// colours count (the firmware ignores brightness and speed there, and the colour chosen is
    /// only for painting); on any other effect every control counts and the key colours do not.
    static func hasChanges(_ draft: LightingDraft, saved: LightingSummary?, perKey: PerKeyColors,
                           savedPerKey: PerKeyColors?) -> Bool {
        guard draft.isCustom else { return draft != LightingDraft(saved: saved) }
        return draft.effect != saved?.effect || perKey != (savedPerKey ?? .black)
    }

    private static func clampBrightness(_ value: Int) -> Int { min(max(value, 0), EffectSimulator.maxBrightness) }
    private static func clampSpeed(_ value: Int) -> Int { min(max(value, 0), EffectSimulator.maxSpeed) }
}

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

/// Whether «Aplicar» can save by cable now.
enum CableSaveAvailability: Equatable {
    case ready, saving, needsCable, identifying, reading, unsupported

    /// Shown beside «Aplicar» when it cannot be used.
    var note: String? {
        switch self {
        case .ready: nil
        case .saving: "Guardando en el teclado…"
        case .needsCable: "Conecta el cable para guardar en el teclado"
        case .identifying: "Identificando el teclado por el cable…"
        case .reading: "Leyendo la iluminación del teclado por el cable…"
        case .unsupported: "Este modelo no admite guardar la iluminación por cable"
        }
    }
}

/// «Aplicar» as the window wires it to the model.
struct CableSave {
    var availability: CableSaveAvailability
    /// «Guardado y comprobado», or the error of the last save.
    var result: String?
    var resultIsError = false
    /// Grows by one with each confirmed save.
    var confirmedSaves = 0
    /// The first save of the run asks first.
    var needsConfirmation = true
    var confirm: @MainActor () -> Void = {}
    var apply: @MainActor (LightingSettings, KeyColor?) async -> Void = { _, _ in }
    /// «Personalizado»: also needs the keymap and the per-key colours read by cable.
    var perKeyAvailability: CableSaveAvailability = .needsCable
    /// Saves the per-key colours, switching the keyboard to «Personalizado» if needed.
    var applyPerKey: @MainActor (PerKeyColors) async -> Void = { _ in }

    static let unavailable = CableSave(availability: .needsCable)
}

/// «Iluminación»: the drawing animates the chosen effect; the colour preview (0x88) reaches the
/// keyboard only while its switch is on, and «Aplicar» saves by cable after a backup. On
/// «Personalizado» the drawing shows the key colours read by cable and is painted with clicks
/// and drags.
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
    let save: CableSave

    @State private var draft: LightingDraft
    @State private var perKey: PerKeyDraft
    @State private var tool = PerKeyDraft.Tool.paint
    @State private var confirming = false

    init(keys: [KeyCap], keyboard: KeyboardModel?, saved: LightingSummary?, savedPerKey: PerKeyColors? = nil,
         keyMap: KeyIndexMap? = nil, canPreview: Bool, preview: PreviewController, save: CableSave = .unavailable) {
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
                SettingsCard("Efecto") { effectGrid }
                VStack(alignment: .leading, spacing: 8) {
                    SettingsCard { levels }
                    Label("Los cambios se ven en el dibujo. «Aplicar» los guarda en el teclado por el cable, después de hacer una copia de lo que tiene.",
                          systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                if draft.showsColor { SettingsCard("Color") { colour } }
                SettingsCard { previewSwitch }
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
        .onChange(of: save.confirmedSaves) {
            // Saved and read back: the controls start again from the keyboard.
            draft = savedDraft
            perKey = savedPerKeyDraft
        }
        .onChange(of: draft.color) {
            if preview.isActive { preview.start(color: draft.color.channels) }
        }
        .onDisappear { preview.stop() }
    }

    // MARK: - Drawing

    private var stageNotes: [StageNote] {
        var notes: [StageNote] = []
        if KeyboardLayout.isApproximate(for: keyboard) {
            notes.append(StageNote(text: "Dibujo aproximado", symbol: "info.circle"))
        }
        if draft.isCustom { return notes + customNotes }
        if saved == nil {
            notes.append(StageNote(text: "Sin datos del teclado: se muestra un ejemplo", symbol: "questionmark.circle"))
        }
        if !EffectSimulator.simulatedEffects.contains(draft.effect) {
            notes.append(StageNote(text: "Efecto aproximado: se muestra con color fijo", symbol: "wand.and.stars"))
        }
        if draft.effect == EffectSimulator.reactiveEffect {
            notes.append(StageNote(text: "Haz clic en una tecla para encenderla", symbol: "hand.tap"))
        }
        return notes
    }

    /// «Personalizado»: how to paint, or why the drawing cannot be painted yet.
    private var customNotes: [StageNote] {
        guard keyMap != nil, savedPerKey != nil else {
            return switch save.perKeyAvailability {
            case .needsCable: [StageNote(text: "Conecta el cable para ver y pintar las teclas", symbol: "cable.connector")]
            case .unsupported: [StageNote(text: "Este modelo no admite colores por tecla", symbol: "exclamationmark.triangle")]
            default: [StageNote(text: "Leyendo los colores de las teclas por el cable…", symbol: "hourglass")]
            }
        }
        var notes = [StageNote(text: "Haz clic en una tecla para pintarla; arrastra para pintar varias",
                               symbol: "paintbrush.pointed")]
        if keys.contains(where: { PerKeyDraft.index(of: $0, in: keyMap) == nil }) {
            notes.append(StageNote(text: "Las teclas atenuadas no tienen luz propia en este teclado", symbol: "circle.dashed"))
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
            Label("En Personalizado cada tecla guarda su propio color", systemImage: "paintpalette")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            sliders
        }
    }

    private var sliders: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
            levelRow("Brillo", value: $draft.brightness, max: EffectSimulator.maxBrightness,
                     low: "sun.min", high: "sun.max", enabled: draft.usesBrightness)
            levelRow("Velocidad", value: $draft.speed, max: EffectSimulator.maxSpeed,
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
                    .accessibilityValue("\(value.wrappedValue) de \(max)")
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

    private static let swatches = [
        Swatch(name: "Rojo", color: KeyColor(r: 255, g: 0, b: 0)),
        Swatch(name: "Naranja", color: KeyColor(r: 255, g: 110, b: 0)),
        Swatch(name: "Amarillo", color: KeyColor(r: 255, g: 210, b: 0)),
        Swatch(name: "Verde", color: KeyColor(r: 0, g: 255, b: 0)),
        Swatch(name: "Turquesa", color: KeyColor(r: 0, g: 230, b: 200)),
        Swatch(name: "Azul", color: KeyColor(r: 0, g: 70, b: 255)),
        Swatch(name: "Morado", color: KeyColor(r: 150, g: 0, b: 255)),
        Swatch(name: "Blanco", color: KeyColor(r: 255, g: 255, b: 255)),
    ]

    private var colour: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ForEach(Self.swatches) { swatch in
                    SwatchButton(name: swatch.name, color: swatch.color, isSelected: draft.color == swatch.color) {
                        pick(swatch.color)
                    }
                }
                Divider().frame(height: 22).padding(.horizontal, 6)
                ColorPicker("Otro color", selection: Binding(get: { Color(draft.color) },
                                                             set: { pick(KeyColor($0)) }),
                            supportsOpacity: false)
                    .labelsHidden()
                    .help("Otro color")
                Spacer(minLength: 16)
                if !draft.isCustom {
                    Toggle("Multicolor", isOn: $draft.multicolor)
                        .toggleStyle(.switch)
                }
            }
            if draft.isCustom { paintTools }
            Text(draft.isCustom
                 ? "Elige un color y haz clic en las teclas para pintarlas"
                 : !draft.savesColor
                 ? "Este efecto no guarda un color propio; el color elegido se usa en la vista previa."
                 : draft.multicolor
                 ? "Con «Multicolor» cada tecla lleva su propio color; el color elegido se usa en la vista previa."
                 : "Todo el teclado del color elegido.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    /// «Pintar» or «Borrar» for clicks and drags, and the whole keyboard at once.
    private var paintTools: some View {
        HStack(spacing: 12) {
            Picker("Herramienta", selection: $tool) {
                Label("Pintar", systemImage: "paintbrush.pointed").tag(PerKeyDraft.Tool.paint)
                Label("Borrar", systemImage: "eraser").tag(PerKeyDraft.Tool.erase)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Pintar pone el color elegido; Borrar deja la tecla en negro")
            Spacer(minLength: 16)
            Button("Pintar todas") { perKey.paintAll(keys, color: draft.color, map: keyMap) }
                .help("Pinta del color elegido todas las teclas del dibujo")
            Button("Apagar todas") { perKey.turnOffAll() }
                .help("Deja todas las teclas en negro")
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
                    Text("Vista previa en el teclado")
                    Text(canPreview
                         ? "Pinta todo el teclado del color elegido. Se apaga sola a los 60 s y no se guarda nada."
                         : "Necesita el teclado conectado por el receptor.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 16)
                Toggle("Vista previa en el teclado", isOn: Binding(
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
            Button("Deshacer") {
                draft = savedDraft
                perKey = savedPerKeyDraft
            }
            .disabled(!hasChanges || availability == .saving)
            .help("Vuelve los controles a lo leído del teclado; no cambia el teclado")
            Spacer(minLength: 16)
            footerNote
            Button("Aplicar") {
                if save.needsConfirmation { confirming = true } else { apply() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(availability != .ready || !hasChanges)
            .help(draft.isCustom ? "Guarda en el teclado el color de cada tecla"
                                 : "Guarda en el teclado el efecto, el brillo, la velocidad y el color")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .alert("¿Guardar en el teclado?", isPresented: $confirming) {
            Button("Guardar") {
                save.confirm()
                apply()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(draft.isCustom
                 ? "Se guardarán en el teclado «Personalizado» y el color de cada tecla. Antes se hace una copia de lo que tiene ahora."
                 : "Se guardará en el teclado el efecto, el brillo, la velocidad y el color. Antes se hace una copia de lo que tiene ahora.")
        }
    }

    /// While saving, a spinner; then the result (kept even if the cable went away meanwhile,
    /// since an error says where the backup is); otherwise why «Aplicar» is off.
    @ViewBuilder private var footerNote: some View {
        if availability == .saving {
            ProgressView().controlSize(.small)
        }
        if availability == .saving || save.result == nil, let note = availability.note {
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

    private func apply() {
        if draft.isCustom {
            let colors = perKey.colors
            Task { await save.applyPerKey(colors) }
            return
        }
        let settings = draft.settings
        let color = draft.colorToSave
        Task { await save.apply(settings, color) }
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
                        .help("Efecto guardado en el teclado")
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
        .accessibilityHint(isSaved ? "Efecto guardado en el teclado" : "")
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
