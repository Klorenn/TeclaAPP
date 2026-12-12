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
/// nothing is sent while the user types, SETs are ≥ 30 ms apart, and each GET follows its SET at
/// once, without retries.
///
/// Saving (`apply`) is read, back up, modify, write, reread: 0x84 and 0x8A; a backup of both
/// (channel `cable`, never overwriting); 100 ms, 0x04; 100 ms, 0x0A only for a single colour that
/// fits the palette; 100 ms, 0x84 and 0x8A again, compared byte by byte with what was written.
public actor CableLightingWriter {
    public private(set) var identity: Identity?
    /// What the last successful `apply` wrote and read back.
    public private(set) var lastConfirmed: CableLighting?
    /// SETs handed to the transport on this connection.
    private var setsStarted = 0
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

    /// Battery level and charging (`0x87`), with or without an identity.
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

    /// Saves `settings` (and, for a single colour, `color` in slot 0 of the mode's palette group)
    /// and returns the folder of the backup made before the first write. 0x04 is sent only if the
    /// block changes and 0x0A only if the palette changes; with nothing to change, nothing is
    /// written (the reads and the backup still happen) and the save counts as done.
    ///
    /// Nothing is written unless: the identity read by cable is a listed model; the effect is in
    /// the F99 Pro list; brightness is 0…9 and speed 0…4; the block read has the marker and a mode
    /// whose entry fits; the palette read is 483 bytes; and the backup was saved. Only the bytes
    /// of PCH §6.3 and §7.9.4 change. The palette is written only when `color` is given, the
    /// settings are single colour, the mode has levels (not 0, 19, 275, 277) and
    /// `21·mode + 2 < 483`; the reread palette is compared only then.
    ///
    /// Giving up on the user's typing before anything was written is `notSavedWhileTyping`.
    public func apply(_ settings: LightingSettings, color: (UInt8, UInt8, UInt8)?) async throws -> URL {
        try await acquire()
        defer { release() }
        do {
            return try await save(settings, color: color)
        } catch CableError.userTyping {
            throw CableError.notSavedWhileTyping  // after a write it would be `writeNotConfirmed`
        }
    }

    private func save(_ settings: LightingSettings, color: (UInt8, UInt8, UInt8)?) async throws -> URL {
        let (identity, model) = try requireWritableModel()
        guard LightingSummary.knownEffects.contains(settings.mode) else {
            throw CableError.effectNotAllowed(settings.mode)
        }
        guard (0...LightingSettings.maxBrightness).contains(settings.brightness),
              (0...LightingSettings.maxSpeed).contains(settings.speed)
        else { throw CableError.settingsOutOfRange }

        let current = try await readLighting()
        guard LightingSettings.parse(current.block) != nil else { throw CableError.badBlock }
        // `exchange` always returns 483 bytes; a palette that is all 0x00 or all 0xFF is not trusted.
        guard current.palette.count == CableRequest.paletteLength,
              !current.palette.allSatisfy({ $0 == 0x00 }), !current.palette.allSatisfy({ $0 == 0xFF })
        else { throw CableError.badPalette }
        let block: [UInt8]
        do {
            block = try settings.applied(to: current.block)
        } catch {
            throw CableError.badBlock
        }
        let mode = settings.mode
        let paletteColor = settings.multicolor || LightingSettings.modesWithoutLevels.contains(mode)
            || 21 * mode + 2 >= CableRequest.paletteLength ? nil : color
        let palette = paletteColor
            .map { LightingSettings.palette(current.palette, settingColor: $0, mode: mode) }
            .flatMap { $0 == current.palette ? nil : $0 }  // unchanged: not written, not compared
        let writesBlock = block != current.block

        let folder = try backups.save(
            identity: identity, model: model, blocks: ["lighting": current.block, "palette": current.palette],
            lighting: LightingSummary.parse(current.block, palette: current.palette), date: Date(), channel: .cable)

        // Nothing to change: the keyboard already holds it, as just read.
        guard writesBlock || palette != nil else {
            lastConfirmed = current
            return folder
        }
        // Once a write has been handed to the transport, any failure means the keyboard may hold
        // part of the change. Before that (typing, cancelled) nothing was written: the cause stands.
        let setsBefore = setsStarted
        do {
            if writesBlock { try await send(.writeLighting(block), settle: timing.writeSettle) }
            if let palette { try await send(.writePalette(palette), settle: timing.writeSettle) }
            let rereadBlock = try await exchange(.readLighting, length: CableRequest.blockLength, settle: timing.writeSettle)
            guard rereadBlock == block else { throw CableError.writeNotConfirmed(backup: folder, mismatch: true) }
            let rereadPalette = try await exchange(.readPalette, length: CableRequest.paletteLength)
            if let palette, rereadPalette != palette {
                throw CableError.writeNotConfirmed(backup: folder, mismatch: true)
            }
            lastConfirmed = CableLighting(block: rereadBlock, palette: rereadPalette)
        } catch {
            if case CableError.writeNotConfirmed = error { throw error }
            guard setsStarted > setsBefore else { throw error }
            throw CableError.writeNotConfirmed(backup: folder, mismatch: false)
        }
        return folder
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
    func exchange(_ request: CableRequest, length: Int, settle: Duration = .zero) async throws -> [UInt8] {
        try await send(request, settle: settle)
        let reply: [UInt8]
        do {
            reply = try await transport.getFeature()
        } catch {
            throw Self.cableError(error)
        }
        lastDoneAt = clock.now()
        return try CableReply.data(reply, for: request, length: length)
    }

    /// Gate, waits (30 ms since the last SET, `settle` since the last SET or GET finished, then
    /// idle), and the SET.
    func send(_ request: CableRequest, settle: Duration = .zero) async throws {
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
        try await waitUntilIdle()  // last, so typing during the gap still holds the send back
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
