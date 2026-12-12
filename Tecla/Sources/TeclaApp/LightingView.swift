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

    private static func clampBrightness(_ value: Int) -> Int { min(max(value, 0), EffectSimulator.maxBrightness) }
    private static func clampSpeed(_ value: Int) -> Int { min(max(value, 0), EffectSimulator.maxSpeed) }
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

    static let unavailable = CableSave(availability: .needsCable)
}

/// «Iluminación»: the drawing animates the chosen effect; the colour preview (0x88) reaches the
/// keyboard only while its switch is on, and «Aplicar» saves by cable after a backup.
struct LightingView: View {
    let keys: [KeyCap]
    let keyboard: KeyboardModel?
    let saved: LightingSummary?
    /// State `.connected(_)` with a session.
    let canPreview: Bool
    let preview: PreviewController
    let save: CableSave

    @State private var draft: LightingDraft
    @State private var confirming = false

    init(keys: [KeyCap], keyboard: KeyboardModel?, saved: LightingSummary?, canPreview: Bool,
         preview: PreviewController, save: CableSave = .unavailable) {
        self.keys = keys
        self.keyboard = keyboard
        self.saved = saved
        self.canPreview = canPreview
        self.preview = preview
        self.save = save
        _draft = State(initialValue: LightingDraft(saved: saved))
    }

    private var savedDraft: LightingDraft { LightingDraft(saved: saved) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                KeyboardStage(keys: keys, lighting: draft, notes: stageNotes)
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
        .onChange(of: save.confirmedSaves) {
            // Saved and read back: the controls start again from the keyboard.
            draft = savedDraft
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

    private var levels: some View {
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
                Toggle("Multicolor", isOn: $draft.multicolor)
                    .toggleStyle(.switch)
            }
            Text(!draft.savesColor
                 ? "Este efecto no guarda un color propio; el color elegido se usa en la vista previa."
                 : draft.multicolor
                 ? "Con «Multicolor» cada tecla lleva su propio color; el color elegido se usa en la vista previa."
                 : "Todo el teclado del color elegido.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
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
            Button("Deshacer") { draft = savedDraft }
                .disabled(draft == savedDraft || save.availability == .saving)
                .help("Vuelve los controles a lo leído del teclado; no cambia el teclado")
            Spacer(minLength: 16)
            footerNote
            Button("Aplicar") {
                if save.needsConfirmation { confirming = true } else { apply() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(save.availability != .ready || draft == savedDraft)
            .help("Guarda en el teclado el efecto, el brillo, la velocidad y el color")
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
            Text("Se guardará en el teclado el efecto, el brillo, la velocidad y el color. Antes se hace una copia de lo que tiene ahora.")
        }
    }

    /// While saving, a spinner; then the result (kept even if the cable went away meanwhile,
    /// since an error says where the backup is); otherwise why «Aplicar» is off.
    @ViewBuilder private var footerNote: some View {
        if save.availability == .saving {
            ProgressView().controlSize(.small)
        }
        if save.availability == .saving || save.result == nil, let note = save.availability.note {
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
