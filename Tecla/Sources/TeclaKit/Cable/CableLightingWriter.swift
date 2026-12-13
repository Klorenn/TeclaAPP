import Foundation

/// Monotonic time for the cable rules, injectable so tests get exact timestamps.
public protocol CableClock: Sendable {
    /// Time since an arbitrary fixed origin.
    func now() -> Duration
    func sleep(for duration: Duration) async throws
}

public struct ContinuousCableClock: CableClock {
    private let origin = ContinuousClock.now

    public init() {}

    public func now() -> Duration { ContinuousClock.now - origin }
    public func sleep(for duration: Duration) async throws { try await Task.sleep(for: duration) }
}

/// Waits of the cable rules (PCH §3.3, §3.6; brief «Reglas de cable»). The 3 s GET limit is the
/// transport's.
public struct CableTiming: Sendable {
    /// At least this long between the starts of two SETs (the HUB's queue waits 30 ms).
    public var setGap: Duration
    /// Before each write and before the reread after a write (the HUB's 100 ms debounce).
    public var writeSettle: Duration
    /// No key held and this long since the last key event before any SET.
    public var idleRequired: Duration
    /// How long to wait for that before giving up with `.userTyping`.
    public var idleGiveUp: Duration

    public init(setGap: Duration, writeSettle: Duration, idleRequired: Duration, idleGiveUp: Duration) {
        self.setGap = setGap
        self.writeSettle = writeSettle
        self.idleRequired = idleRequired
        self.idleGiveUp = idleGiveUp
    }

    public static let standard = CableTiming(setGap: .milliseconds(30), writeSettle: .milliseconds(100),
                                             idleRequired: .milliseconds(400), idleGiveUp: .seconds(10))
}

/// What a save by cable did.
public struct CableSaveReceipt: Equatable, Sendable {
    /// The backup made before the first write; `nil` when the keyboard already held it all, so
    /// nothing was backed up or written.
    public let backup: URL?
    /// The lighting block and palette as read back after the writes (as read, with no writes).
    public let lighting: CableLighting
    /// The per-key colours as read back (or read), for a per-key save.
    public let perKey: PerKeyColors?

    public init(backup: URL?, lighting: CableLighting, perKey: PerKeyColors?) {
        self.backup = backup
        self.lighting = lighting
        self.perKey = perKey
    }

    public var wroteAnything: Bool { backup != nil }
}

/// What a keymap save by cable did.
public struct KeymapSaveReceipt: Equatable, Sendable {
    /// The backup made before the write; `nil` when the keyboard already held every change, so
    /// nothing was backed up or written.
    public let backup: URL?
    /// Layer 0 as read back after the write (as read, with no write).
    public let keymap: KeymapBlock

    public init(backup: URL?, keymap: KeymapBlock) {
        self.backup = backup
        self.keymap = keymap
    }

    public var wroteAnything: Bool { backup != nil }
}

/// What a macro save by cable did.
public struct MacroSaveReceipt: Equatable, Sendable {
    /// The backup made before the write; `nil` when the keyboard already held the page, so
    /// nothing was backed up or written.
    public let backup: URL?
    /// The page as read back after the write (as read, with no write).
    public let page: MacroPage

    public init(backup: URL?, page: MacroPage) {
        self.backup = backup
        self.page = page
    }

    public var wroteAnything: Bool { backup != nil }
}

/// A lighting block and palette as the keyboard holds them.
public struct CableLighting: Equatable, Sendable {
    public let block: [UInt8]
    public let palette: [UInt8]

    public init(block: [UInt8], palette: [UInt8]) {
        self.block = block
        self.palette = palette
    }
}

/// Talks to the keyboard over its cable, one call at a time in call order. Every frame passes
/// `CableSafetyGate` with the identity read on this connection (one writer per connection),
/// SETs are ≥ 30 ms apart, and each GET follows its SET at once, without retries. Nothing is
/// sent while the user types, up to and including the first write of a save: from there on a
/// save never waits for, or gives up on, the typing (it would leave the keyboard half-written),
/// and keeps only the 30 ms gap and the 100 ms settle times.
///
/// Saving (`apply`) is read, back up, modify, write, reread: 0x84 and 0x8A; if anything changes,
/// a backup of both (channel `cable`, never overwriting); 100 ms, 0x04; 100 ms, 0x0A only for a
/// single colour that fits the palette; 100 ms, 0x84 and 0x8A again, compared byte by byte with
/// what was written.
///
/// Saving per-key colours (`applyPerKey`) is one save in the same turn: 0x86, 0x84 and 0x8A; if
/// anything changes, one backup of the three; if the keyboard is not on «Personalizado», the
/// lighting save above to mode 277; ≥ 30 ms, 0x06 with the 378 bytes; 100 ms, 0x86 again,
/// compared byte by byte.
///
/// Saving the keymap (`applyKeymap`, layer 0 only) is: 0x85 (how many macros exist); 0x83; the
/// plan from that fresh read (`KeymapPlan`); if anything changes, 0x84 and 0x8A and one backup
/// of the four blocks; ≥ 30 ms, 0x03 with the whole block (PTM §H.1); 100 ms, 0x83 again,
/// compared on the 504 bytes.
///
/// Saving the macros (`applyMacros`) is: 0x85, refused if that page is neither empty nor one
/// Tecla could have written; 0x83, refused if a key uses a macro that would go or move
/// (`MacroPlan`); 0x84 and 0x8A and one backup of the four blocks; ≥ 30 ms, 0x05 with the page
/// (PTM §H.2); 100 ms, 0x85 again, compared on the 512 bytes.
///
/// Restoring (`restore`) is a macro save, then a keymap save, each as above.
public actor CableLightingWriter {
    public private(set) var identity: Identity?
    /// SETs handed to the transport on this connection.
    private var setsStarted = 0
    /// While the writes of a save run: `setsStarted` when they began. The typing is checked only
    /// before the first of them.
    private var writesBegan: Int?
    public var model: KeyboardModel? { identity.flatMap { ModelCatalog.model(for: $0.code) } }
    /// The identified model shares the F99 Pro's effect list and block layout.
    public var canWriteLighting: Bool { model.map(CableSafetyGate.writableModels.contains) ?? false }

    private let transport: any CableTransport
    private let idle: any KeyIdleProvider
    let backups: BackupStore
    private let timing: CableTiming
    private let clock: any CableClock

    private var lastSetAt: Duration?
    /// When the last SET or GET finished.
    private var lastDoneAt: Duration?
    // FIFO of callers: `busy` while one runs, the others wait here in order.
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    private static let idlePoll = Duration.milliseconds(50)

    public init(transport: any CableTransport, idle: any KeyIdleProvider, backups: BackupStore,
                timing: CableTiming = .standard, clock: any CableClock = ContinuousCableClock()) {
        self.transport = transport
        self.idle = idle
        self.backups = backups
        self.timing = timing
        self.clock = clock
    }

    /// Reads the model code (`0x82`). Lighting reads and writes need a listed model from here.
    public func identify() async throws -> Identity {
        try await acquire()
        defer { release() }
        let data = try await exchange(.identity, length: 6)
        guard let found = Identity.fromCable(data) else { throw CableError.unexpectedReply(command: 0x82) }
        identity = found
        return found
    }

    /// Battery level and charging (`0x87`), once identified as a model in the catalog (the gate
    /// refuses it before, with nothing sent).
    public func readBattery() async throws -> BatteryStatus {
        try await readBatteryReply().status
    }

    /// The same read, with the two raw data bytes `[level, flags]` for the diagnostics.
    public func readBatteryReply() async throws -> (status: BatteryStatus, raw: [UInt8]) {
        try await acquire()
        defer { release() }
        let data = try await exchange(.battery, length: 2)
        guard let status = BatteryStatus.fromCable(data) else { throw CableError.unexpectedReply(command: 0x87) }
        return (status, Array(data.prefix(2)))
    }

    /// The lighting block (0x84) and the palette (0x8A), for a listed model only.
    public func read() async throws -> (block: [UInt8], palette: [UInt8]) {
        try await acquire()
        defer { release() }
        try requireWritableModel()
        let current = try await readLighting()
        return (current.block, current.palette)
    }

    /// The per-key colours of «Personalizado» (0x86), for a listed model only.
    public func readPerKey() async throws -> PerKeyColors {
        try await acquire()
        defer { release() }
        try requireWritableModel()
        return try await readPerKeyColors()
    }

    /// The 504 bytes of layer 0 of the keymap (0x83), for a listed model only, to know which key
    /// each colour index lights (`KeyIndexMap.parse(_:physical:)`) and what a key does.
    public func readKeymap() async throws -> [UInt8] {
        try await readKeymapRaw().block
    }

    /// The same read, with the 6 bytes a keymap write would send back after the block: reply
    /// bytes 512–517 when the reply has them, zeros when it is shorter than 518 (PTM §C.2).
    public func readKeymapRaw() async throws -> (block: [UInt8], tail: [UInt8]) {
        try await acquire()
        defer { release() }
        try requireWritableModel()
        return try await readKeymapWithTail()
    }

    /// The 512 bytes of the macro page (0x85), for a listed model only (`MacroPage.parse`,
    /// `MacroPage.isEmpty`).
    public func readMacros() async throws -> [UInt8] {
        try await acquire()
        defer { release() }
        try requireWritableModel()
        return try await exchange(.readMacros, length: CableRequest.macroPageLength)
    }

    /// Saves `changes` to layer 0 of the keymap. `reference` is the reference map of this model
    /// code (`KeymapReference`), for what may be written back and what is locked. With nothing to
    /// change, nothing is backed up or written (only the 0x85 and 0x83 reads happen) and the
    /// receipt has no backup.
    ///
    /// Nothing is written unless: the identity read by cable is a listed model; the 0x85 and 0x83
    /// replies are sound; `KeymapPlan` accepts the changes against that fresh read, with the
    /// number of macros of the page just read (none if it is not a page Tecla can read)
    /// (`KeymapError` otherwise, with nothing more sent); and the backup (lighting, palette,
    /// `keymap-0`, `macros`) was saved.
    ///
    /// One frame, sent once. Giving up on the user's typing before it is `notSavedWhileTyping`.
    /// Once the 0x03 has been handed to the transport the reread always runs, even if the
    /// caller's task is cancelled meanwhile: a difference is `writeNotConfirmed(mismatch: true)`,
    /// any other failure `writeNotConfirmed(mismatch: false)`.
    public func applyKeymap(_ changes: [KeymapChange], reference: KeymapBlock) async throws -> KeymapSaveReceipt {
        try await acquire()
        defer { release() }
        do {
            return try await saveKeymap(changes, reference: reference)
        } catch CableError.userTyping {
            throw CableError.notSavedWhileTyping  // after the write it would be `writeNotConfirmed`
        }
    }

    /// The checks, the backup and the write of `applyKeymap`: 0x85 (how many macros exist), 0x83,
    /// `KeymapPlan`, 0x84 and 0x8A, one backup, then `writeKeymapConfirmed`.
    private func saveKeymap(_ changes: [KeymapChange], reference: KeymapBlock) async throws -> KeymapSaveReceipt {
        let (identity, model) = try requireWritableModel()
        let macros = try await exchange(.readMacros, length: CableRequest.macroPageLength)
        let macroCount = MacroPage.read(macros)?.macros.count ?? 0  // a page Tecla cannot read: none
        let read = try await readKeymapWithTail()
        guard let fresh = KeymapBlock(read.block) else { throw CableError.unexpectedReply(command: 0x83) }
        let planned: KeymapBlock
        do {
            planned = try KeymapPlan.apply(changes, to: fresh, reference: reference, macroCount: macroCount)
        } catch .nothingToChange {
            return KeymapSaveReceipt(backup: nil, keymap: fresh)  // the keyboard already holds it, as just read
        }
        let lighting = try await readLighting()
        let folder = try backUp(lighting, perKey: nil, keymap: fresh, macros: macros, identity: identity, model: model)
        let confirmed = try await confirming(backup: folder) {
            try await writeKeymapConfirmed(planned, tail: read.tail, backup: folder)
        }
        return KeymapSaveReceipt(backup: folder, keymap: confirmed)
    }

    /// The only place a `.writeKeymap` frame is built (`keymapWriteIsBuiltOnlyBySaveKeymap`
    /// checks it). Its callers (`saveKeymap`, `restore`) have run `KeymapPlan` on the block read in
    /// the same turn and saved the backup: ≥ 30 ms after the last SET, the 0x03 once (PTM §H.1);
    /// then, in a task the caller's cancellation does not reach, 100 ms and the 0x83 reread,
    /// compared on the 504 bytes (`writeNotConfirmed(mismatch: true)` on a difference).
    private func writeKeymapConfirmed(_ planned: KeymapBlock, tail: [UInt8], backup folder: URL) async throws -> KeymapBlock {
        try await send(.writeKeymap(block: planned.bytes, tail: tail))  // no debounce
        // From here the frame may be on the keyboard.
        let reread = try await Task {
            try await self.exchange(.readKeymap, length: CableRequest.keymapLength, settle: self.timing.writeSettle)
        }.value
        guard reread == planned.bytes else { throw CableError.writeNotConfirmed(backup: folder, mismatch: true) }
        return planned
    }

    /// Saves `page` as the keyboard's macro page. With the page already there, nothing is backed
    /// up or written (only the 0x85 read happens) and the receipt has no backup.
    ///
    /// Nothing is written unless: the identity read by cable is a listed model; the page read
    /// (0x85) is empty or one Tecla could have written, the firmware's marker aside
    /// (`MacroPage.read`; `MacroError.unreadablePage` otherwise, with nothing more sent); layer 0
    /// read (0x83) has an Fn entry and, given `reference`, is plausible against it
    /// (`KeymapError.implausibleBlock`), so the keys that use macros can be trusted; no key uses a
    /// macro that would go, move or start to exist, and only the last macro is deleted
    /// (`MacroPlan.check`); and the backup (lighting, palette, `keymap-0`, `macros`) was saved.
    ///
    /// One frame, sent once, like `applyKeymap`: giving up on the typing before it is
    /// `notSavedWhileTyping`; once the 0x05 has been handed to the transport the reread always
    /// runs, and a difference other than the firmware's marker is `writeNotConfirmed(mismatch: true)`.
    public func applyMacros(_ page: MacroPage, reference: KeymapBlock? = nil) async throws -> MacroSaveReceipt {
        try await acquire()
        defer { release() }
        do {
            return try await saveMacros(page, reference: reference)
        } catch CableError.userTyping {
            throw CableError.notSavedWhileTyping  // after the write it would be `writeNotConfirmed`
        }
    }

    /// The checks, the backup and the write of `applyMacros`.
    private func saveMacros(_ page: MacroPage, reference: KeymapBlock?) async throws -> MacroSaveReceipt {
        let (identity, model) = try requireWritableModel()
        let current = try await exchange(.readMacros, length: CableRequest.macroPageLength)
        guard let old = MacroPage.read(current) else { throw MacroError.unreadablePage }
        guard page != old else { return MacroSaveReceipt(backup: nil, page: old) }  // already there
        let read = try await readKeymapWithTail()
        let keymap = try Self.trustedKeymap(read.block, reference: reference)
        try MacroPlan.check(page, replacing: old, keymap: keymap)
        let lighting = try await readLighting()
        let folder = try backUp(lighting, perKey: nil, keymap: keymap, macros: current, identity: identity, model: model)
        let confirmed = try await confirming(backup: folder) {
            try await writeMacrosConfirmed(page, backup: folder)
        }
        return MacroSaveReceipt(backup: folder, page: confirmed)
    }

    /// Layer 0 as read, if it can be trusted to say which keys use macros: 504 bytes with an Fn
    /// entry and, given `reference`, plausible against it (`KeymapPlan.implausibleIndices`).
    private static func trustedKeymap(_ bytes: [UInt8], reference: KeymapBlock?) throws -> KeymapBlock {
        guard let keymap = KeymapBlock(bytes) else { throw CableError.unexpectedReply(command: 0x83) }
        if let reference {
            try KeymapPlan.requirePlausible(keymap, reference: reference)
        } else if !keymap.hasFn {
            throw KeymapError.implausibleBlock(indices: [])
        }
        return keymap
    }

    /// The only place a 0x05 frame is built (`macroWriteIsBuiltOnlyBySaveMacros` checks it). Its
    /// callers (`saveMacros`, `restore`) have checked the page and the keys on what they read in
    /// the same turn and saved the backup: ≥ 30 ms after the last SET, the 0x05 once with the
    /// page as Tecla writes it (zeros at 126–127); then, in a task the caller's cancellation does
    /// not reach, 100 ms and the 0x85 reread. It is confirmed when it is the page, the firmware's
    /// `5A A5` at 126–127 aside (`MacroPage.withoutMarker`); anything else is
    /// `writeNotConfirmed(mismatch: true)`.
    private func writeMacrosConfirmed(_ page: MacroPage, backup folder: URL) async throws -> MacroPage {
        let bytes = page.bytes
        try await send(.writeMacros(bytes))  // no debounce
        // From here the frame may be on the keyboard.
        let reread = try await Task {
            try await self.exchange(.readMacros, length: CableRequest.macroPageLength, settle: self.timing.writeSettle)
        }.value
        guard MacroPage.withoutMarker(reread) == bytes else { throw CableError.writeNotConfirmed(backup: folder, mismatch: true) }
        return page
    }

    /// Puts back a backup's macro page (`macros`, when `restoresMacros`) and key map (`keymap`, if
    /// given) in one turn, with every check before the first write and one backup. Lighting is
    /// never touched.
    ///
    /// 1. 0x85 and 0x83. Refused, with nothing more sent, when: `macros` (to restore) or the page
    ///    on the keyboard is not one Tecla can read (`MacroError.unreadablePage`; checked on
    ///    `macros` before anything is sent); the map read has no Fn or is not plausible against
    ///    `reference` (`KeymapError.implausibleBlock`); a key the restore does not put back would
    ///    be left using a macro that goes, moves or starts to exist (`MacroError.inUse`).
    /// 2. The key map plan: `KeymapPlan.restoring` with the number of macros the page will have,
    ///    and macro keys only when the macros come from this backup (restored now, or the page on
    ///    the keyboard is already `macros`); the others are in `skips`.
    /// 3. If anything changes: 0x84, 0x8A, one backup of what the keyboard has; then the 0x05 and
    ///    its reread, then the 0x03 and its reread (macros first, so a restored key finds its
    ///    macro). After the first write nothing waits for the typing or stops on cancellation;
    ///    only a transport failure or a reread that differs stops it, as
    ///    `RestoreError.notCompleted` with what each part reached and that one backup.
    public func restore(keymap: KeymapBlock?, macros: [UInt8]?, restoresMacros: Bool,
                        reference: KeymapBlock) async throws -> RestoreReceipt {
        try await acquire()
        defer { release() }
        do {
            return try await restoreBoth(keymap: keymap, macros: macros, restoresMacros: restoresMacros, reference: reference)
        } catch CableError.userTyping {
            throw CableError.notSavedWhileTyping  // only before the first write
        }
    }

    /// How far each part of the running restore got.
    private var restoreParts: (macros: RestorePart, keys: RestorePart) = (.unchanged, .unchanged)

    private func writeRestoredKeymap(_ planned: KeymapBlock, tail: [UInt8], backup folder: URL) async throws {
        restoreParts.keys = .notConfirmed
        _ = try await writeKeymapConfirmed(planned, tail: tail, backup: folder)
        restoreParts.keys = .restored
    }

    private func restoreBoth(keymap: KeymapBlock?, macros: [UInt8]?, restoresMacros: Bool,
                             reference: KeymapBlock) async throws -> RestoreReceipt {
        let (identity, model) = try requireWritableModel()
        let backupPage = try macros.map { bytes throws -> MacroPage in
            guard let page = MacroPage.read(bytes) else { throw MacroError.unreadablePage }
            return page
        }
        let page = restoresMacros ? backupPage : nil
        // 1. Reads and every check.
        let current = try await exchange(.readMacros, length: CableRequest.macroPageLength)
        let old = MacroPage.read(current)
        if page != nil, old == nil { throw MacroError.unreadablePage }
        let read = try await readKeymapWithTail()
        let fresh = try Self.trustedKeymap(read.block, reference: reference)
        let macroCount = (page ?? old)?.macros.count ?? 0
        let macrosFromBackup = page != nil || (old != nil && old == backupPage)
        var planned = fresh
        var skips: [RestoreSkip] = []
        if let keymap {
            let plan = try KeymapPlan.restoring(keymap, onto: fresh, reference: reference, macroCount: macroCount,
                                                macrosFromBackup: macrosFromBackup)
            skips = plan.skips
            if !plan.changes.isEmpty {
                planned = try KeymapPlan.apply(plan.changes, to: fresh, reference: reference, macroCount: macroCount)
            }
        }
        let writesMacros = page.map { $0 != old } ?? false
        if let page, let old, writesMacros {
            // Keys put back from the backup only need their macro on the new page.
            let restored = keymap.map { keymap in
                Set((0..<KeymapBlock.entryCount).filter { planned[$0].raw == keymap[$0].raw })
            } ?? []
            try MacroPlan.checkRestore(page, replacing: old, keymap: planned, restored: restored)
        }
        let writesKeymap = planned != fresh
        let unchangedKeymap = keymap.map { _ in KeymapSaveReceipt(backup: nil, keymap: fresh) }
        let unchangedMacros = page.map { page in MacroSaveReceipt(backup: nil, page: old ?? page) }
        guard writesMacros || writesKeymap else {
            return RestoreReceipt(backup: nil, macros: unchangedMacros, keymap: unchangedKeymap, skips: skips)
        }
        // 2. One backup, then the writes.
        let lighting = try await readLighting()
        let folder = try backUp(lighting, perKey: nil, keymap: fresh, macros: current, identity: identity, model: model)
        restoreParts = (writesMacros ? .notSent : .unchanged, writesKeymap ? .notSent : .unchanged)
        let target = planned
        let tail = read.tail
        do {
            try await confirming(backup: folder) { () async throws -> Void in
                if let page, writesMacros {
                    restoreParts.macros = .notConfirmed
                    _ = try await writeMacrosConfirmed(page, backup: folder)
                    restoreParts.macros = .restored
                }
                guard writesKeymap else { return }
                // After a first write, the key map goes too, whatever happens to the caller.
                if writesMacros {
                    try await Task { try await self.writeRestoredKeymap(target, tail: tail, backup: folder) }.value
                } else {
                    try await writeRestoredKeymap(target, tail: tail, backup: folder)
                }
            }
        } catch CableError.writeNotConfirmed {
            throw RestoreError.notCompleted(backup: folder, macros: restoreParts.macros, keys: restoreParts.keys)
        }
        return RestoreReceipt(backup: folder,
                              macros: writesMacros ? page.map { MacroSaveReceipt(backup: folder, page: $0) } : unchangedMacros,
                              keymap: writesKeymap ? KeymapSaveReceipt(backup: folder, keymap: planned) : unchangedKeymap,
                              skips: skips)
    }

    /// Saves `change` (and, for a single colour, `color` in slot 0 of the mode's palette group).
    /// 0x04 is sent only if the block changes and 0x0A only if the palette changes; with nothing to
    /// change, nothing is backed up or written (only the reads happen) and the receipt has no
    /// backup.
    ///
    /// Nothing is written unless: the identity read by cable is a listed model; the effect is in
    /// the F99 Pro list; the levels given are 0…9 and 0…4 (a `nil` level keeps the stored byte);
    /// the block read has the marker and a mode whose entry fits; the palette read is 483 bytes;
    /// and the backup was saved. Only the bytes of PCH §6.3 and §7.9.4 change. The palette is
    /// written only when `color` is given, the change is single colour, the mode has levels (not
    /// 0, 19, 275, 277) and `21·mode + 2 < 483`; the reread palette is compared only then.
    ///
    /// Giving up on the user's typing before anything was written is `notSavedWhileTyping`.
    public func apply(_ change: LightingChange, color: (UInt8, UInt8, UInt8)?) async throws -> CableSaveReceipt {
        try await acquire()
        defer { release() }
        do {
            return try await save(change, color: color)
        } catch CableError.userTyping {
            throw CableError.notSavedWhileTyping  // after a write it would be `writeNotConfirmed`
        }
    }

    /// `apply` with every level given.
    public func apply(_ settings: LightingSettings, color: (UInt8, UInt8, UInt8)?) async throws -> CableSaveReceipt {
        try await apply(LightingChange(settings), color: color)
    }

    private func save(_ change: LightingChange, color: (UInt8, UInt8, UInt8)?) async throws -> CableSaveReceipt {
        let (identity, model) = try requireWritableModel()
        try Self.check(change)
        let current = try await readLighting()
        let plan = try Self.plan(change, color: color, from: current)
        // Nothing to change: the keyboard already holds it, as just read.
        guard plan.writesAnything else { return CableSaveReceipt(backup: nil, lighting: current, perKey: nil) }
        let folder = try backUp(current, perKey: nil, identity: identity, model: model)
        let confirmed = try await confirming(backup: folder) { try await write(plan, backup: folder) }
        return CableSaveReceipt(backup: folder, lighting: confirmed, perKey: nil)
    }

    /// Saves `colors` as the per-key colours. With `ensureCustomMode`, a keyboard on another
    /// effect is first switched to «Personalizado» (277) by the lighting save of `apply` (0x04 and
    /// its reread). 0x06 is sent only if the colours change, and the keyboard is switched only if
    /// its mode is not 277; with nothing to change, nothing is backed up or written (only the
    /// reads happen) and the receipt has no backup.
    ///
    /// One turn, one backup (lighting, palette and per-key blocks as read), the same waits and
    /// rules as `apply`. Nothing is written unless the identity read by cable is a listed model,
    /// the per-key read is 378 bytes, the backup was saved and, for the switch, the block read has
    /// the marker and the palette read is sound. A failure once something was written is
    /// `writeNotConfirmed`; a reread that differs stops at once, so a switch to 277 that does not
    /// read back never reaches the 0x06. Giving up on the user's typing before anything was
    /// written is `notSavedWhileTyping`.
    public func applyPerKey(_ colors: PerKeyColors, ensureCustomMode: Bool) async throws -> CableSaveReceipt {
        try await acquire()
        defer { release() }
        do {
            return try await savePerKey(colors, ensureCustomMode: ensureCustomMode)
        } catch CableError.userTyping {
            throw CableError.notSavedWhileTyping  // after a write it would be `writeNotConfirmed`
        }
    }

    private func savePerKey(_ colors: PerKeyColors, ensureCustomMode: Bool) async throws -> CableSaveReceipt {
        let (identity, model) = try requireWritableModel()
        let currentColors = try await readPerKeyColors()
        let current = try await readLighting()
        var switchToCustom: LightingPlan?
        if ensureCustomMode {
            guard let settings = LightingSettings.parse(current.block) else { throw CableError.badBlock }
            if settings.mode != LightingSettings.customMode {
                let custom = LightingSettings(mode: LightingSettings.customMode, brightness: 0, speed: 0, multicolor: false)
                switchToCustom = try Self.plan(LightingChange(custom), color: nil, from: current)
            }
        }
        let writesColors = colors != currentColors
        guard writesColors || switchToCustom?.writesAnything == true else {
            return CableSaveReceipt(backup: nil, lighting: current, perKey: currentColors)
        }
        let folder = try backUp(current, perKey: currentColors, identity: identity, model: model)
        let confirmed = try await confirming(backup: folder) { () async throws -> (CableLighting, PerKeyColors) in
            var lighting = current
            if let switchToCustom, switchToCustom.writesAnything {
                lighting = try await write(switchToCustom, backup: folder)
            }
            guard writesColors else { return (lighting, currentColors) }
            try await send(.writePerKey(colors.bytes))  // ≥ 30 ms after the last SET, no debounce
            let reread = try await exchange(.readPerKey, length: CableRequest.perKeyLength, settle: timing.writeSettle)
            guard reread == colors.bytes else { throw CableError.writeNotConfirmed(backup: folder, mismatch: true) }
            return (lighting, colors)
        }
        return CableSaveReceipt(backup: folder, lighting: confirmed.0, perKey: confirmed.1)
    }

    /// What a lighting save writes, worked out from what was just read.
    private struct LightingPlan {
        let block: [UInt8]
        /// `nil`: the palette is not written, and not compared.
        let palette: [UInt8]?
        let writesBlock: Bool

        var writesAnything: Bool { writesBlock || palette != nil }
    }

    /// The effect is in the F99 Pro list; the levels given are 0…9 and 0…4.
    private static func check(_ change: LightingChange) throws {
        guard LightingSummary.knownEffects.contains(change.mode) else {
            throw CableError.effectNotAllowed(change.mode)
        }
        guard change.levelsInRange else { throw CableError.settingsOutOfRange }
    }

    /// The block and palette to write for `change` (and `color`) over `current`, or why not:
    /// the block must parse and the palette be 483 bytes, not all 0x00 or all 0xFF.
    private static func plan(_ change: LightingChange, color: (UInt8, UInt8, UInt8)?,
                             from current: CableLighting) throws -> LightingPlan {
        try check(change)
        guard LightingSettings.parse(current.block) != nil else { throw CableError.badBlock }
        // `exchange` always returns 483 bytes; a palette that is all 0x00 or all 0xFF is not trusted.
        guard current.palette.count == CableRequest.paletteLength,
              !current.palette.allSatisfy({ $0 == 0x00 }), !current.palette.allSatisfy({ $0 == 0xFF })
        else { throw CableError.badPalette }
        let block: [UInt8]
        do {
            block = try change.applied(to: current.block)
        } catch {
            throw CableError.badBlock
        }
        let mode = change.mode
        let paletteColor = change.multicolor || LightingSettings.modesWithoutLevels.contains(mode)
            || 21 * mode + 2 >= CableRequest.paletteLength ? nil : color
        let palette = paletteColor
            .map { LightingSettings.palette(current.palette, settingColor: $0, mode: mode) }
            .flatMap { $0 == current.palette ? nil : $0 }  // unchanged: not written, not compared
        return LightingPlan(block: block, palette: palette, writesBlock: block != current.block)
    }

    /// The backup made before the first write of a save (channel `cable`, never overwriting), only
    /// when something will be written.
    private func backUp(_ current: CableLighting, perKey: PerKeyColors?, keymap: KeymapBlock? = nil,
                        macros: [UInt8]? = nil, identity: Identity, model: KeyboardModel) throws -> URL {
        var blocks = [BackupStore.CableBlock.lighting.rawValue: current.block,
                      BackupStore.CableBlock.palette.rawValue: current.palette]
        if let perKey { blocks[BackupStore.CableBlock.perKey.rawValue] = perKey.bytes }
        if let keymap { blocks[BackupStore.CableBlock.keymap.rawValue] = keymap.bytes }
        if let macros { blocks[BackupStore.CableBlock.macros.rawValue] = macros }
        return try backups.save(identity: identity, model: model, blocks: blocks,
                                lighting: LightingSummary.parse(current.block, palette: current.palette),
                                date: Date(), channel: .cable)
    }

    /// 100 ms, 0x04 if the block changes; 100 ms, 0x0A if the palette does; 100 ms, 0x84 and
    /// 0x8A again. Returns what was read back; a reread that differs is a mismatch at once.
    private func write(_ plan: LightingPlan, backup folder: URL) async throws -> CableLighting {
        if plan.writesBlock { try await send(.writeLighting(plan.block), settle: timing.writeSettle) }
        if let palette = plan.palette { try await send(.writePalette(palette), settle: timing.writeSettle) }
        let rereadBlock = try await exchange(.readLighting, length: CableRequest.blockLength, settle: timing.writeSettle)
        guard rereadBlock == plan.block else { throw CableError.writeNotConfirmed(backup: folder, mismatch: true) }
        let rereadPalette = try await exchange(.readPalette, length: CableRequest.paletteLength)
        if let palette = plan.palette, rereadPalette != palette {
            throw CableError.writeNotConfirmed(backup: folder, mismatch: true)
        }
        return CableLighting(block: rereadBlock, palette: rereadPalette)
    }

    /// Runs the writes of a save. The typing is checked before the first SET only. Once a SET
    /// has been handed to the transport, any failure means the keyboard may hold part of the
    /// change: `writeNotConfirmed` with the backup. Before that (typing, cancelled) nothing was
    /// written, and the cause stands.
    private func confirming<T>(backup folder: URL, _ body: () async throws -> T) async throws -> T {
        let setsBefore = setsStarted
        writesBegan = setsBefore
        defer { writesBegan = nil }
        do {
            return try await body()
        } catch {
            if case CableError.writeNotConfirmed = error { throw error }
            guard setsStarted > setsBefore else { throw error }
            throw CableError.writeNotConfirmed(backup: folder, mismatch: false)
        }
    }

    /// The identity, and its model if it shares the F99 Pro's effect list.
    @discardableResult
    private func requireWritableModel() throws -> (Identity, KeyboardModel) {
        guard let identity else { throw CableError.notIdentified }
        guard let model = ModelCatalog.model(for: identity.code), CableSafetyGate.writableModels.contains(model)
        else { throw CableError.modelNotSupported }
        return (identity, model)
    }

    private func readLighting() async throws -> CableLighting {
        let block = try await exchange(.readLighting, length: CableRequest.blockLength)
        let palette = try await exchange(.readPalette, length: CableRequest.paletteLength)
        return CableLighting(block: block, palette: palette)
    }

    /// 0x83: the 504 data bytes, and reply bytes 512–517 (zeros when the reply is shorter than 518).
    private func readKeymapWithTail() async throws -> (block: [UInt8], tail: [UInt8]) {
        let reply = try await exchangeReply(.readKeymap)
        let block = try CableReply.data(reply, for: .readKeymap, length: CableRequest.keymapLength)
        let tailEnd = 512 + CableRequest.keymapTailLength
        let tail = reply.count >= tailEnd ? Array(reply[512..<tailEnd])
            : [UInt8](repeating: 0, count: CableRequest.keymapTailLength)
        return (block, tail)
    }

    private func readPerKeyColors() async throws -> PerKeyColors {
        let data = try await exchange(.readPerKey, length: CableRequest.perKeyLength)
        guard let colors = PerKeyColors.parse(data) else { throw CableError.unexpectedReply(command: 0x86) }
        return colors
    }

    // MARK: - Turns

    /// Takes the turn, in call order.
    private func acquire() async throws {
        if busy {
            await withCheckedContinuation { waiting.append($0) }  // handed over with `busy` still set
        } else {
            busy = true
        }
        if Task.isCancelled {
            release()
            throw CancellationError()
        }
    }

    private func release() {
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
    }

    // MARK: - Sending

    /// SET of `request`, then at once its GET; returns the reply's `length` data bytes.
    private func exchange(_ request: CableRequest, length: Int, settle: Duration = .zero) async throws -> [UInt8] {
        try CableReply.data(try await exchangeReply(request, settle: settle), for: request, length: length)
    }

    /// SET of `request`, then at once its GET; returns the whole reply, ID first.
    private func exchangeReply(_ request: CableRequest, settle: Duration = .zero) async throws -> [UInt8] {
        try await send(request, settle: settle)
        let reply: [UInt8]
        do {
            reply = try await transport.getFeature()
        } catch {
            throw Self.cableError(error)
        }
        lastDoneAt = clock.now()
        return reply
    }

    /// Gate, waits (30 ms since the last SET, `settle` since the last SET or GET finished, then
    /// idle, except after the first write of a save), and the SET.
    private func send(_ request: CableRequest, settle: Duration = .zero) async throws {
        try Task.checkCancellation()
        let bytes = request.bytes
        do {
            try CableSafetyGate.check(bytes, identity: identity?.code)
        } catch {
            throw CableError.blocked(error)
        }
        var ready = Duration.zero
        if let lastSetAt { ready = max(ready, lastSetAt + timing.setGap) }
        if let lastDoneAt { ready = max(ready, lastDoneAt + settle) }
        let wait = ready - clock.now()
        if wait > .zero { try await clock.sleep(for: wait) }
        // Last, so typing during the gap still holds the send back.
        if writesBegan.map({ setsStarted == $0 }) ?? true { try await waitUntilIdle() }
        try Task.checkCancellation()
        lastSetAt = clock.now()
        setsStarted += 1
        do {
            try await transport.setFeature(bytes)
        } catch {
            lastDoneAt = clock.now()
            throw Self.cableError(error)
        }
        lastDoneAt = clock.now()
    }

    /// No key down and `idleRequired` since the last key event; polls every 50 ms.
    private func waitUntilIdle() async throws {
        let start = clock.now()
        let required = Double(timing.idleRequired.components.seconds)
            + Double(timing.idleRequired.components.attoseconds) * 1e-18
        while idle.anyKeyDown() || idle.secondsSinceLastKeyEvent() < required {
            guard clock.now() - start < timing.idleGiveUp else { throw CableError.userTyping }
            try await clock.sleep(for: Self.idlePoll)
        }
    }

    private static func cableError(_ error: any Error) -> any Error {
        switch error {
        case let error as IOKitError where error == .notOpen: CableError.disconnected
        case let error as IOKitError: CableError.transport(code: error.code)
        default: error
        }
    }
}
