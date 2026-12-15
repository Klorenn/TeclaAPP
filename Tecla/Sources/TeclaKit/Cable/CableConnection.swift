import Foundation
import Observation

/// What a cable connection asks of the keyboard: `CableLightingWriter`, or a fake in tests.
public protocol CableLink: Sendable {
    func identify() async throws -> Identity
    func readBatteryReply() async throws -> (status: BatteryStatus, raw: [UInt8])
    func read() async throws -> (block: [UInt8], palette: [UInt8])
    func readKeymap() async throws -> [UInt8]
    func readPerKey() async throws -> PerKeyColors
    func apply(_ change: LightingChange, color: (UInt8, UInt8, UInt8)?) async throws -> CableSaveReceipt
    func applyPerKey(_ colors: PerKeyColors, ensureCustomMode: Bool) async throws -> CableSaveReceipt
    func applyKeymap(_ changes: [KeymapChange], reference: KeymapBlock) async throws -> KeymapSaveReceipt
    func readMacros() async throws -> [UInt8]
    func applyMacros(_ page: MacroPage, reference: KeymapBlock?) async throws -> MacroSaveReceipt
    func restore(keymap: KeymapBlock?, macros: [UInt8]?, restoresMacros: Bool, reference: KeymapBlock) async throws -> RestoreReceipt
}

extension CableLightingWriter: CableLink {}

/// Which link a save goes over.
public enum SaveLink: Sendable, Hashable {
    case cable, receiver
}

/// Whether «Aplicar» can save now, by cable (`CableConnection`) or over the receiver
/// (`ReceiverConnection`).
public enum CableSaveAvailability: Equatable, Sendable {
    /// `needsCable`: this save is only done by cable. `needsKeyboard`: no link can save now.
    /// `referenceUnusable`: the keymap's reference map cannot be used (`keymapReferenceProblem`).
    /// `macrosUnreadable`: the keyboard's macro page is not one Tecla can read, so it is not touched.
    case ready, saving, needsCable, needsKeyboard, identifying, reading, unsupported, referenceUnusable, macrosUnreadable

    /// Shown beside «Aplicar» when it cannot be used, for a save by cable.
    public var note: String? { note(via: .cable) }

    /// Shown beside «Aplicar» when it cannot be used, for a save over `link`.
    public func note(via link: SaveLink) -> String? {
        switch (self, link) {
        case (.ready, _): nil
        case (.saving, _): tr("Guardando en el teclado…")
        case (.needsCable, _): tr("Conecta el cable para guardar en el teclado")
        case (.needsKeyboard, _): tr("Conecta el teclado por cable o por el receptor para guardar")
        case (.identifying, .cable): tr("Identificando el teclado por el cable…")
        case (.identifying, .receiver): tr("Identificando el teclado por el receptor…")
        case (.reading, .cable): tr("Leyendo la iluminación del teclado por el cable…")
        case (.reading, .receiver): tr("Leyendo la iluminación del teclado por el receptor…")
        case (.unsupported, .cable): tr("Este modelo no admite guardar la iluminación por cable")
        case (.unsupported, .receiver): tr("Este modelo no admite guardar la iluminación por el receptor")
        case (.referenceUnusable, _): tr("No se puede usar el mapa original de este teclado; no se cambian teclas")
        case (.macrosUnreadable, _): tr("Este teclado tiene macros que Tecla no sabe leer. No las tocará.")
        }
    }

    /// `note(via:)`, but while the lighting is awaited over the receiver and its last read
    /// failed with `readError`, that (it is only tried again every 5 min) instead of «Leyendo…».
    public func note(via link: SaveLink, readError: String?) -> String? {
        if self == .reading, link == .receiver, let readError {
            return tr("No se pudo leer la iluminación: %@ Se vuelve a intentar cada 5 min.", readError)
        }
        return note(via: link)
    }
}

/// How a save by cable ended.
public struct CableSaveOutcome: Equatable, Sendable {
    /// «Guardado y comprobado», «Ya estaba así; no se envió nada», or the error (`ErrorText`).
    public let text: String
    public let isError: Bool
    /// For «Último guardado por cable»: what was saved, `text` and the backup made, if any.
    public let summary: String
    /// Over the receiver, when something was sent: what the keyboard sent back for each block
    /// (`ReceiverBlockEcho.summary`), for the diagnostics. It decides nothing about the save.
    public let echo: String?

    public init(text: String, isError: Bool, summary: String, echo: String? = nil) {
        self.text = text
        self.isError = isError
        self.summary = summary
        self.echo = echo
    }
}

/// The macro page as last read by cable (or confirmed by the last macro save).
public enum MacroPageState: Equatable, Sendable {
    /// Not read yet, or a save did not go through and the page could not be read again.
    case unknown
    /// 512 zeros (the firmware's marker aside): no macros.
    case empty
    case page(MacroPage)
    /// Not empty, and not a page Tecla could have written: shown as such, never rewritten.
    case unreadable

    public init(_ bytes: [UInt8]) {
        if MacroPage.isEmpty(bytes) {
            self = .empty
        } else if let page = MacroPage.read(bytes) {
            self = .page(page)
        } else {
            self = .unreadable
        }
    }

    /// The macros on the keyboard (none for `.empty`), when known and readable.
    public var page: MacroPage? {
        switch self {
        case .empty: try? MacroPage(macros: [])
        case .page(let page): page
        case .unknown, .unreadable: nil
        }
    }
}

/// How a restore by cable ended: the outcome as for a save, and the keys left as they were, with
/// the reason (`RestoreReceipt.skips`; none when it failed).
public struct CableRestoreOutcome: Equatable, Sendable {
    public let outcome: CableSaveOutcome
    public let skips: [RestoreSkip]

    public init(outcome: CableSaveOutcome, skips: [RestoreSkip]) {
        self.outcome = outcome
        self.skips = skips
    }

    /// The entries of `skips`.
    public var skipped: [Int] { skips.map(\.index) }
}

/// One cable connection: what has been read through it, and when to read what. Rounds every
/// 30 s: the identity until it is read (typing only waits for the next round); for a model in
/// the catalog the battery every 300 s, 60 s while charging (`BatteryPolling`), and on the next
/// round after a failure; for a writable model the lighting and palette, the keymap (once), the
/// per-key colours and the macro page until they are read, and again after a save the reread
/// could not confirm. Saves go through `applyLighting`, `applyPerKey`, `applyKeymap`,
/// `applyMacros` and `restore`.
///
/// With a `KeymapReference`, the first layer-0 read of a model code is kept as its reference
/// map (never replaced), and the per-key colours take their indices from it.
@MainActor @Observable
public final class CableConnection {
    public static let roundInterval: Duration = .seconds(30)

    public private(set) var identity: Identity?
    /// Read by cable (0x87).
    public private(set) var battery: BatteryStatus?
    /// Lighting block and palette read by cable (0x84, 0x8A), or confirmed by the last save.
    public private(set) var lighting: LightingSummary?
    /// Per-key colours read by cable (0x86), or confirmed by the last per-key save.
    public private(set) var perKey: PerKeyColors?
    /// Layer 0 of the keymap (0x83, 504 bytes), read once, or as confirmed by the last keymap save.
    public private(set) var keymap: [UInt8]?
    /// The reference map of this model code (`KeymapReference`): the first layer 0 Tecla read.
    public private(set) var keymapReference: KeymapBlock?
    /// Why there is no usable reference map (a file that is not one, or one that could not be
    /// kept); keymap saves are unavailable meanwhile.
    public private(set) var keymapReferenceProblem: String?
    /// The reference map (or, without one, `keymap`) parsed once for each physical layout of the
    /// drawing: which key each colour index lights.
    public private(set) var keyMaps: [PhysicalLayout: KeyIndexMap] = [:]
    /// What that map says about itself for `estado.txt` (`KeyIndexMap.note`).
    public private(set) var keymapNote: String?
    /// The macro page (0x85), read once, or as confirmed by the last macro save or restore.
    public private(set) var macroPage: MacroPageState = .unknown
    /// The last problem as `ErrorText`, or a note about the model.
    public private(set) var message: String?
    /// Why the keymap or the per-key colours could not be read yet; tried again every round.
    public private(set) var perKeyReadError: String?
    /// A save is running.
    public private(set) var busy = false
    /// Why the macro page could not be read (0x85), for «Macros» only: someone who only uses the
    /// lighting is not told. `nil` once it is read.
    public private(set) var macroReadError: String?
    /// How many times the macro page is tried on one connection before giving up (a new
    /// connection starts again).
    public static let macroReadAttempts = 3
    /// The macro page failed `macroReadAttempts` times on this connection: it is not tried again.
    public var macroReadStopped: Bool { macroReadFailures >= Self.macroReadAttempts }

    /// Every battery reading: the status, the raw reply, and whether it is the first of this
    /// connection (the firmware measures the battery again at plug-in).
    @ObservationIgnored public var onBattery: @MainActor (BatteryStatus, [UInt8], Bool) -> Void = { _, _, _ in }

    /// Asked before each round of `run`: `false` skips that round (nothing is read), for where
    /// nothing can be sent until the Tecla window is in front (`SystemKeyIdle.waitingForWindowFocus`),
    /// so a round would only wait for a quiet keyboard it cannot confirm. Always `true` unless set.
    @ObservationIgnored public var mayReadNow: @MainActor () -> Bool = { true }

    @ObservationIgnored private let link: any CableLink
    @ObservationIgnored private let clock: any CableClock
    @ObservationIgnored private let references: KeymapReference?
    @ObservationIgnored private var lastBattery: Duration?
    @ObservationIgnored private var closed = false
    /// `run` skipped its last round (`mayReadNow`); `roundIfSkipped` makes it up.
    @ObservationIgnored private var skippedRound = false
    /// A round is running: another one asked meanwhile is not started.
    @ObservationIgnored private var inRound = false
    /// Observed: `macroReadStopped` must reach «Macros» even when the error text repeats.
    private var macroReadFailures = 0
    /// A save that did not go through: `keymap` / `macroPage` are still the last ones known and
    /// stay published, so the editors keep their drafts, until the reread replaces them. No save
    /// can start meanwhile (`.reading`).
    private var keymapStale = false
    private var macroPageStale = false

    /// `reference`: where the reference maps are kept; without it there is none, and no keymap save.
    public init(link: any CableLink, clock: any CableClock = ContinuousCableClock(), reference: KeymapReference? = nil) {
        self.link = link
        self.clock = clock
        self.references = reference
    }

    /// The model identified, if it is in the catalog.
    public var model: KeyboardModel? { identity.flatMap { ModelCatalog.model(for: $0.code) } }

    /// Identified as a model that shares the F99 Pro's effect list.
    public var writable: Bool { model.map(CableSafetyGate.writableModels.contains) == true }

    /// Whether «Aplicar» can save the lighting now: only once it has been read by cable, so the
    /// controls start from what the keyboard holds.
    public var saveAvailability: CableSaveAvailability {
        if busy { return .saving }
        guard identity != nil else { return .identifying }
        guard writable else { return .unsupported }
        return lighting == nil ? .reading : .ready
    }

    /// As `saveAvailability`, and only once the keymap and the per-key colours have been read.
    public var perKeySaveAvailability: CableSaveAvailability {
        let lighting = saveAvailability
        guard lighting == .ready else { return lighting }
        return keymap == nil || perKey == nil ? .reading : .ready
    }

    /// `keymap` as a block.
    public var keymapBlock: KeymapBlock? { keymap.flatMap(KeymapBlock.init) }

    /// Whether «Aplicar» can save the keymap now: once layer 0 and its reference map are known.
    public var keymapSaveAvailability: CableSaveAvailability {
        if busy { return .saving }
        guard identity != nil else { return .identifying }
        guard writable else { return .unsupported }
        if keymapReference == nil, keymapReferenceProblem != nil { return .referenceUnusable }
        return keymapBlock == nil || keymapReference == nil || keymapStale ? .reading : .ready
    }

    /// Whether «Aplicar» can save the macros now: once the page has been read, and only if it is
    /// empty or one Tecla can read.
    public var macroSaveAvailability: CableSaveAvailability {
        if busy { return .saving }
        guard identity != nil else { return .identifying }
        guard writable else { return .unsupported }
        if macroPageStale { return .reading }
        switch macroPage {
        case .unknown: return .reading
        case .unreadable: return .macrosUnreadable
        case .empty, .page: return .ready
        }
    }

    /// Whether a backup can be restored now: as `keymapSaveAvailability` (the reference map is
    /// needed), and once the macro page has been read.
    public var restoreAvailability: CableSaveAvailability {
        let keys = keymapSaveAvailability
        guard keys == .ready else { return keys }
        return macroPage == .unknown || macroPageStale ? .reading : .ready
    }

    /// Rounds every 30 s until cancelled or closed.
    public func run() async {
        while !closed, !Task.isCancelled {
            if mayReadNow() {
                await round()
            } else {
                skippedRound = true
            }
            do { try await clock.sleep(for: Self.roundInterval) } catch { return }
        }
    }

    /// Whatever is due now, in order: identity, battery, lighting, keymap and per-key colours,
    /// the macro page, and the reference map until it is known.
    public func round() async {
        guard !closed, !inRound else { return }
        skippedRound = false
        inRound = true
        defer { inRound = false }
        if identity == nil { await identify() }
        if batteryDue { await readBattery() }
        if writable, lighting == nil, !closed { await readLighting() }
        if writable, keymap == nil || perKey == nil, !closed { await readPerKey() }
        if writable, macroPage == .unknown, !macroReadStopped, !closed { await readMacros() }
        if writable, keymapReference == nil, let keymap, !closed { adoptReference(keymap) }
    }

    /// The round `run` skipped last (`mayReadNow`), now, if it may read by now; nothing otherwise.
    public func roundIfSkipped() async {
        guard skippedRound, mayReadNow() else { return }
        await round()
    }

    /// The cable went away: rounds stop and whatever is still in flight is dropped.
    public func close() { closed = true }

    /// Saves the lighting (`CableLightingWriter.apply`); `nil`, sending nothing, unless
    /// `saveAvailability` is `.ready`. `beforeSending` runs once the save is marked busy.
    public func applyLighting(_ change: LightingChange, color: KeyColor?,
                              beforeSending: @MainActor () async -> Void) async -> CableSaveOutcome? {
        guard saveAvailability == .ready else { return nil }
        let link = link
        return await save(nil, forgetsPerKey: false, beforeSending) {
            try await link.apply(change, color: color.map { ($0.r, $0.g, $0.b) })
        }
    }

    /// Saves the per-key colours, switching to «Personalizado» first if needed
    /// (`CableLightingWriter.applyPerKey`); `nil` unless `perKeySaveAvailability` is `.ready`.
    public func applyPerKey(_ colors: PerKeyColors,
                            beforeSending: @MainActor () async -> Void) async -> CableSaveOutcome? {
        guard perKeySaveAvailability == .ready else { return nil }
        let link = link
        return await save(tr("Colores por tecla"), forgetsPerKey: true, beforeSending) {
            try await link.applyPerKey(colors, ensureCustomMode: true)
        }
    }

    /// Saves `changes` to layer 0 of the keymap (`CableLightingWriter.applyKeymap`), against the
    /// reference map; `nil`, sending nothing, unless `keymapSaveAvailability` is `.ready`. After
    /// a save that fails, is refused or is not confirmed the map is read again at once (0x83);
    /// meanwhile `keymapBlock` stays the last one known (and no save can start), so a draft
    /// built on it is not lost. The reread replaces it; if that read fails too, it is unknown,
    /// with why (`perKeyReadError`), and the next round reads it.
    public func applyKeymap(_ changes: [KeymapChange],
                            beforeSending: @MainActor () async -> Void) async -> CableSaveOutcome? {
        guard keymapSaveAvailability == .ready, let reference = keymapReference else { return nil }
        busy = true
        await beforeSending()
        let what = tr("Teclas")
        let outcome: CableSaveOutcome
        do {
            let receipt = try await link.applyKeymap(changes, reference: reference)
            if !closed { keymap = receipt.keymap.bytes }
            outcome = Self.saved(what, backup: receipt.backup)
        } catch {
            if !closed { keymapStale = true }
            outcome = Self.failed(what, error)
        }
        busy = false
        if keymapStale { await readKeymapAgain() }
        return outcome
    }

    /// Saves `page` as the keyboard's macro page (`CableLightingWriter.applyMacros`, with the
    /// reference map when there is one, to check the 0x83 it reads); `nil`,
    /// sending nothing, unless `macroSaveAvailability` is `.ready`. After a save that fails, is
    /// refused or is not confirmed the page is read again at once (0x85), keeping the last one
    /// known meanwhile, as for the keymap; if that read fails too, it is unknown, with why
    /// (`macroReadError`), and the next round reads it.
    public func applyMacros(_ page: MacroPage, beforeSending: @MainActor () async -> Void) async -> CableSaveOutcome? {
        guard macroSaveAvailability == .ready else { return nil }
        busy = true
        await beforeSending()
        let what = tr("Macros")
        let outcome: CableSaveOutcome
        do {
            let receipt = try await link.applyMacros(page, reference: keymapReference)
            if !closed { macroPage = MacroPageState(receipt.page.bytes) }
            outcome = Self.saved(what, backup: receipt.backup)
        } catch {
            if !closed { macroPageStale = true }
            outcome = Self.failed(what, error)
        }
        busy = false
        if macroPageStale { await readMacrosAgain() }
        return outcome
    }

    /// Puts back what `source` holds of the key map (`keys`) and the macros (`macros`)
    /// (`CableLightingWriter.restore`, against the reference map; the backup's page goes along
    /// even for keys only, so macro keys are put back only over that same page); `nil`, sending nothing, unless
    /// `restoreAvailability` is `.ready` and there is something to restore. A backup of another
    /// model code is refused with nothing sent (`RestoreError.otherKeyboard`). After a restore
    /// that fails, is refused or is not confirmed, both are read again at once, each kept as last
    /// known until its reread replaces it.
    public func restore(_ source: RestoreSource, keys: Bool, macros: Bool,
                        beforeSending: @MainActor () async -> Void) async -> CableRestoreOutcome? {
        let keymap = keys ? source.keymap : nil
        let restoresMacros = macros && source.macros != nil
        guard restoreAvailability == .ready, let reference = keymapReference, let identity,
              keymap != nil || restoresMacros else { return nil }
        let what = tr("Restaurar copia")
        guard source.code == identity.code.hex else {
            return CableRestoreOutcome(outcome: Self.failed(what, RestoreError.otherKeyboard), skips: [])
        }
        busy = true
        await beforeSending()
        let result: CableRestoreOutcome
        do {
            let receipt = try await link.restore(keymap: keymap, macros: source.macros, restoresMacros: restoresMacros,
                                                 reference: reference)
            if !closed {
                if let saved = receipt.keymap { self.keymap = saved.keymap.bytes }
                if let saved = receipt.macros { macroPage = MacroPageState(saved.page.bytes) }
            }
            // The one backup holds what the keyboard had before the restore.
            result = CableRestoreOutcome(outcome: Self.saved(what, backup: receipt.backup), skips: receipt.skips)
        } catch {
            if !closed {
                keymapStale = true
                macroPageStale = true
            }
            result = CableRestoreOutcome(outcome: Self.failed(what, error), skips: [])
        }
        busy = false
        if keymapStale { await readKeymapAgain() }
        if macroPageStale { await readMacrosAgain() }
        return result
    }

    // MARK: - Rounds

    private var batteryDue: Bool {
        guard !busy, !closed, model != nil else { return false }
        guard let lastBattery else { return true }
        return clock.now() - lastBattery >= BatteryPolling.cableInterval(battery)
    }

    private func identify() async {
        do {
            let identity = try await link.identify()
            guard !closed else { return }
            self.identity = identity
            message = ModelCatalog.model(for: identity.code) == nil
                ? tr("Modelo desconocido por cable · código %@", identity.code.hex) : nil
        } catch CableError.userTyping {
            // Tried again on the next round, without a message.
        } catch {
            fail(error)
        }
    }

    private func readBattery() async {
        do {
            let (status, raw) = try await link.readBatteryReply()
            guard !closed else { return }
            let first = battery == nil
            battery = status
            lastBattery = clock.now()
            message = nil
            onBattery(status, raw, first)
        } catch CableError.userTyping {
            // Tried again on the next round.
        } catch {
            fail(error)
        }
    }

    private func readLighting() async {
        do {
            let read = try await link.read()
            guard !closed, !busy else { return }
            lighting = LightingSummary.parse(read.block, palette: read.palette)
        } catch CableError.userTyping {
            // Tried again on the next round.
        } catch {
            fail(error)
        }
    }

    private func readPerKey() async {
        do {
            if keymap == nil {
                let keymap = try await link.readKeymap()
                guard !closed else { return }
                self.keymap = keymap
                if keymapReference == nil { paint(by: keymap) }  // until the round adopts the reference
            }
            let colors = try await link.readPerKey()
            guard !closed, !busy else { return }
            perKey = colors
            perKeyReadError = nil
        } catch CableError.userTyping {
            // Tried again on the next round.
        } catch {
            fail(error)
            if !closed, !(error is CancellationError) { perKeyReadError = ErrorText.message(for: error) }
        }
    }

    private func readMacros() async {
        do {
            let bytes = try await link.readMacros()
            guard !closed, !busy else { return }
            macroRead(bytes)
        } catch CableError.userTyping {
            // Tried again on the next round.
        } catch {
            macroReadFailed(error)
        }
    }

    /// The macro page again, after a macro save or restore that did not go through: it replaces
    /// the one kept meanwhile; if it fails, the page is unknown.
    private func readMacrosAgain() async {
        guard !closed else { return }
        guard !Task.isCancelled else {
            // Not read again now: unknown, so the next round reads it.
            macroPageStale = false
            macroPage = .unknown
            return
        }
        do {
            let bytes = try await link.readMacros()
            guard !closed, macroPageStale else { return }
            macroPageStale = false
            macroRead(bytes)
        } catch {
            guard !closed, macroPageStale else { return }
            macroPageStale = false
            macroPage = .unknown
            macroReadFailed(error)
        }
    }

    private func macroRead(_ bytes: [UInt8]) {
        macroPage = MacroPageState(bytes)
        macroReadError = nil
        macroReadFailures = 0
    }

    /// Kept to «Macros» (`macroReadError`), not the connection's `message`; counted towards
    /// `macroReadAttempts`.
    private func macroReadFailed(_ error: any Error) {
        guard !closed, !(error is CancellationError) else { return }
        macroReadFailures += 1
        macroReadError = ErrorText.message(for: error)
    }

    /// Layer 0 again, after a keymap save or restore that did not go through: it replaces the one
    /// kept meanwhile; if it fails, the map is unknown, with why (`perKeyReadError`).
    private func readKeymapAgain() async {
        guard !closed else { return }
        guard !Task.isCancelled else {
            // Not read again now: unknown, so the next round reads it.
            keymapStale = false
            keymap = nil
            return
        }
        do {
            let keymap = try await link.readKeymap()
            guard !closed, keymapStale else { return }
            keymapStale = false
            self.keymap = keymap
            if keymapReference == nil { paint(by: keymap) }
        } catch {
            guard !closed, keymapStale else { return }
            keymapStale = false
            keymap = nil
            if !(error is CancellationError) { perKeyReadError = ErrorText.message(for: error) }
        }
    }

    /// The reference map of this model code: the one kept, or `keymap` kept now as it. Paints by
    /// it. Without one there is no keymap save; tried again every round. A file that is not a
    /// reference, or one that cannot be kept, is said (`keymapReferenceProblem`); a read with no
    /// Fn is not kept, and the map is read again on the next round.
    private func adoptReference(_ keymap: [UInt8]) {
        guard let references, let code = identity?.code, let block = KeymapBlock(keymap) else { return }
        if references.stored(code: code) == .absent {
            guard block.hasFn else {
                self.keymap = nil
                return
            }
            do {
                try references.saveIfAbsent(block, code: code)
            } catch {
                keymapReferenceProblem = tr("No se pudo guardar el mapa original de este teclado: %@", ErrorText.message(for: error))
                return
            }
        }
        // Whatever the file holds now, even if another read kept it first.
        switch references.stored(code: code) {
        case .usable(let kept):
            keymapReference = kept
            keymapReferenceProblem = nil
            paint(by: kept.bytes)
        case .unusable(let url):
            keymapReferenceProblem = Self.unusableReference(url)
        case .absent:
            break
        }
    }

    static func unusableReference(_ url: URL) -> String {
        tr("El archivo del mapa original «%@» no es válido. No se cambian teclas mientras esté ahí, y Tecla no lo sobrescribe.",
           ErrorText.displayPath(url))
    }

    private func paint(by map: [UInt8]) {
        keyMaps = Dictionary(uniqueKeysWithValues: PhysicalLayout.allCases.compactMap { physical in
            KeyIndexMap.parse(map, physical: physical).map { (physical, $0) }
        })
        keymapNote = KeyIndexMap.note(for: map)
    }

    private func fail(_ error: any Error) {
        guard !closed, !(error is CancellationError) else { return }
        message = ErrorText.message(for: error)
    }

    // MARK: - Saves

    /// Busy, `beforeSending`, the write; then what the reread confirms. A save the reread could
    /// not confirm forgets the lighting (and the per-key colours for a per-key save): the
    /// keyboard may hold part of it, so the next round reads it again.
    private func save(_ what: String?, forgetsPerKey: Bool, _ beforeSending: @MainActor () async -> Void,
                      _ write: () async throws -> CableSaveReceipt) async -> CableSaveOutcome {
        busy = true
        defer { busy = false }
        await beforeSending()
        do {
            let receipt = try await write()
            if !closed {
                lighting = LightingSummary.parse(receipt.lighting.block, palette: receipt.lighting.palette)
                if forgetsPerKey, let colors = receipt.perKey { perKey = colors }
            }
            return Self.saved(what, backup: receipt.backup)
        } catch {
            if case CableError.writeNotConfirmed = error, !closed {
                lighting = nil
                if forgetsPerKey { perKey = nil }
            }
            return Self.failed(what, error)
        }
    }

    /// «Guardado y comprobado» with the backup made, or «Ya estaba así» without one.
    private static func saved(_ what: String?, backup: URL?) -> CableSaveOutcome {
        let text = backup != nil ? tr("Guardado y comprobado") : tr("Ya estaba así; no se envió nada")
        let made = backup.map { " · " + tr("copia previa %@", $0.lastPathComponent) } ?? ""
        return CableSaveOutcome(text: text, isError: false, summary: prefix(what) + text + made)
    }

    private static func failed(_ what: String?, _ error: any Error) -> CableSaveOutcome {
        let text = ErrorText.message(for: error)
        return CableSaveOutcome(text: text, isError: true, summary: prefix(what) + text)
    }

    private static func prefix(_ what: String?) -> String { what.map { "\($0) · " } ?? "" }
}
