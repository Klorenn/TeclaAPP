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
    /// After each chunk has been sent, the last one of a block too, before anything else is sent
    /// (the HUB's queue waits 50 ms after every send, PRE 2.4).
    public var chunkGap: Duration
    /// After a block (and its `chunkGap`), before reading back: the keyboard is busy saving
    /// (PRE 7.5). The HUB reads nothing back; this wait is Tecla's own.
    public var settle: Duration

    public init(chunkGap: Duration, settle: Duration) {
        self.chunkGap = chunkGap
        self.settle = settle
    }

    public static let standard = ReceiverTiming(chunkGap: .milliseconds(50), settle: .milliseconds(500))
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
    /// What the keyboard sent back for each block written, in the order they were sent. For the
    /// diagnostics only: the save is good because the reread matched, echoes or not.
    public let echoes: [ReceiverBlockEcho]

    public init(backup: URL?, lighting: ReceiverLighting, echoes: [ReceiverBlockEcho] = []) {
        self.backup = backup
        self.lighting = lighting
        self.echoes = echoes
    }

    public var wroteAnything: Bool { backup != nil }
}

/// Why a save over the receiver did not happen, or was not confirmed.
public enum ReceiverSaveError: Error, Equatable, Sendable {
    /// Why a save that sent something is not confirmed. Only the reread confirms one: the echoes
    /// and an error reply are noted (`echoes`), and decide nothing.
    public enum NotConfirmed: Equatable, Sendable {
        /// Read back, it does not hold exactly what was sent.
        case mismatch
        /// It could not be read back, or the save stopped before its end: the receiver or the
        /// keyboard went away in the middle of a block, or the save was cancelled between two.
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
    /// `reread`: what the keyboard holds now, when it was read back. `echoes`: what it sent back
    /// for each block begun, for the diagnostics.
    case writeNotConfirmed(backup: URL, reason: NotConfirmed, reread: ReceiverLighting?, echoes: [ReceiverBlockEcho])
}

/// Saves the lighting over the 2.4G receiver, with the same planning, colours and backups as
/// `CableLightingWriter`, each save in one turn of the session's queue (nothing else is sent
/// in between). Over the radio it sends exactly what the official HUB sends, in the same order
/// and at the same pace, and nothing more (docs/protocolo-receptor-escritura.md §12):
///
/// 1. reads 0x44 (keeping the 12 bytes its last packet carries after `5A A5`), and 0x49 if a
///    single colour is to be saved;
/// 2. with nothing to change, stops: nothing is backed up or written;
/// 3. builds every chunk it will send and checks each against `SafetyGate`, then backs up what
///    it read (channel `receptor`, never overwriting), before the first write;
/// 4. waits for the keys to rest before the first chunk only (from there on a save never waits
///    for, or gives up on, the typing: it would leave the keyboard half-written);
/// 5. writes the ten chunks of 0x04 and then, if the palettes change, the 37 of 0x09 (never
///    0x09 without 0x04 before it, even when the block is unchanged: the HUB always sends both).
///    Each chunk is sent once, `chunkGap` after the one before. No echo is waited for and no
///    chunk is ever sent again; what the keyboard sends back is only counted (`ReceiverBlockEcho`);
/// 6. once the first chunk of a block has left, the block is sent to its end: an error reply,
///    missing echoes, the typing or the cancellation of the caller's task do not stop it. Only a
///    chunk the transport fails to send does (the receiver or the keyboard is gone, or any other
///    error of the send itself), which stops the official software too;
/// 7. waits `settle`, reads back what it wrote and compares it byte by byte. Matching, the save
///    is good, echoes or not. A difference is `writeNotConfirmed(.mismatch)` with what was read:
///    nothing is restored.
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
    private let inFlight: BlocksInFlight

    /// `inFlight`: where a block on its way is marked, for whoever must not cut it (quitting the
    /// app, `RunningSaves`).
    public init(link: any ReceiverWriteLink, backups: BackupStore, timing: ReceiverTiming = .standard,
                clock: any CableClock = ContinuousCableClock(), inFlight: BlocksInFlight = BlocksInFlight()) {
        self.link = link
        self.backups = backups
        self.timing = timing
        self.clock = clock
        self.inFlight = inFlight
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
    /// 0x04 is sent if the block or the palettes change, and 0x09 after it only if the palettes do.
    ///
    /// Nothing is written unless: 0x05 identified a writable model on this connection; the effect
    /// is in the F99 Pro list; the levels given are 0…9 and 0…4 (a `nil` level keeps the stored
    /// byte); the block read has the marker, an entry for the mode and `5A A5`, in ten packets of
    /// the usual shape; the palettes read are sound (when a colour is saved); every chunk passes
    /// the gate; and the backup was saved. The palettes are written only for a single colour, a
    /// mode with levels, and `21·mode + 2 < 483`.
    public func apply(_ change: LightingChange, color: (UInt8, UInt8, UInt8)?) async throws -> ReceiverSaveReceipt {
        try Self.check(change)
        let paletteColor = Self.paletteColor(for: change, color)
        return try await link.inTurn { turn in
            do {
                let (identity, model) = try await requireWritableModel()
                let led = try Self.checkedLighting(try await turn.readRaw(.lighting))
                let palettes = try await paletteColor.asyncMap { _ in try Self.checkedPalettes(try await turn.read(.palettes)) }
                let current = ReceiverLighting(block: led.block, palettes: palettes)
                let plan = try Self.plan(change, color: paletteColor, from: current)
                guard let plan else { return ReceiverSaveReceipt(backup: nil, lighting: current) }
                let blocks = try Self.prepared([.lighting(plan.block, padding: led.padding)] + (plan.palettes.map { [.palettes($0)] } ?? []),
                                               for: model)
                let writing = Writing(turn: turn, backup: try backUp(current, identity: identity, model: model))
                for block in blocks { try await sending(block, writing) }
                let block = try await reread(.lighting, writing)
                let reread = try await plan.palettes == nil ? current.palettes : reread(.palettes, writing, settled: true)
                let readBack = ReceiverLighting(block: block, palettes: reread)
                guard readBack == ReceiverLighting(block: plan.block, palettes: plan.palettes ?? current.palettes)
                else { throw await writing.notConfirmed(.mismatch, reread: readBack) }
                return ReceiverSaveReceipt(backup: writing.backup, lighting: readBack, echoes: await writing.echoes())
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
                let led = try Self.checkedLighting(try await turn.readRaw(.lighting))
                let block = led.block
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
                // Both blocks are built and checked before anything is sent.
                let switching = try custom.map { try Self.prepared([.lighting($0, padding: led.padding)], for: model)[0] }
                let painting = try writesColors ? Self.prepared([.perKey(colors.bytes)], for: model)[0] : nil
                let writing = Writing(turn: turn, backup: try backUp(current, identity: identity, model: model))
                var lighting = block
                if let custom, let switching {
                    try await sending(switching, writing)
                    lighting = try await reread(.lighting, writing)
                    guard lighting == custom else {
                        throw await writing.notConfirmed(.mismatch, reread: ReceiverLighting(block: lighting, palettes: nil, perKey: currentColors))
                    }
                }
                guard let painting else {
                    return ReceiverSaveReceipt(backup: writing.backup, lighting: ReceiverLighting(block: lighting, palettes: nil, perKey: currentColors),
                                               echoes: await writing.echoes())
                }
                try await sending(painting, writing)
                let readBack = try await reread(.perKeyRGB, writing)
                guard readBack == colors.bytes else {
                    throw await writing.notConfirmed(.mismatch, reread: ReceiverLighting(block: lighting, palettes: nil,
                                                                                          perKey: PerKeyColors.parse(readBack)))
                }
                return ReceiverSaveReceipt(backup: writing.backup, lighting: ReceiverLighting(block: lighting, palettes: nil, perKey: colors),
                                           echoes: await writing.echoes())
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

    /// What a save writes: always the block (as read, when only the colour changes: the HUB
    /// sends it before the palettes every time, PRE 7.1), and the palettes if they change.
    struct Plan {
        let block: [UInt8]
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

    /// `checkedBlock`, and the 12 bytes the last packet of the read carried after `5A A5`, which
    /// go back as they came in the last 0x04 chunk (PRE 4.4). The read must be the one the HUB
    /// expects: ten packets whose 140 data bytes begin with the block itself. Any other shape is
    /// refused, since there would be no telling what the HUB would send back.
    static func checkedLighting(_ read: BlockRead) throws -> (block: [UInt8], padding: [UInt8]) {
        let block = try checkedBlock(read.data)
        let shape = ReceiverWrite.Shape.lighting
        guard read.raw.count == 14 * shape.total, Array(read.raw.prefix(block.count)) == block
        else { throw ReceiverSaveError.badBlock }
        return (block, Array(read.raw[block.count...]))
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
        guard block != current.block || palettes != nil else { return nil }
        return Plan(block: block, palettes: palettes)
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

    /// One block ready to send: its chunks, every one already through `SafetyGate`.
    private struct PreparedBlock {
        let command: UInt8
        let chunks: [ReceiverFrame]
    }

    /// The chunks of each write, checked one by one against the gate for `model` before any of
    /// them is sent (the session checks each again as it leaves): a block never starts unless all
    /// of it may be sent.
    private static func prepared(_ writes: [ReceiverWrite], for model: KeyboardModel) throws -> [PreparedBlock] {
        var blocks: [PreparedBlock] = []
        for write in writes {
            guard let chunks = write.chunks, !chunks.isEmpty else {
                throw switch write {
                case .lighting: ReceiverSaveError.badBlock
                case .palettes: ReceiverSaveError.badPalette
                case .perKey: ReceiverSaveError.badPerKey
                }
            }
            for chunk in chunks {
                do {
                    try SafetyGate.check(chunk.encoded(), channel: .receiver, model: model)
                } catch {
                    throw SessionError.blocked(error)
                }
            }
            blocks.append(PreparedBlock(command: write.command, chunks: chunks))
        }
        return blocks
    }

    /// One save's writes, in its turn: the blocks begun (a chunk of each may have reached the
    /// keyboard) and the backup an unconfirmed save names.
    private final class Writing {
        let turn: any ReceiverTurn
        let backup: URL
        /// The commands of the blocks begun, in the order they were sent.
        private(set) var begun: [UInt8] = []

        init(turn: any ReceiverTurn, backup: URL) {
            self.turn = turn
            self.backup = backup
        }

        /// Something may have reached the keyboard.
        var sent: Bool { !begun.isEmpty }

        func begin(_ command: UInt8) { begun.append(command) }

        /// What the keyboard has sent back so far for each block begun.
        func echoes() async -> [ReceiverBlockEcho] {
            var all: [ReceiverBlockEcho] = []
            for command in begun { all.append(await turn.echoes(of: command)) }
            return all
        }

        func notConfirmed(_ reason: ReceiverSaveError.NotConfirmed, reread: ReceiverLighting? = nil) async -> ReceiverSaveError {
            .writeNotConfirmed(backup: backup, reason: reason, reread: reread, echoes: await echoes())
        }
    }

    /// `send`, with what a failure means: before anything left (typing, refused, cancelled) the
    /// cause stands; once a chunk may have reached the keyboard it is `writeNotConfirmed`.
    private func sending(_ block: PreparedBlock, _ writing: Writing) async throws {
        do {
            try await send(block, writing)
        } catch {
            guard writing.sent else { throw error }  // nothing reached the keyboard
            throw await writing.notConfirmed(.interrupted)
        }
    }

    /// `settle` (unless `settled`), then `block` read back; a failure is `writeNotConfirmed`.
    private func reread(_ block: Block, _ writing: Writing, settled: Bool = false) async throws -> [UInt8] {
        do {
            if !settled { try await clock.sleep(for: timing.settle) }
            return try await writing.turn.read(block)
        } catch {
            throw await writing.notConfirmed(.interrupted)
        }
    }

    /// Every chunk of one block, each once and in order, with `chunkGap` after each send, as the
    /// HUB's queue does (PRE 2.4–2.5). No echo is waited for and nothing is ever sent again.
    ///
    /// Until its first chunk has left, the block may still not start: the first chunk of a save
    /// waits for the keys, and a cancelled save does not begin another block. Once it has left,
    /// the rest goes out whatever happens to the caller's task: the remaining chunks are sent
    /// from a task of their own, which the caller's cancellation does not reach. Only a chunk the
    /// transport fails to send (the receiver or the keyboard is gone, or any other error of the
    /// send itself: the official software's queue stops there too) ends a block early.
    ///
    /// The block is marked as on its way (`inFlight`) for all of that, and before the last look
    /// at the cancellation: a quit that cancels the save either sees the mark and waits for the
    /// block, or comes before it, and then the first chunk never leaves.
    private func send(_ block: PreparedBlock, _ writing: Writing) async throws {
        let first = !writing.sent
        inFlight.begin()
        defer { inFlight.end() }
        do {
            try Task.checkCancellation()
            try await writing.turn.send(block.chunks[0], waitForIdle: first)
        } catch let error where Self.neverLeft(error) {
            throw error
        } catch {
            writing.begin(block.command)  // it may have left
            throw error
        }
        writing.begin(block.command)
        let (turn, clock, gap) = (writing.turn, clock, timing.chunkGap)
        let rest = Array(block.chunks.dropFirst())
        try await Task {
            try await clock.sleep(for: gap)
            for chunk in rest {
                try await turn.send(chunk, waitForIdle: false)
                try await clock.sleep(for: gap)
            }
        }.value
    }

    /// Errors of a send that say the chunk was not sent: held back by the typing, refused by the
    /// gate, or the caller cancelled before it left (the session checks all three before the
    /// report goes to the transport).
    private static func neverLeft(_ error: any Error) -> Bool {
        switch error {
        case SessionError.userTyping, SessionError.blocked, is CancellationError: true
        default: false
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
