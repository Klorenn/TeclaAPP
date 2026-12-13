import Foundation

/// What a save over the receiver needs from the session: one turn of its queue and the identity
/// 0x05 read on this same connection. `KeyboardSession`, or a fake in tests.
public protocol ReceiverWriteLink: Sendable {
    var identity: Identity? { get async }
    func inTurn<T: Sendable>(_ body: @Sendable (any ReceiverTurn) async throws -> T) async throws -> T
}

extension KeyboardSession: ReceiverWriteLink {}

/// Waits of a save over the receiver (docs/protocolo-receptor-escritura.md, PRE §7, §12).
public struct ReceiverTiming: Sendable {
    /// After a chunk's echo, before the next chunk (the HUB's queue waits 50 ms, PRE 2.4).
    public var chunkGap: Duration
    /// How long to wait for each chunk's echo.
    public var ackTimeout: Duration
    /// Sends of a chunk after the first one that got no echo, before giving up.
    public var resends: Int
    /// Before resend number n: n times this (OpenKey's `80·intento` ms, PRE 7.5).
    public var resendBackoff: Duration
    /// After the last chunk, before reading back (the keyboard is busy saving, PRE 7.5).
    public var settle: Duration

    public init(chunkGap: Duration, ackTimeout: Duration, resends: Int, resendBackoff: Duration, settle: Duration) {
        self.chunkGap = chunkGap
        self.ackTimeout = ackTimeout
        self.resends = resends
        self.resendBackoff = resendBackoff
        self.settle = settle
    }

    public static let standard = ReceiverTiming(chunkGap: .milliseconds(50), ackTimeout: .seconds(1), resends: 3,
                                                resendBackoff: .milliseconds(80), settle: .milliseconds(500))
}

/// The lighting the keyboard holds, as read over the receiver.
public struct ReceiverLighting: Equatable, Sendable {
    /// The 128-byte LED block (0x44).
    public let block: [UInt8]
    /// The 490-byte palettes (0x49), when they were read.
    public let palettes: [UInt8]?
    /// The per-key colours (0x42), when they were read.
    public let perKey: PerKeyColors?

    public init(block: [UInt8], palettes: [UInt8]?, perKey: PerKeyColors? = nil) {
        self.block = block
        self.palettes = palettes
        self.perKey = perKey
    }
}

/// What a save over the receiver did.
public struct ReceiverSaveReceipt: Equatable, Sendable {
    /// The backup made before the first write; `nil` when the keyboard already held it all, so
    /// nothing was backed up or written.
    public let backup: URL?
    /// What was read back after the writes (as read, with no writes).
    public let lighting: ReceiverLighting

    public init(backup: URL?, lighting: ReceiverLighting) {
        self.backup = backup
        self.lighting = lighting
    }

    public var wroteAnything: Bool { backup != nil }
}

/// Why a save over the receiver did not happen, or was not confirmed.
public enum ReceiverSaveError: Error, Equatable, Sendable {
    /// Why the keyboard may hold only part of a save.
    public enum NotConfirmed: Equatable, Sendable {
        /// Read back, it does not hold exactly what was sent.
        case mismatch
        /// A chunk got no echo after every resend: the save stopped there.
        case noAck
        /// The keyboard answered a chunk with an error: the save stopped there.
        case deviceError
        /// The save stopped for another reason (radio lost, receiver unplugged…) or the
        /// reread failed.
        case interrupted
    }

    case notIdentified
    case modelNotSupported
    case effectNotAllowed(Int)
    case settingsOutOfRange
    /// The LED block read has no marker, no entry for the mode, or no `5A A5` at 126–127.
    case badBlock
    /// The palettes read are not 490 bytes, or are all 0x00 or all 0xFF.
    case badPalette
    /// The per-key colours read are not 378 bytes.
    case badPerKey
    case notSavedWhileTyping
    /// Something was sent. The backup made first stays; nothing is resent or restored.
    /// `reread`: what the keyboard holds now, when it was read back.
    case writeNotConfirmed(backup: URL, reason: NotConfirmed, reread: ReceiverLighting?)
}

/// Saves the lighting over the 2.4G receiver, with the same planning, colours and backups as
/// `CableLightingWriter`, each save in one turn of the session's queue (nothing else is sent
/// in between):
///
/// 1. reads 0x44, and 0x49 if a single colour is to be saved;
/// 2. with nothing to change, stops: nothing is backed up or written;
/// 3. backs up what it read (channel `receptor`, never overwriting), before the first write;
/// 4. waits for the keys to rest before the first chunk only (from there on a save never waits
///    for, or gives up on, the typing: it would leave the keyboard half-written);
/// 5. writes 0x04 (and 0x09) chunk by chunk as the HUB does (`ReceiverWrite`), each after the
///    echo of the one before and `chunkGap`; a chunk with no echo is sent again up to `resends`
///    times, then the save stops («no confirmado»);
/// 6. waits `settle`, reads back what it wrote and compares it byte by byte. A difference is
///    `writeNotConfirmed(.mismatch)` with what was read: nothing is restored.
///
/// Saving per-key colours (`applyPerKey`) is the same in one turn: 0x44 and 0x42; one backup of
/// both; if the keyboard is not on «Personalizado», 0x04 to mode 277, 500 ms and 0x44 again
/// (a difference stops there, before any colour); then 0x02, 500 ms and 0x42 again.
///
/// It never writes a LED block without its `5A A5`, nor the keymap or the macros (there is no
/// such write here, and `SafetyGate` refuses them). The keymap is only read (layer 0, 0x41), to
/// know which key each colour lights.
public struct ReceiverLightingWriter: Sendable {
    private let link: any ReceiverWriteLink
    let backups: BackupStore
    private let timing: ReceiverTiming
    private let clock: any CableClock

    public init(link: any ReceiverWriteLink, backups: BackupStore, timing: ReceiverTiming = .standard,
                clock: any CableClock = ContinuousCableClock()) {
        self.link = link
        self.backups = backups
        self.timing = timing
        self.clock = clock
    }

    /// The LED block and the palettes, for a writable model only.
    public func read() async throws -> ReceiverLighting {
        try await link.inTurn { turn in
            try await requireWritableModel()
            return ReceiverLighting(block: try await turn.read(.lighting), palettes: try await turn.read(.palettes))
        }
    }

    /// The 504 bytes of layer 0 of the keymap (0x41, the same 126 big-endian values as the
    /// cable's 0x83), for a writable model only. The keymap is never written.
    public func readKeymap() async throws -> [UInt8] {
        try await link.inTurn { turn in
            try await requireWritableModel()
            return try await turn.read(.keymap)
        }
    }

    /// The per-key colours of «Personalizado» (0x42), for a writable model only.
    public func readPerKey() async throws -> PerKeyColors {
        try await link.inTurn { turn in
            try await requireWritableModel()
            return try Self.checkedPerKey(try await turn.read(.perKeyRGB))
        }
    }

    /// Saves `change` (and, for a single colour, `color` in slot 0 of the mode's palette group).
    /// 0x04 is sent only if the block changes and 0x09 only if the palettes do.
    ///
    /// Nothing is written unless: 0x05 identified a writable model on this connection; the effect
    /// is in the F99 Pro list; the levels given are 0…9 and 0…4 (a `nil` level keeps the stored
    /// byte); the block read has the marker, an entry for the mode and `5A A5`; the palettes read
    /// are sound (when a colour is saved); and the backup was saved. The palettes are written
    /// only for a single colour, a mode with levels, and `21·mode + 2 < 483`.
    public func apply(_ change: LightingChange, color: (UInt8, UInt8, UInt8)?) async throws -> ReceiverSaveReceipt {
        try Self.check(change)
        let paletteColor = Self.paletteColor(for: change, color)
        return try await link.inTurn { turn in
            do {
                let (identity, model) = try await requireWritableModel()
                let block = try Self.checkedBlock(try await turn.read(.lighting))
                let palettes = try await paletteColor.asyncMap { _ in try Self.checkedPalettes(try await turn.read(.palettes)) }
                let current = ReceiverLighting(block: block, palettes: palettes)
                let plan = try Self.plan(change, color: paletteColor, from: current)
                guard let plan else { return ReceiverSaveReceipt(backup: nil, lighting: current) }
                let writing = Writing(turn: turn, backup: try backUp(current, identity: identity, model: model))
                return try await write(plan, over: current, writing)
            } catch SessionError.userTyping {
                throw ReceiverSaveError.notSavedWhileTyping  // after the first chunk it is `writeNotConfirmed`
            }
        }
    }

    /// Saves `colors` as the per-key colours. With `ensureCustomMode`, a keyboard on another
    /// effect is first switched to «Personalizado» (277; only bytes 9–10 of the block change) and
    /// that is read back before any colour is sent. 0x02 is sent only if the colours change; with
    /// nothing to change, nothing is backed up or written.
    public func applyPerKey(_ colors: PerKeyColors, ensureCustomMode: Bool) async throws -> ReceiverSaveReceipt {
        try await link.inTurn { turn in
            do {
                let (identity, model) = try await requireWritableModel()
                let block = try Self.checkedBlock(try await turn.read(.lighting))
                let currentColors = try Self.checkedPerKey(try await turn.read(.perKeyRGB))
                var custom: [UInt8]?
                if ensureCustomMode, LightingSettings.parse(block)?.mode != LightingSettings.customMode {
                    let settings = LightingSettings(mode: LightingSettings.customMode, brightness: 0, speed: 0, multicolor: false)
                    do {
                        custom = try LightingChange(settings).applied(to: block)
                    } catch {
                        throw ReceiverSaveError.badBlock
                    }
                }
                let current = ReceiverLighting(block: block, palettes: nil, perKey: currentColors)
                let writesColors = colors != currentColors
                guard writesColors || custom != nil else { return ReceiverSaveReceipt(backup: nil, lighting: current) }
                let writing = Writing(turn: turn, backup: try backUp(current, identity: identity, model: model))
                var lighting = block
                if let custom {
                    try await sending(.lighting(custom), writing)
                    lighting = try await reread(.lighting, writing)
                    guard lighting == custom else {
                        throw writing.notConfirmed(.mismatch, reread: ReceiverLighting(block: lighting, palettes: nil, perKey: currentColors))
                    }
                }
                guard writesColors else {
                    return ReceiverSaveReceipt(backup: writing.backup, lighting: ReceiverLighting(block: lighting, palettes: nil, perKey: currentColors))
                }
                try await sending(.perKey(colors.bytes), writing)
                let readBack = try await reread(.perKeyRGB, writing)
                guard readBack == colors.bytes else {
                    throw writing.notConfirmed(.mismatch, reread: ReceiverLighting(block: lighting, palettes: nil,
                                                                                    perKey: PerKeyColors.parse(readBack)))
                }
                return ReceiverSaveReceipt(backup: writing.backup, lighting: ReceiverLighting(block: lighting, palettes: nil, perKey: colors))
            } catch SessionError.userTyping {
                throw ReceiverSaveError.notSavedWhileTyping  // after the first chunk it is `writeNotConfirmed`
            }
        }
    }

    /// `apply` with every level given.
    public func apply(_ settings: LightingSettings, color: (UInt8, UInt8, UInt8)?) async throws -> ReceiverSaveReceipt {
        try await apply(LightingChange(settings), color: color)
    }

    // MARK: - Plan

    /// What a save writes: the block if it changes, the palettes if they do.
    struct Plan {
        let block: [UInt8]?
        let palettes: [UInt8]?
    }

    private static func check(_ change: LightingChange) throws {
        guard LightingSummary.knownEffects.contains(change.mode) else {
            throw ReceiverSaveError.effectNotAllowed(change.mode)
        }
        guard change.levelsInRange else { throw ReceiverSaveError.settingsOutOfRange }
    }

    /// The colour to store in the palettes, as `CableLightingWriter` decides it.
    private static func paletteColor(for change: LightingChange,
                                     _ color: (UInt8, UInt8, UInt8)?) -> (UInt8, UInt8, UInt8)? {
        let mode = change.mode
        guard !change.multicolor, !LightingSettings.modesWithoutLevels.contains(mode),
              21 * mode + 2 < CableRequest.paletteLength else { return nil }
        return color
    }

    /// 128 bytes with the marker and `5A A5` at 126–127.
    static func checkedBlock(_ block: [UInt8]) throws -> [UInt8] {
        guard block.count == LightingSettings.blockLength, LightingSettings.parse(block) != nil,
              block[126] == 0x5A, block[127] == 0xA5 else { throw ReceiverSaveError.badBlock }
        return block
    }

    /// 378 bytes.
    static func checkedPerKey(_ data: [UInt8]) throws -> PerKeyColors {
        guard let colors = PerKeyColors.parse(data) else { throw ReceiverSaveError.badPerKey }
        return colors
    }

    /// 490 bytes, not all 0x00 or all 0xFF.
    static func checkedPalettes(_ palettes: [UInt8]) throws -> [UInt8] {
        guard palettes.count == Block.palettes.length,
              !palettes.allSatisfy({ $0 == 0x00 }), !palettes.allSatisfy({ $0 == 0xFF })
        else { throw ReceiverSaveError.badPalette }
        return palettes
    }

    /// `nil` when nothing changes.
    private static func plan(_ change: LightingChange, color: (UInt8, UInt8, UInt8)?,
                             from current: ReceiverLighting) throws -> Plan? {
        let block: [UInt8]
        do {
            block = try change.applied(to: current.block)
        } catch {
            throw ReceiverSaveError.badBlock
        }
        let palettes = both(current.palettes, color)
            .map { LightingSettings.palette($0, settingColor: $1, mode: change.mode) }
            .flatMap { $0 == current.palettes ? nil : $0 }
        let writesBlock = block != current.block
        guard writesBlock || palettes != nil else { return nil }
        return Plan(block: writesBlock ? block : nil, palettes: palettes)
    }

    // MARK: - Backup

    private func backUp(_ current: ReceiverLighting, identity: Identity, model: KeyboardModel) throws -> URL {
        var blocks = [BackupStore.ReceiverBlock.lighting.rawValue: current.block]
        if let palettes = current.palettes { blocks[BackupStore.ReceiverBlock.palettes.rawValue] = palettes }
        if let perKey = current.perKey { blocks[BackupStore.ReceiverBlock.perKeyRGB.rawValue] = perKey.bytes }
        return try backups.save(identity: identity, model: model, blocks: blocks,
                                lighting: LightingSummary.parse(current.block, palette: current.palettes),
                                date: Date(), channel: .receiver)
    }

    @discardableResult
    private func requireWritableModel() async throws -> (Identity, KeyboardModel) {
        guard let identity = await link.identity else { throw ReceiverSaveError.notIdentified }
        guard let model = ModelCatalog.model(for: identity.code), SafetyGate.writableOnReceiver.contains(model)
        else { throw ReceiverSaveError.modelNotSupported }
        return (identity, model)
    }

    // MARK: - Writing

    /// One save's writes, in its turn: whether a chunk may have reached the keyboard, when the
    /// last echo came, and the backup an unconfirmed save names.
    private final class Writing {
        let turn: any ReceiverTurn
        let backup: URL
        var sent = false
        var lastAck: Duration?

        init(turn: any ReceiverTurn, backup: URL) {
            self.turn = turn
            self.backup = backup
        }

        func notConfirmed(_ reason: ReceiverSaveError.NotConfirmed, reread: ReceiverLighting? = nil) -> ReceiverSaveError {
            .writeNotConfirmed(backup: backup, reason: reason, reread: reread)
        }
    }

    /// The writes of `plan`, `settle`, then the reread and the comparison.
    private func write(_ plan: Plan, over current: ReceiverLighting, _ writing: Writing) async throws -> ReceiverSaveReceipt {
        if let block = plan.block { try await sending(.lighting(block), writing) }
        if let palettes = plan.palettes { try await sending(.palettes(palettes), writing) }
        let block = try await reread(.lighting, writing)
        let palettes = try await plan.palettes == nil ? current.palettes : reread(.palettes, writing, settled: true)
        let readBack = ReceiverLighting(block: block, palettes: palettes)
        guard readBack == ReceiverLighting(block: plan.block ?? current.block, palettes: plan.palettes ?? current.palettes)
        else { throw writing.notConfirmed(.mismatch, reread: readBack) }
        return ReceiverSaveReceipt(backup: writing.backup, lighting: readBack)
    }

    /// `send`, with what a failure means: before anything left (typing, refused) the cause
    /// stands; once a chunk may have reached the keyboard it is `writeNotConfirmed`.
    private func sending(_ write: ReceiverWrite, _ writing: Writing) async throws {
        do {
            try await send(write, writing)
        } catch let error as ReceiverSaveError {
            throw error
        } catch SessionError.deviceError where writing.sent {
            throw writing.notConfirmed(.deviceError)
        } catch {
            guard writing.sent else { throw error }  // nothing reached the keyboard
            throw writing.notConfirmed(.interrupted)
        }
    }

    /// `settle` (unless `settled`), then `block` read back; a failure is `writeNotConfirmed`.
    private func reread(_ block: Block, _ writing: Writing, settled: Bool = false) async throws -> [UInt8] {
        do {
            if !settled { try await clock.sleep(for: timing.settle) }
            return try await writing.turn.read(block)
        } catch {
            throw writing.notConfirmed(.interrupted)
        }
    }

    /// Every chunk of `write`, each once the one before was echoed and `chunkGap` went by. The
    /// first chunk of a save waits for the keys; the others, and every resend, do not.
    private func send(_ write: ReceiverWrite, _ writing: Writing) async throws {
        guard let chunks = write.chunks else {
            throw switch write {
            case .lighting: ReceiverSaveError.badBlock
            case .palettes: ReceiverSaveError.badPalette
            case .perKey: ReceiverSaveError.badPerKey
            }
        }
        for chunk in chunks {
            if let lastAck = writing.lastAck {
                let wait = lastAck + timing.chunkGap - clock.now()
                if wait > .zero { try await clock.sleep(for: wait) }
            }
            var resends = 0
            while true {
                let first = !writing.sent
                let acked: Bool
                do {
                    acked = try await writing.turn.write(chunk, waitForIdle: first, ackTimeout: timing.ackTimeout)
                    writing.sent = true
                } catch SessionError.userTyping where first {
                    throw SessionError.userTyping  // held back before the send: nothing written
                } catch SessionError.blocked(let reason) where first {
                    throw SessionError.blocked(reason)  // refused before the send
                } catch {
                    writing.sent = true  // it may have left
                    throw error
                }
                if acked { break }
                resends += 1
                guard resends <= timing.resends else { throw writing.notConfirmed(.noAck) }
                try await clock.sleep(for: timing.resendBackoff * resends)
            }
            writing.lastAck = clock.now()
        }
    }
}

private func both<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}

private extension Optional {
    func asyncMap<U>(_ transform: (Wrapped) async throws -> U) async rethrows -> U? {
        guard let self else { return nil }
        return try await transform(self)
    }
}
