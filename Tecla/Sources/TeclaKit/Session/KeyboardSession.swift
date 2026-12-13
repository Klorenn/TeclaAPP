import Synchronization

public enum SessionError: Error, Equatable {
    case noResponse, deviceError, disconnected, userTyping
    case blocked(SafetyError)
}

/// One turn of a `KeyboardSession` (`inTurn`): what a save over the receiver may do while it
/// holds the queue. Every frame still passes `SafetyGate`.
public protocol ReceiverTurn: Sendable {
    /// `KeyboardSession.readBlock`, inside the turn.
    func read(_ block: Block) async throws -> [UInt8]
    /// Sends one write chunk and waits up to `ackTimeout` for its echo: `true` once the keyboard
    /// sends back a frame of the same command, index and total; `false` with none. An echo with
    /// the error bit is `.deviceError`. `waitForIdle` false sends even while the user types (a
    /// save that has begun writing must not stop halfway).
    func write(_ chunk: ReceiverFrame, waitForIdle: Bool, ackTimeout: Duration) async throws -> Bool
}

public enum SessionEvent: Sendable, Equatable {
    /// Each interpretable 0x0A battery notice.
    case battery(BatteryStatus)
    /// Each valid incoming 0x13 frame (20 bytes), for diagnostics.
    case frame([UInt8])
    /// Each report the transport accepted (20 bytes), emitted before any frame that answers it.
    case sent([UInt8])
}

/// Talks to the keyboard behind the receiver: one request at a time in call order, every
/// outgoing report through `SafetyGate`, nothing sent while the user types, and every pending
/// or later request failing with `.disconnected` once the input stream ends (`events` ends too).
///
/// A cancelled caller never transmits: it leaves the queue, or stops waiting for its reply, at
/// once and throws `CancellationError`.
public actor KeyboardSession {
    public nonisolated let events: AsyncStream<SessionEvent>
    public private(set) var identity: Identity?
    public var model: KeyboardModel? { identity.flatMap { ModelCatalog.model(for: $0.code) } }

    private let transport: any HIDTransport
    private let idle: any KeyIdleProvider
    private let timing: SessionTiming
    private let eventSink: AsyncStream<SessionEvent>.Continuation
    /// The task reading `inputReports`; set once in `init` (after `self` escapes, hence the
    /// lock rather than an isolated property) and cancelled in `deinit`.
    private let consumer = Mutex<Task<Void, Never>?>(nil)

    // FIFO of public requests: `busy` while one runs, later callers wait here in order.
    // A waiter is resumed with `true` when handed the turn, `false` when withdrawn on cancel.
    private var busy = false
    private var queue: [(ticket: UInt64, waiter: CheckedContinuation<Bool, Never>)] = []

    private var disconnected = false
    private var lastSend: ContinuousClock.Instant?
    private var pending: Pending?
    private var lastID: UInt64 = 0
    /// From each send until its caller is ready, incoming frames wait here, so a reply never
    /// races ahead of its `.sent` event or of the request that waits for it.
    private var holding = false
    private var held: [(frame: ReceiverFrame, raw: [UInt8])] = []
    /// The turn running `inTurn`, and whether one of its calls is in flight.
    private var activeTurn: UInt64?
    private var turnCallRunning = false

    private static let idlePoll = Duration.milliseconds(50)

    public init(transport: any HIDTransport, idle: any KeyIdleProvider, timing: SessionTiming = .standard) {
        self.transport = transport
        self.idle = idle
        self.timing = timing
        // Bounded so a session nobody listens to does not grow without limit.
        (events, eventSink) = AsyncStream.makeStream(of: SessionEvent.self, bufferingPolicy: .bufferingNewest(1024))
        let reports = transport.inputReports
        let task = Task { [weak self] in
            for await raw in reports {
                guard let self else { return }
                await self.receive(raw)
            }
            await self?.inputEnded()
        }
        consumer.withLock { $0 = task }
    }

    deinit {
        consumer.withLock { $0?.cancel() }
        eventSink.finish()
    }

    /// Asks for the model code: up to 2 attempts of `identityTimeout`.
    public func identify() async throws -> Identity {
        try await acquire()
        defer { release() }
        for _ in 0..<2 {
            guard case .frame(let reply) = try await exchange(Request.identity, timeout: timing.identityTimeout)
            else { continue }
            guard let found = Identity.parse(reply) else { throw SessionError.deviceError }
            identity = found
            return found
        }
        throw SessionError.noResponse
    }

    /// One attempt of `replyTimeout`; some models never answer (their level comes from 0x0A notices).
    public func readBattery() async throws -> BatteryStatus {
        try await acquire()
        defer { release() }
        guard case .frame(let reply) = try await exchange(Request.battery, timeout: timing.replyTimeout)
        else { throw SessionError.noResponse }
        guard let status = BatteryStatus.fromBatteryReply(reply) else { throw SessionError.deviceError }
        return status
    }

    /// `.noResponse` at once if no packet arrives within `replyTimeout` (a sleeping keyboard is
    /// not poked again). If some packets arrive but the burst is still incomplete after
    /// `burstTimeout`, the whole block is requested again, up to 3 requests in all.
    public func readBlock(_ block: Block, layer: UInt8 = 0) async throws -> [UInt8] {
        // The frame's sub field is a nibble; anything larger could not be built.
        guard layer <= 0x0F else { throw SessionError.blocked(.frameShapeNotAllowed(command: block.readCommand)) }
        try await acquire()
        defer { release() }
        return try await readBlockInTurn(block, layer: layer)
    }

    private func readBlockInTurn(_ block: Block, layer: UInt8) async throws -> [UInt8] {
        let request = Request.read(block, layer: layer)
        for _ in 0..<3 {
            switch try await exchange(request, timeout: timing.replyTimeout, burst: (block.length, timing.burstTimeout)) {
            case .burst(let data): return data
            case .incompleteBurst: continue
            case .silence, .frame: throw SessionError.noResponse
            }
        }
        throw SessionError.noResponse
    }

    /// Sends without expecting a reply.
    public func sendLive(_ frame: ReceiverFrame) async throws {
        try await acquire()
        defer { release() }
        try await transmit(frame)
        stopHolding()
    }

    /// Runs `body` as one turn of the queue: nothing else is sent until it returns (later
    /// requests wait, in order). Inside, the session is used only through the `ReceiverTurn` it
    /// gets, one call at a time; it refuses any call once the turn is over.
    public func inTurn<T: Sendable>(_ body: @Sendable (any ReceiverTurn) async throws -> T) async throws -> T {
        try await acquire()
        let id = makeID()
        activeTurn = id
        defer {
            activeTurn = nil
            release()
        }
        return try await body(SessionTurn(session: self, id: id))
    }

    /// Requests waiting behind the one running (for tests).
    var queuedRequests: Int { queue.count }

    // MARK: - Turn calls

    private struct SessionTurn: ReceiverTurn {
        let session: KeyboardSession
        let id: UInt64

        func read(_ block: Block) async throws -> [UInt8] {
            try await session.turnRead(block, turn: id)
        }

        func write(_ chunk: ReceiverFrame, waitForIdle: Bool, ackTimeout: Duration) async throws -> Bool {
            try await session.turnWrite(chunk, waitForIdle: waitForIdle, ackTimeout: ackTimeout, turn: id)
        }
    }

    private func turnRead(_ block: Block, turn: UInt64) async throws -> [UInt8] {
        try beginTurnCall(turn)
        defer { turnCallRunning = false }
        return try await readBlockInTurn(block, layer: 0)
    }

    private func turnWrite(_ chunk: ReceiverFrame, waitForIdle: Bool, ackTimeout: Duration,
                           turn: UInt64) async throws -> Bool {
        try beginTurnCall(turn)
        defer { turnCallRunning = false }
        switch try await exchange(chunk, timeout: ackTimeout, ack: true, waitForIdle: waitForIdle) {
        case .frame: return true
        case .silence, .burst, .incompleteBurst: return false
        }
    }

    /// Only the running turn, one call at a time (`CancellationError` for a turn that is over).
    private func beginTurnCall(_ turn: UInt64) throws {
        guard activeTurn == turn else { throw CancellationError() }
        precondition(!turnCallRunning, "one call at a time within a turn")
        turnCallRunning = true
    }

    // MARK: - Queue

    /// Takes the turn, in call order. A caller cancelled before getting it throws
    /// `CancellationError` without the turn (so it must not `release()`).
    private func acquire() async throws {
        try Task.checkCancellation()
        guard busy else {
            busy = true
            return
        }
        let ticket = makeID()
        let granted = await withTaskCancellationHandler {
            await withCheckedContinuation { queue.append((ticket, $0)) }
        } onCancel: {
            Task { await self.withdraw(ticket) }
        }
        guard granted else { throw CancellationError() }
    }

    private func release() {
        if queue.isEmpty { busy = false } else { queue.removeFirst().waiter.resume(returning: true) }
    }

    private func withdraw(_ ticket: UInt64) {
        guard let index = queue.firstIndex(where: { $0.ticket == ticket }) else { return }  // already has the turn
        queue.remove(at: index).waiter.resume(returning: false)
    }

    private func makeID() -> UInt64 {
        lastID &+= 1
        return lastID
    }

    // MARK: - Sending

    private enum Answer { case frame(ReceiverFrame), burst([UInt8]), silence, incompleteBurst }
    private enum Outcome { case answer(Answer), failed(any Error) }

    private struct Pending {
        let id: UInt64
        let command: UInt8
        var assembler: BurstAssembler?
        /// A write chunk's echo: only a frame of the same index and total answers.
        var ack: (index: UInt8, total: UInt8)?
        /// Some frame of the answer has arrived.
        var heardFrom = false
        let waiter: CheckedContinuation<Outcome, Never>
        var timers: [Task<Void, Never>] = []
    }

    /// Sends `request` and waits for its answer: a single frame, or a `burst` of `length` bytes,
    /// or with `ack` its echo (same command, index and total). Nothing within `timeout` gives
    /// `.silence`; a burst begun but not complete within `burst.timeout` (counted from the send)
    /// gives `.incompleteBurst`.
    private func exchange(_ request: ReceiverFrame, timeout: Duration,
                          burst: (length: Int, timeout: Duration)? = nil, ack: Bool = false,
                          waitForIdle: Bool = true) async throws -> Answer {
        try await transmit(request, waitForIdle: waitForIdle)
        let id = makeID()
        let outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { waiter in
                var waiting = Pending(id: id, command: request.command, waiter: waiter)
                if ack { waiting.ack = (request.index, request.total) }
                waiting.timers.append(expiry(of: id, after: timeout, final: false))
                if let burst {
                    waiting.assembler = BurstAssembler(command: request.command, expectedLength: burst.length)
                    waiting.timers.append(expiry(of: id, after: burst.timeout, final: true))
                }
                pending = waiting
                stopHolding()  // replies that arrived during the send
                if disconnected { finish(id, .failed(SessionError.disconnected)) }
            }
        } onCancel: {
            Task { await self.finish(id, .failed(CancellationError())) }
        }
        switch outcome {
        case .answer(let answer): return answer
        case .failed(let error): throw error
        }
    }

    private func expiry(of id: UInt64, after delay: Duration, final: Bool) -> Task<Void, Never> {
        Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            await self?.expire(id, final: final)
        }
    }

    /// Silence ends the wait at any deadline; a partly received burst only at the final one.
    private func expire(_ id: UInt64, final: Bool) {
        guard let waiting = pending, waiting.id == id else { return }
        if !waiting.heardFrom {
            finish(id, .answer(.silence))
        } else if final {
            finish(id, .answer(.incompleteBurst))
        }
    }

    /// Gate, command gap and (unless `waitForIdle` is false) idle wait, then the send. Returns
    /// with incoming frames held: the caller must call `stopHolding()`.
    private func transmit(_ frame: ReceiverFrame, waitForIdle: Bool = true) async throws {
        try Task.checkCancellation()
        try ensureConnected()
        let bytes = frame.encoded()
        do {
            try SafetyGate.check(bytes, channel: .receiver, model: model)
        } catch {
            throw SessionError.blocked(error)
        }
        try await waitForCommandGap()
        if waitForIdle { try await waitUntilIdle() }  // last, so typing during the gap still holds the send back
        try Task.checkCancellation()
        holding = true
        do {
            try await transport.send(bytes)
        } catch {
            stopHolding()
            throw disconnected ? SessionError.disconnected : error
        }
        lastSend = .now
        eventSink.yield(.sent(bytes))
    }

    private func waitForCommandGap() async throws {
        guard let lastSend else { return }
        let ready = lastSend + timing.commandGap
        if ready > .now { try await Task.sleep(until: ready, clock: .continuous) }
        try ensureConnected()
    }

    /// No key down and `idleRequired` since the last key event; polls every 50 ms, gives up
    /// after `idleGiveUp`.
    private func waitUntilIdle() async throws {
        let start = ContinuousClock.now
        while idle.anyKeyDown() || idle.secondsSinceLastKeyEvent() < timing.idleRequired.inSeconds {
            guard ContinuousClock.now - start < timing.idleGiveUp else { throw SessionError.userTyping }
            try await Task.sleep(for: Self.idlePoll)
            try ensureConnected()
        }
    }

    private func ensureConnected() throws {
        if disconnected { throw SessionError.disconnected }
    }

    // MARK: - Receiving

    private func receive(_ raw: [UInt8]) {
        // Only whole 0x13 frames. Anything else (keystrokes share this interface) is dropped
        // here, before it is stored, emitted or logged.
        guard raw.count == 20, raw[0] == ReceiverFrame.reportID, let frame = ReceiverFrame(decoding: raw)
        else { return }
        if holding { held.append((frame, raw)) } else { process(frame, raw: raw) }
    }

    private func stopHolding() {
        holding = false
        let frames = held
        held.removeAll()
        for (frame, raw) in frames { process(frame, raw: raw) }
        endEventsIfUnplugged()
    }

    private func process(_ frame: ReceiverFrame, raw: [UInt8]) {
        eventSink.yield(.frame(raw))
        if let status = BatteryStatus.fromNotice(frame) { eventSink.yield(.battery(status)) }
        guard var waiting = pending, frame.command == waiting.command else { return }
        if frame.isError { return finish(waiting.id, .failed(SessionError.deviceError)) }
        if let ack = waiting.ack {
            // Another chunk's echo (a late one, after a resend) is not this one's.
            guard frame.index == ack.index, frame.total == ack.total else { return }
            return finish(waiting.id, .answer(.frame(frame)))
        }
        guard var assembler = waiting.assembler else { return finish(waiting.id, .answer(.frame(frame))) }
        switch assembler.add(frame) {
        case .incomplete:
            waiting.assembler = assembler
            waiting.heardFrom = true
            pending = waiting
        case .complete(let data): finish(waiting.id, .answer(.burst(data)))
        case .deviceError: finish(waiting.id, .failed(SessionError.deviceError))
        }
    }

    /// Resumes request `id` exactly once; later calls for it (timers, reply, disconnect,
    /// cancellation) do nothing.
    private func finish(_ id: UInt64, _ outcome: Outcome) {
        guard let waiting = pending, waiting.id == id else { return }
        pending = nil
        waiting.timers.forEach { $0.cancel() }
        waiting.waiter.resume(returning: outcome)
    }

    private func inputEnded() {
        disconnected = true
        if let waiting = pending { finish(waiting.id, .failed(SessionError.disconnected)) }
        endEventsIfUnplugged()
    }

    /// After unplug, `events` ends once no held frame is left to report.
    private func endEventsIfUnplugged() {
        if disconnected && !holding { eventSink.finish() }
    }
}

private extension Duration {
    var inSeconds: Double { Double(components.seconds) + Double(components.attoseconds) * 1e-18 }
}
