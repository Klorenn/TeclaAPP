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

/// Talks to the keyboard over its cable, one exchange at a time in call order. Every frame
/// passes `CableSafetyGate` with the identity read on this connection (one writer per
/// connection), nothing is sent while the user types, SETs are ≥ 30 ms apart, and each GET
/// follows its SET at once, without retries.
public actor CableLightingWriter {
    public private(set) var identity: Identity?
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
        try await acquire()
        defer { release() }
        let data = try await exchange(.battery, length: 2)
        guard let status = BatteryStatus.fromCable(data) else { throw CableError.unexpectedReply(command: 0x87) }
        return status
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
