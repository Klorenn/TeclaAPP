import TeclaKit

/// What «Restaurar…» in «Copias» will put back from one backup: the key map, the macros, or
/// both (only what the backup has in a form the library accepts), and how many keys would
/// change, worked out as the library's restore does (`KeymapPlan.restoring`).
struct RestoreChoice: Equatable {
    struct Preview: Equatable {
        /// Keys that would change.
        let changes: Int
        /// Keys that differ from the backup but would be left as they are.
        let skipped: Int
    }

    let source: RestoreSource
    var keys: Bool
    var macros: Bool

    init(source: RestoreSource) {
        self.source = source
        keys = source.keymap != nil
        macros = source.macros != nil
    }

    var offersKeys: Bool { source.keymap != nil }
    var offersMacros: Bool { source.macros != nil }
    /// The backup has a macro page Tecla cannot read: it is not offered.
    var macrosUnusable: Bool { source.unusable.contains(BackupStore.CableBlock.macros.rawValue) }
    var keysUnusable: Bool { source.unusable.contains(BackupStore.CableBlock.keymap.rawValue) }

    var restoresKeys: Bool { keys && offersKeys }

    /// The keyboard's own page is one Tecla cannot read: the library refuses to restore macros
    /// over it (keys alone are still restored).
    func macrosBlocked(macrosNow: MacroPageState) -> Bool { macrosNow == .unreadable }

    func restoresMacros(macrosNow: MacroPageState) -> Bool {
        macros && offersMacros && !macrosBlocked(macrosNow: macrosNow)
    }

    func canRestore(macrosNow: MacroPageState) -> Bool { restoresKeys || restoresMacros(macrosNow: macrosNow) }

    /// The backup was read from another model than the keyboard on the cable (`code`, its
    /// `ModelCode.hex`); unknown while the keyboard is not identified.
    func isOtherKeyboard(code: String?) -> Bool {
        guard let code else { return false }
        return code != source.code
    }

    /// How many keys a restore of the key map would change on `current` (layer 0 on the
    /// keyboard), with the macros the keyboard would have then: the backup's if they are
    /// restored too, otherwise `macrosNow`'s. `nil` when keys are not restored or it is not known.
    func keyPreview(current: KeymapBlock?, reference: KeymapBlock?, macrosNow: MacroPageState) -> Preview? {
        guard restoresKeys, let backup = source.keymap, let current, let reference else { return nil }
        let restoresMacros = restoresMacros(macrosNow: macrosNow)
        let macroCount = restoresMacros ? source.macroPage?.macros.count ?? 0 : macrosNow.page?.macros.count ?? 0
        // As the library decides: macro keys only over the backup's own page.
        let fromBackup = restoresMacros || (macrosNow.page != nil && macrosNow.page == source.macroPage)
        guard let plan = try? KeymapPlan.restoring(backup, onto: current, reference: reference, macroCount: macroCount,
                                                   macrosFromBackup: fromBackup)
        else { return nil }
        return Preview(changes: plan.changes.count, skipped: plan.skips.count)
    }
}
