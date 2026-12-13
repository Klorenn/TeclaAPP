import Foundation

/// What a backup can put back on the keyboard by cable: layer 0 of the key map (`keymap-0`, 504
/// bytes) and the macro page (`macros`, only a page Tecla could have written, or 512 zeros, as
/// read: `MacroPage.read`). Receiver backups name and lay out both blocks as the cable does (PTM
/// §G.6), so either is accepted. Lighting and colours are never restored.
public struct RestoreSource: Equatable, Sendable {
    /// The model code of the keyboard the backup was read from (`ModelCode.hex`).
    public let code: String
    public let keymap: KeymapBlock?
    /// The page's 512 bytes as Tecla writes them (the firmware's marker cleared), only when
    /// `MacroPage.read` accepts the block.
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
        macros = blocks[macrosName].flatMap(MacroPage.read)?.bytes
        if blocks[macrosName] != nil, macros == nil { unusable.append(macrosName) }
        self.unusable = unusable
    }

    /// The macros as a page, for showing what would be restored.
    public var macroPage: MacroPage? { macros.flatMap(MacroPage.read) }

    public var hasAnything: Bool { keymap != nil || macros != nil }
}

/// A key a restore left as it was, and why.
public struct RestoreSkip: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        /// Fn now or in the reference map, or empty in the reference map: never changed.
        case locked
        /// A value Tecla does not write (not assignable, not the reference's own).
        case notWritable
        /// A macro the page will not have.
        case macroMissing
        /// A macro, while the page on the keyboard is not the backup's: the index could run
        /// another macro.
        case macroNotFromBackup
    }

    /// The key's entry in the block.
    public let index: Int
    public let reason: Reason

    public init(index: Int, reason: Reason) {
        self.index = index
        self.reason = reason
    }
}

/// What a restore by cable did. Both parts share the one backup made before the first write;
/// each part asked for has its receipt (with no backup when the keyboard already held it).
public struct RestoreReceipt: Equatable, Sendable {
    /// The backup of what the keyboard had before the restore; `nil` when nothing was written.
    public let backup: URL?
    public let macros: MacroSaveReceipt?
    public let keymap: KeymapSaveReceipt?
    /// Keys that differ from the backup but were left alone, ascending, with the reason.
    public let skips: [RestoreSkip]

    public init(backup: URL?, macros: MacroSaveReceipt?, keymap: KeymapSaveReceipt?, skips: [RestoreSkip]) {
        self.backup = backup
        self.macros = macros
        self.keymap = keymap
        self.skips = skips
    }

    /// The entries of `skips`.
    public var skipped: [Int] { skips.map(\.index) }

    public var wroteAnything: Bool { backup != nil }
}

/// How far one part of a restore got before it stopped.
public enum RestorePart: Equatable, Sendable {
    /// Not asked for, or the keyboard already held it: nothing to send.
    case unchanged
    /// Written and confirmed by the reread.
    case restored
    /// Sent (or being sent) but not confirmed: the keyboard may hold it, part of it, or not.
    case notConfirmed
    /// Not sent: the restore stopped before.
    case notSent
}

/// Why a restore was refused, or how it stopped.
public enum RestoreError: Error, Equatable, Sendable {
    /// The backup's model code is not the keyboard's on the cable. Nothing was sent.
    case otherKeyboard
    /// It stopped after the first write (a transport failure or a reread that differs): what
    /// each part reached, and the backup of what the keyboard had before the restore.
    case notCompleted(backup: URL, macros: RestorePart, keys: RestorePart)
}

extension KeymapPlan {
    /// The changes that put `backup` back over `fresh`: one per entry that differs, each only if
    /// `apply` would accept it on its own (assignable, the reference's own value, or a macro below
    /// `macroCount`, and not locked) and, for a macro (`03……`), only if `macrosFromBackup` (the
    /// page will be, or already is, the backup's own); the others are skipped with the reason,
    /// ascending. `fresh` must be plausible against `reference` (`implausibleBlock` otherwise).
    public static func restoring(_ backup: KeymapBlock, onto fresh: KeymapBlock, reference: KeymapBlock,
                                 macroCount: Int, macrosFromBackup: Bool)
        throws(KeymapError) -> (changes: [KeymapChange], skips: [RestoreSkip]) {
        try requirePlausible(fresh, reference: reference)
        var changes: [KeymapChange] = []
        var skips: [RestoreSkip] = []
        for index in backup.changedIndices(from: fresh) {
            let change = KeymapChange(index: index, action: backup[index], expected: fresh[index])
            do {
                _ = try apply([change], to: fresh, reference: reference, macroCount: macroCount)
                if backup[index].raw >> 24 == 0x03, !macrosFromBackup {
                    skips.append(RestoreSkip(index: index, reason: .macroNotFromBackup))
                } else {
                    changes.append(change)
                }
            } catch .locked {
                skips.append(RestoreSkip(index: index, reason: .locked))
            } catch .macroMissing {
                skips.append(RestoreSkip(index: index, reason: .macroMissing))
            } catch {
                skips.append(RestoreSkip(index: index, reason: .notWritable))
            }
        }
        return (changes, skips)
    }
}
