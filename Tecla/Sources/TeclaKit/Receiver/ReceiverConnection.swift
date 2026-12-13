import Foundation
import Observation

/// What a receiver connection asks of the keyboard for its saves: `ReceiverLightingWriter`, or
/// a fake in tests.
public protocol ReceiverSaveLink: Sendable {
    func read() async throws -> ReceiverLighting
    func readKeymap() async throws -> [UInt8]
    func readPerKey() async throws -> PerKeyColors
    func apply(_ change: LightingChange, color: (UInt8, UInt8, UInt8)?) async throws -> ReceiverSaveReceipt
    func applyPerKey(_ colors: PerKeyColors, ensureCustomMode: Bool) async throws -> ReceiverSaveReceipt
}

extension ReceiverLightingWriter: ReceiverSaveLink {}

/// Saving over the receiver, for a keyboard 0x05 identified on the connection as `model`: what
/// has been read for it (the LED block and the palettes, so the controls start from what the
/// keyboard holds; the keymap and the per-key colours, for painting) and the saves
/// (`ReceiverLightingWriter`). The app reads through `round` when the keyboard answers (after
/// the identity, on its own ticks); nothing here polls.
@MainActor @Observable
public final class ReceiverConnection {
    public let model: KeyboardModel
    /// The model code identified over the receiver, for its reference map.
    public let code: ModelCode?
    /// The LED block (0x44), as read or as confirmed by the last save.
    public private(set) var block: [UInt8]?
    /// The palettes (0x49), as read or as confirmed by the last save.
    public private(set) var palettes: [UInt8]?
    /// `block` and `palettes` for the controls.
    public private(set) var lighting: LightingSummary?
    /// Per-key colours (0x42), as read or as confirmed by the last per-key save.
    public private(set) var perKey: PerKeyColors?
    /// Layer 0 of the keymap (0x41, 504 bytes, as the cable's 0x83), read once: which key each
    /// colour index lights.
    public private(set) var keymap: [UInt8]?
    /// The reference map of the model code (`KeymapReference`) or, without one, `keymap`, parsed
    /// once for each physical layout of the drawing: a remapped key keeps its colour index.
    public private(set) var keyMaps: [PhysicalLayout: KeyIndexMap] = [:]
    /// `KeyIndexMap.note(for:)` of that map, for `estado.txt`.
    public private(set) var keymapNote: String?
    /// Why the reference map could not be kept or used (painting then goes by `keymap`).
    public private(set) var keymapReferenceProblem: String?
    /// Why the last lighting read (0x44, 0x49) failed (`ErrorText`), until one works: shown
    /// where «Aplicar» waits for it, so it never just says «Leyendo…» until the next round.
    public private(set) var message: String?
    /// Why the keymap or the per-key colours could not be read yet; tried again every round.
    public private(set) var perKeyReadError: String?
    /// A save is running (or, after one that left the keyboard's state unknown, settling).
    public private(set) var busy = false

    /// After a save that could not be read back, before reading again: the keyboard may still
    /// be busy with what it got (as the writer waits before its own reread, PRE 7.5).
    public static let settleAfterFailure: Duration = .milliseconds(500)

    @ObservationIgnored private let link: any ReceiverSaveLink
    @ObservationIgnored private let clock: any CableClock
    @ObservationIgnored private let references: KeymapReference?
    @ObservationIgnored private var closed = false

    /// `code` and `reference`: the model code identified over the receiver and where reference
    /// maps are kept. With both, the first layer-0 read of that code is kept as its reference
    /// map (the receiver's 0x41 block has the cable's layout, PTM §G.6), never replacing one.
    public init(model: KeyboardModel, link: any ReceiverSaveLink, clock: any CableClock = ContinuousCableClock(),
                code: ModelCode? = nil, reference: KeymapReference? = nil) {
        self.model = model
        self.link = link
        self.clock = clock
        self.code = code
        self.references = reference
    }

    /// The model shares the F99 Pro's effect list and block layout.
    public var writable: Bool { SafetyGate.writableOnReceiver.contains(model) }

    /// Whether «Aplicar» can save the lighting now: only once it has been read, so the controls
    /// start from what the keyboard holds.
    public var saveAvailability: CableSaveAvailability {
        if busy { return .saving }
        guard writable else { return .unsupported }
        return lighting == nil ? .reading : .ready
    }

    /// As `saveAvailability`, and only once the keymap and the per-key colours have been read.
    public var perKeySaveAvailability: CableSaveAvailability {
        let lighting = saveAvailability
        guard lighting == .ready else { return lighting }
        return keymap == nil || perKey == nil ? .reading : .ready
    }

    /// Reads what is not known yet: the lighting, then the keymap (once) and the per-key colours.
    /// With `rereading`, the lighting and the colours anyway (the keyboard may have changed them
    /// while it slept). A read that fails ends the round. Nothing for a model that cannot be saved.
    public func round(rereading: Bool = false) async {
        guard writable, !closed, !busy else { return }
        if rereading || lighting == nil {
            do {
                let read = try await link.read()
                guard !closed, !busy else { return }
                remember(block: read.block, palettes: read.palettes)
                message = nil
            } catch {
                if !(error is CancellationError), !closed { message = Self.readFailure(error) }
                return
            }
        }
        do {
            if keymap == nil {
                let keymap = try await link.readKeymap()
                guard !closed else { return }
                self.keymap = keymap
                let map = referenceMap(keymap) ?? keymap
                keymapNote = KeyIndexMap.note(for: map)
                keyMaps = Dictionary(uniqueKeysWithValues: PhysicalLayout.allCases.compactMap { physical in
                    KeyIndexMap.parse(map, physical: physical).map { (physical, $0) }
                })
            }
            if rereading || perKey == nil {
                let colors = try await link.readPerKey()
                guard !closed, !busy else { return }
                perKey = colors
            }
            perKeyReadError = nil
        } catch {
            if !(error is CancellationError), !closed { perKeyReadError = Self.readFailure(error) }
        }
    }

    /// The reference map of `code`, keeping `keymap` as it if there is none yet. Without one (no
    /// store, or it could not be kept) painting goes by `keymap`, as before references existed.
    private func referenceMap(_ keymap: [UInt8]) -> [UInt8]? {
        guard let references, let code, let block = KeymapBlock(keymap) else { return nil }
        do {
            try references.saveIfAbsent(block, code: code)
        } catch {
            keymapReferenceProblem = tr("No se pudo guardar el mapa original de este teclado: %@", ErrorText.message(for: error))
            return nil
        }
        switch references.stored(code: code) {
        case .usable(let kept):
            keymapReferenceProblem = nil
            return kept.bytes
        case .unusable(let url):
            keymapReferenceProblem = CableConnection.unusableReference(url)
            return nil
        case .absent:
            return nil  // a read with no Fn is not kept
        }
    }

    /// Why a read failed, to show until the next round tries again. Held back by the typing, it
    /// says so (the advice of the save's own text, to try again, is not for a read).
    private static func readFailure(_ error: any Error) -> String {
        error as? SessionError == .userTyping ? tr("Se estaba usando el teclado.") : ErrorText.message(for: error)
    }

    /// The connection went away: nothing in flight changes anything any more.
    public func close() { closed = true }

    /// What was read is no longer known to hold (the keyboard slept): read it again first.
    public func forget() {
        guard !busy else { return }
        block = nil
        palettes = nil
        lighting = nil
        perKey = nil
        message = nil
        perKeyReadError = nil
    }

    /// Saves the lighting (`ReceiverLightingWriter.apply`); `nil`, sending nothing, unless
    /// `saveAvailability` is `.ready`. `beforeSending` runs once the save is marked busy (it stops
    /// the preview, which shares the receiver).
    public func applyLighting(_ change: LightingChange, color: KeyColor?,
                              beforeSending: @MainActor () async -> Void) async -> CableSaveOutcome? {
        guard saveAvailability == .ready else { return nil }
        let link = link
        return await save(nil, beforeSending) {
            try await link.apply(change, color: color.map { ($0.r, $0.g, $0.b) })
        }
    }

    /// Saves the per-key colours, switching to «Personalizado» first if needed
    /// (`ReceiverLightingWriter.applyPerKey`); `nil` unless `perKeySaveAvailability` is `.ready`.
    public func applyPerKey(_ colors: PerKeyColors,
                            beforeSending: @MainActor () async -> Void) async -> CableSaveOutcome? {
        guard perKeySaveAvailability == .ready else { return nil }
        let link = link
        return await save(tr("Colores por tecla"), beforeSending) {
            try await link.applyPerKey(colors, ensureCustomMode: true)
        }
    }

    /// Busy, `beforeSending`, the write; then the state is what the save read back: confirmed,
    /// or (not confirmed) what the reread found. A save not confirmed without a reread forgets
    /// what it may have changed and reads it again, once the keyboard has had
    /// `settleAfterFailure` to finish with what it got (still busy meanwhile).
    private func save(_ what: String?, _ beforeSending: @MainActor () async -> Void,
                      _ write: () async throws -> ReceiverSaveReceipt) async -> CableSaveOutcome {
        busy = true
        await beforeSending()
        let prefix = what.map { "\($0) · " } ?? ""
        let outcome: CableSaveOutcome
        var unknown = false
        do {
            let receipt = try await write()
            if !closed { remember(receipt.lighting) }
            let text = receipt.wroteAnything ? tr("Guardado por el receptor y comprobado") : tr("Ya estaba así; no se envió nada")
            let backup = receipt.backup.map { " · " + tr("copia previa %@", $0.lastPathComponent) } ?? ""
            outcome = CableSaveOutcome(text: text, isError: false, summary: prefix + text + backup,
                                       echo: ReceiverBlockEcho.summary(receipt.echoes))
        } catch {
            var echo: String?
            if case ReceiverSaveError.writeNotConfirmed(_, _, _, let echoes) = error { echo = ReceiverBlockEcho.summary(echoes) }
            if case ReceiverSaveError.writeNotConfirmed(_, _, let reread, _) = error, !closed {
                if let reread {
                    remember(reread)
                    if what != nil, reread.perKey == nil { perKey = nil }
                } else {
                    block = nil
                    palettes = nil
                    lighting = nil
                    if what != nil { perKey = nil }
                }
                unknown = lighting == nil || perKey == nil
            }
            let text = ErrorText.message(for: error)
            outcome = CableSaveOutcome(text: text, isError: true, summary: prefix + text, echo: echo)
        }
        if unknown { try? await clock.sleep(for: Self.settleAfterFailure) }
        busy = false
        if unknown { await round() }
        return outcome
    }

    /// What a save read back: the palettes and the colours it did not read stay as they were.
    private func remember(_ lighting: ReceiverLighting) {
        remember(block: lighting.block, palettes: lighting.palettes ?? palettes)
        if let colors = lighting.perKey { perKey = colors }
    }

    private func remember(block: [UInt8], palettes: [UInt8]?) {
        self.block = block
        self.palettes = palettes
        lighting = LightingSummary.parse(block, palette: palettes)
    }
}
