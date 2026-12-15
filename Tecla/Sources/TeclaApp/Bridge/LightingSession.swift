import TeclaKit

/// «Iluminación» for the desktop window: the draft the person is editing (`LightingDraft` and
/// the per-key colours), kept in step with the keyboard exactly as the Mac's `LightingView`
/// does (its `onChange` handlers: `sync`), and saved through the same `KeyboardSave` the Mac's
/// view uses (`AppModel.lightingSave(preview:)`): the same gate, backup, reread and first-save
/// question. The question is not a dialog here: `asked` is it, and `state.confirm` shows it.
///
/// Each method that refuses returns why (for the reply) and changes nothing.
@MainActor
final class LightingSession {
    private let model: AppModel
    private let preview: PreviewController
    private let platform: AppDirectories.Platform

    private(set) var draft: LightingDraft
    private(set) var perKey: PerKeyDraft
    /// The link the open question speaks of (`state.confirm`), or `nil` with none open.
    private(set) var asked: SaveLink?

    /// What `sync` saw last, as SwiftUI keeps the old value for `onChange`.
    private var seenSaved: LightingSummary?
    private var seenSavedPerKey: PerKeyColors?
    private var seenConnection: String
    private var seenConfirmedSaves: Int

    init(model: AppModel, preview: PreviewController, platform: AppDirectories.Platform = .current) {
        self.model = model
        self.preview = preview
        self.platform = platform
        draft = LightingDraft(saved: model.savedLighting)
        perKey = PerKeyDraft(colors: model.savePerKey ?? .black)
        seenSaved = model.savedLighting
        seenSavedPerKey = model.savePerKey
        let save = model.lightingSave(preview: preview)
        seenConnection = save.connection
        seenConfirmedSaves = save.confirmedSaves
    }

    // MARK: - What the view reads

    /// «Aplicar» wired to the model, as the Mac's settings window builds it.
    var save: KeyboardSave { model.lightingSave(preview: preview) }
    var saved: LightingSummary? { model.savedLighting }
    var savedPerKey: PerKeyColors? { model.savePerKey }

    /// The model drawn: the receiver's when connected, otherwise the cable's.
    var keyboardModel: KeyboardModel? {
        if case .connected(let keyboard) = model.state { keyboard } else { model.cableModel }
    }

    /// The drawing (ANSI: the desktop app has no layout choice yet), with the modifiers named as
    /// on a PC off the Mac.
    var keys: [KeyCap] { Self.keys(for: keyboardModel, platform: platform) }

    /// Which colour index each drawn key lights, from the keyboard's keymap.
    var keyMap: KeyIndexMap? { model.saveKeyMaps[.ansi] }

    private var savedDraft: LightingDraft { LightingDraft(saved: saved) }
    private var savedPerKeyDraft: PerKeyDraft { PerKeyDraft(colors: savedPerKey ?? .black) }

    var hasChanges: Bool {
        LightingDraft.hasChanges(draft, saved: saved, perKey: perKey.colors, savedPerKey: savedPerKey)
    }

    /// What «Aplicar» needs now: the per-key reads too on «Personalizado».
    var availability: CableSaveAvailability {
        draft.isCustom ? save.perKeyAvailability : save.availability
    }

    /// Something to edit: a link that saves, with the lighting read through it.
    var isAvailable: Bool { save.link != nil && saved != nil }

    /// The effects offered: the known ones, then the saved and the chosen one if not among them.
    var effects: [Int] {
        var list = LightingSummary.knownEffects
        for extra in [saved?.effect, draft.effect].compactMap({ $0 }) where !list.contains(extra) {
            list.append(extra)
        }
        return list
    }

    /// Not while a save runs: the draft goes back to what it confirms.
    var canPaint: Bool { keyMap != nil && savedPerKey != nil && save.perKeyAvailability != .saving }

    /// «Guardar» can be pressed.
    var canSave: Bool { save.link != nil && availability == .ready && hasChanges && asked == nil }

    // MARK: - Following the keyboard (`LightingView`'s `onChange` handlers, in their order)

    func sync() {
        let save = save
        let saved = saved
        let savedPerKey = savedPerKey
        if saved != seenSaved {
            // Follow the keyboard while the user has not touched anything.
            if draft == LightingDraft(saved: seenSaved) { draft = LightingDraft(saved: saved) }
            seenSaved = saved
        }
        if savedPerKey != seenSavedPerKey {
            if perKey.colors == (seenSavedPerKey ?? .black) { perKey = PerKeyDraft(colors: savedPerKey ?? .black) }
            seenSavedPerKey = savedPerKey
        }
        if save.connection != seenConnection {
            // Painted for another connection: start again from what this keyboard holds.
            perKey = savedPerKeyDraft
            seenConnection = save.connection
        }
        if save.confirmedSaves != seenConfirmedSaves {
            // Saved and read back: the controls start again from the keyboard.
            draft = savedDraft
            perKey = savedPerKeyDraft
            seenConfirmedSaves = save.confirmedSaves
        }
    }

    // MARK: - Requests

    /// `lighting.select`: the effect, with the levels and colour the keyboard keeps for it.
    func select(_ effect: Int) -> String? {
        guard isAvailable else { return tr("La iluminación no está disponible ahora") }
        guard effects.contains(effect) else { return BridgeRefusal(id: nil, reason: .outOfRange).text }
        draft.select(effect, saved: saved)
        return nil
    }

    /// `lighting.set`. A colour chosen means using it: «Multicolor» turns off, as on the Mac,
    /// unless the same request sets it.
    func set(_ edit: BridgeCommand.LightingEdit) -> String? {
        guard isAvailable else { return tr("La iluminación no está disponible ahora") }
        if let brightness = edit.brightness { draft.brightness = brightness }
        if let speed = edit.speed { draft.speed = speed }
        if let color = edit.color {
            draft.color = color
            draft.multicolor = false
        }
        if let multicolor = edit.multicolor { draft.multicolor = multicolor }
        return nil
    }

    /// `lighting.paint`: the keys by their place in the drawing; all of them exist or nothing is
    /// painted. A key without its own light is left alone, as a click on it is on the Mac.
    func paint(_ ids: [Int], color: KeyColor) -> String? {
        guard isAvailable else { return tr("La iluminación no está disponible ahora") }
        guard canPaint else { return perKeyNote ?? tr("Los colores de las teclas todavía no se han leído.") }
        let keys = keys
        guard ids.allSatisfy(keys.indices.contains) else { return BridgeRefusal(id: nil, reason: .outOfRange).text }
        for id in ids {
            perKey.apply(color == .black ? .erase : .paint, color: color, to: keys[id], map: keyMap)
        }
        return nil
    }

    /// `lighting.revert`: «Deshacer».
    func revert() -> String? {
        guard availability != .saving else { return CableSaveAvailability.saving.note }
        draft = savedDraft
        perKey = savedPerKeyDraft
        return nil
    }

    /// `lighting.save`: «Aplicar». The first save of the run over a link opens the question and
    /// sends nothing; otherwise the save starts.
    func requestSave() -> String? {
        guard asked == nil else { return nil }  // the question is already open
        guard let link = save.link else { return CableSaveAvailability.needsKeyboard.note }
        guard availability == .ready else { return availability.note(via: link, readError: readError) }
        guard hasChanges else { return tr("Sin cambios") }
        if save.needsConfirmation { asked = link } else { apply(over: link) }
        return nil
    }

    /// `confirm.accept`: «Guardar» in the question. The yes only counts for the link the question
    /// spoke of: if it changed meanwhile, nothing is saved and the question is put again.
    func accept() {
        guard let asked else { return }
        switch save.confirm(asked) {
        case .save(let link):
            self.asked = nil
            apply(over: link)
        case .askAgain(let link):
            self.asked = link
        case .unavailable:
            self.asked = nil
        }
    }

    /// `confirm.cancel`.
    func cancel() {
        asked = nil
    }

    private func apply(over link: SaveLink) {
        if draft.isCustom {
            save.applyPerKey(perKey.colors, link)
            return
        }
        save.apply(draft.change(saved: saved), draft.colorToSave, link)
    }

    // MARK: - Texts (the Mac's, by the same keys)

    /// The lighting's read error, only while it is the lighting itself that «Aplicar» waits for.
    var readError: String? { save.availability == .reading ? save.readError : nil }

    /// Under the colour.
    var colorNote: String {
        draft.isCustom
            ? tr("Elige un color y haz clic en las teclas para pintarlas")
            : !draft.savesColor
            ? tr("Este efecto no guarda un color propio; el color elegido se usa en la vista previa.")
            : draft.multicolor
            ? tr("Con «Multicolor» cada tecla lleva su propio color; el color elegido se usa en la vista previa.")
            : tr("Todo el teclado del color elegido.")
    }

    /// Why the keys cannot be painted, or `nil` when they can.
    var perKeyNote: String? {
        let save = save
        guard keyMap != nil, savedPerKey != nil else {
            return switch save.perKeyAvailability {
            case .needsCable: tr("Conecta el cable para ver y pintar las teclas")
            case .needsKeyboard: tr("Conecta el teclado por cable o por el receptor para ver y pintar las teclas")
            case .unsupported: tr("Este modelo no admite colores por tecla")
            default: save.perKeyReadError.map {
                save.isByRadio
                    ? tr("No se pudieron leer los colores de las teclas: %@ Se vuelve a intentar cada 5 min.", $0)
                    : tr("No se pudieron leer los colores de las teclas: %@ Se vuelve a intentar cada 30 s.", $0)
            } ?? (save.isByRadio ? tr("Leyendo los colores de las teclas por el receptor…")
                                 : tr("Leyendo los colores de las teclas por el cable…"))
            }
        }
        return canPaint ? nil : save.perKeyAvailability.note(via: save.link ?? .cable)
    }

    /// Beside «Guardar»: why it cannot be pressed, or that saving by radio is experimental.
    var saveNote: String? {
        let link = save.link ?? .cable
        if availability != .ready { return availability.note(via: link, readError: readError) }
        return save.isByRadio ? tr("Guardar por radio es experimental: todavía no se ha probado con un teclado real.") : nil
    }

    /// The question's title, for the link it speaks of.
    var questionTitle: String {
        asked == .receiver ? tr("%@ (experimental)", tr("¿Guardar en el teclado por radio?")) : tr("¿Guardar en el teclado?")
    }

    /// What the first save of the run asks; by radio it says so, that a copy is made first, and
    /// that saving by radio has not been tried on a real keyboard yet.
    var questionMessage: String {
        let body = switch (draft.isCustom, asked == .receiver) {
        case (true, false):
            tr("Se guardarán en el teclado «Personalizado» y el color de cada tecla. Antes se hace una copia de lo que tiene ahora.")
        case (false, false):
            tr("Se guardará en el teclado el efecto, el brillo, la velocidad y el color. Antes se hace una copia de lo que tiene ahora.")
        case (true, true):
            tr("Se guardarán en el teclado «Personalizado» y el color de cada tecla por radio, a través del receptor, trozo a trozo, y después se vuelve a leer para comprobarlo. Antes se hace una copia de lo que tiene ahora. Mantén el teclado cerca del receptor y no lo apagues mientras tanto. No escribas con el teclado durante unos segundos, mientras se guarda.")
        case (false, true):
            tr("Se guardará en el teclado el efecto, el brillo, la velocidad y el color por radio, a través del receptor, trozo a trozo, y después se vuelve a leer para comprobarlo. Antes se hace una copia de lo que tiene ahora. Mantén el teclado cerca del receptor y no lo apagues mientras tanto. No escribas con el teclado durante unos segundos, mientras se guarda.")
        }
        guard asked == .receiver else { return body }
        return body + "\n\n" + tr("Guardar por radio es experimental: todavía no se ha probado con un teclado real.")
    }

    // MARK: - Drawing

    /// `KeyboardLayout`'s ANSI drawing; off the Mac the modifiers carry a PC's names.
    static func keys(for model: KeyboardModel?, platform: AppDirectories.Platform) -> [KeyCap] {
        let keys = KeyboardLayout.keys(for: model, physical: .ansi)
        guard platform != .macOS else { return keys }
        let system = platform == .windows ? "Win" : "Super"
        // A Mac's ⌃ ⌥ ⌘ sit where a PC has Ctrl, Win (Super on Linux) and Alt.
        let names: [String: String] = ["⌃": "Ctrl", "⌥": system, "⌘": "Alt"]
        return keys.map { key in names[key.label].map(key.relabeled) ?? key }
    }
}
