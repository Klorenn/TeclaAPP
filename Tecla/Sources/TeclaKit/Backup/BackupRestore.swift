import Foundation

/// What a backup can put back on the keyboard by cable: layer 0 of the key map (`keymap-0`, 504
/// bytes) and the macro page (`macros`, only a page Tecla could have written, or 512 zeros).
/// Receiver backups name and lay out both blocks as the cable does (PTM §G.6), so either is
/// accepted. Lighting and colours are never restored.
public struct RestoreSource: Equatable, Sendable {
    /// The model code of the keyboard the backup was read from (`ModelCode.hex`).
    public let code: String
    public let keymap: KeymapBlock?
    /// The page's 512 bytes, only when `MacroPage.parse` accepts them.
    public let macros: [UInt8]?
    /// Blocks the backup has but that cannot be restored (wrong size, or a page Tecla cannot read).
    public let unusable: [String]

    public init(manifest: BackupManifest, blocks: [String: [UInt8]]) {
        code = manifest.code
        var unusable: [String] = []
        let keymapName = BackupStore.CableBlock.keymap.rawValue
        let macrosName = BackupStore.CableBlock.macros.rawValue
        keymap = blocks[keymapName].flatMap(KeymapBlock.init)
        if blocks[keymapName] != nil, keymap == nil { unusable.append(keymapName) }
        macros = blocks[macrosName].flatMap { MacroPage.parse($0) != nil ? $0 : nil }
        if blocks[macrosName] != nil, macros == nil { unusable.append(macrosName) }
        self.unusable = unusable
    }

    /// The macros as a page, for showing what would be restored.
    public var macroPage: MacroPage? { macros.flatMap(MacroPage.parse) }

    public var hasAnything: Bool { keymap != nil || macros != nil }
}

/// What a restore by cable did: each part asked for has its receipt (with no backup when the
/// keyboard already held it), and the keys left as they were.
public struct RestoreReceipt: Equatable, Sendable {
    public let macros: MacroSaveReceipt?
    public let keymap: KeymapSaveReceipt?
    /// Key entries that differ from the backup but were left alone: locked (Fn, or empty in the
    /// reference map), a value Tecla does not write, or a macro the page will not have. Ascending.
    public let skipped: [Int]

    public init(macros: MacroSaveReceipt?, keymap: KeymapSaveReceipt?, skipped: [Int]) {
        self.macros = macros
        self.keymap = keymap
        self.skipped = skipped
    }

    public var wroteAnything: Bool { macros?.wroteAnything == true || keymap?.wroteAnything == true }
}

/// Why a restore was refused before anything was sent.
public enum RestoreError: Error, Equatable, Sendable {
    /// The backup's model code is not the keyboard's on the cable.
    case otherKeyboard
}

extension KeymapPlan {
    /// The changes that put `backup` back over `fresh`: one per entry that differs, each only if
    /// `apply` would accept it on its own (assignable, the reference's own value, or a macro below
    /// `macroCount`, and not locked); the others are `skipped`, ascending. `fresh` must be
    /// plausible against `reference` (`implausibleBlock` otherwise).
    public static func restoring(_ backup: KeymapBlock, onto fresh: KeymapBlock, reference: KeymapBlock,
                                 macroCount: Int) throws(KeymapError) -> (changes: [KeymapChange], skipped: [Int]) {
        try requirePlausible(fresh, reference: reference)
        var changes: [KeymapChange] = []
        var skipped: [Int] = []
        for index in backup.changedIndices(from: fresh) {
            let change = KeymapChange(index: index, action: backup[index], expected: fresh[index])
            if (try? apply([change], to: fresh, reference: reference, macroCount: macroCount)) != nil {
                changes.append(change)
            } else {
                skipped.append(index)
            }
        }
        return (changes, skipped)
    }
}
