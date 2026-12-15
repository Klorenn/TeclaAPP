import TeclaKit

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

extension AppModel {
    /// «Aplicar» wired to the model; the receiver preview stops before the first send of a save
    /// (by cable, or over the receiver it shares). The Mac's «Iluminación» and the desktop
    /// window's bridge (`LightingSession`) both save through this.
    func lightingSave(preview: PreviewController) -> KeyboardSave {
        KeyboardSave(
            link: saveLink,
            availability: saveAvailability, result: saveResults.lightingResult?.text,
            resultIsError: saveResults.lightingResult?.isError == true,
            confirmedSaves: saveResults.confirmedSaves,
            needsConfirmation: saveNeedsConfirmation,
            confirm: { [self] asked in confirmSave(asked: asked) },
            apply: { [self, preview] change, color, link in
                startLightingSave(change, color: color, over: link) { await preview.stopAndWait() }
            },
            readError: saveReadError,
            perKeyAvailability: perKeySaveAvailability,
            perKeyReadError: savePerKeyReadError,
            connection: saveConnection,
            applyPerKey: { [self, preview] colors, link in
                startPerKeySave(colors, over: link) { await preview.stopAndWait() }
            })
    }
}
