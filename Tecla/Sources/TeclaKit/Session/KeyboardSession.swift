public enum SessionError: Error, Equatable {
    case noResponse, deviceError, disconnected, userTyping
    case blocked(SafetyError)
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
/// or later request failing with `.disconnected` once the input stream ends.
public actor KeyboardSession {
    public nonisolated let events: AsyncStream<SessionEvent>
    public private(set) var identity: Identity?
    public var model: KeyboardModel? { identity.flatMap { ModelCatalog.model(for: $0.code) } }

    private let transport: any HIDTransport
    private let idle: any KeyIdleProvider
    private let timing: SessionTiming
    private let eventSink: AsyncStream<SessionEvent>.Continuation

    // FIFO of public requests: `busy` while one runs, later callers wait here in order.
    private var busy = false
    private var queue: [CheckedContinuation<Void, Never>] = []

    private var disconnected = false
    private var lastSend: ContinuousClock.Instant?
    private var pending: Pending?
    private var nextRequestID: UInt64 = 0
    /// From each send until its caller is ready, incoming frames wait here, so a reply never
    /// races ahead of its `.sent` event or of the request that waits for it.
    private var holding = false
    private var held: [(frame: ReceiverFrame, raw: [UInt8])] = []

    private static let idlePoll = Duration.milliseconds(50)

    public init(transport: any HIDTransport, idle: any KeyIdleProvider, timing: SessionTiming = .standard) {
        self.transport = transport
        self.idle = idle
        self.timing = timing
        // Bounded so a session nobody listens to does not grow without limit.
        (events, eventSink) = AsyncStream.makeStream(of: SessionEvent.self, bufferingPolicy: .bufferingNewest(1024))
        let reports = transport.inputReports
        Task { [weak self] in
            for await raw in reports {
                guard let self else { return }
                await self.receive(raw)
            }
            await self?.inputEnded()
        }
    }

    deinit { eventSink.finish() }

    /// Asks for the model code: up to 2 attempts of `identityTimeout`.
    public func identify() async throws -> Identity {
        await acquire()
        defer { release() }
        for _ in 0..<2 {
            guard case .frame(let reply)? = try await exchange(Request.identity, timeout: timing.identityTimeout)
            else { continue }
            guard let found = Identity.parse(reply) else { throw SessionError.deviceError }
            identity = found
            return found
        }
        throw SessionError.noResponse
    }

    /// One attempt of `replyTimeout`; some models never answer (their level comes from 0x0A notices).
    public func readBattery() async throws -> BatteryStatus {
        await acquire()
        defer { release() }
        guard case .frame(let reply)? = try await exchange(Request.battery, timeout: timing.replyTimeout)
        else { throw SessionError.noResponse }
        guard let status = BatteryStatus.fromBatteryReply(reply) else { throw SessionError.deviceError }
        return status
    }

    /// Up to 3 whole requests while the burst stays incomplete after `burstTimeout`.
    public func readBlock(_ block: Block, layer: UInt8 = 0) async throws -> [UInt8] {
        // The frame's sub field is a nibble; anything larger could not be built.
        guard layer <= 0x0F else { throw SessionError.blocked(.frameShapeNotAllowed(command: block.readCommand)) }
        await acquire()
        defer { release() }
        let request = Request.read(block, layer: layer)
        for _ in 0..<3 {
            if case .burst(let data)? = try await exchange(request, timeout: timing.burstTimeout, burstLength: block.length) {
                return data
            }
        }
        throw SessionError.noResponse
    }

    /// Sends without expecting a reply.
    public func sendLive(_ frame: ReceiverFrame) async throws {
        await acquire()
        defer { release() }
        try await transmit(frame)
        stopHolding()
    }

    /// Requests waiting behind the one running (for tests).
    var queuedRequests: Int { queue.count }

    // MARK: - Queue

    private func acquire() async {
        guard busy else {
            busy = true
            return
        }
        await withCheckedContinuation { queue.append($0) }
    }

    private func release() {
        if queue.isEmpty { busy = false } else { queue.removeFirst().resume() }
    }

    // MARK: - Sending

    private enum Reply { case frame(ReceiverFrame), burst([UInt8]) }
    private enum Outcome { case reply(Reply), timedOut, failed(SessionError) }

    private struct Pending {
        let id: UInt64
        let command: UInt8
        var assembler: BurstAssembler?
        let waiter: CheckedContinuation<Outcome, Never>
        let timer: Task<Void, Never>
    }

    /// Sends `request` and waits up to `timeout` for its reply: a burst of `burstLength` bytes,
    /// or a single frame. Returns nil on timeout.
    private func exchange(_ request: ReceiverFrame, timeout: Duration, burstLength: Int? = nil) async throws -> Reply? {
        try await transmit(request)
        let outcome = await withCheckedContinuation { waiter in
            nextRequestID &+= 1
            let id = nextRequestID
            let timer = Task { [weak self] in
                guard (try? await Task.sleep(for: timeout)) != nil else { return }
                await self?.finish(id, .timedOut)
            }
            pending = Pending(id: id, command: request.command,
                              assembler: burstLength.map { BurstAssembler(command: request.command, expectedLength: $0) },
                              waiter: waiter, timer: timer)
            stopHolding()  // replies that arrived during the send
            if disconnected { finish(id, .failed(.disconnected)) }
        }
        switch outcome {
        case .reply(let reply): return reply
        case .timedOut: return nil
        case .failed(let error): throw error
        }
    }

    /// Gate, command gap and idle wait, then the send. Returns with incoming frames held:
    /// the caller must call `stopHolding()`.
    private func transmit(_ frame: ReceiverFrame) async throws {
        try ensureConnected()
        let bytes = frame.encoded()
        do {
            try SafetyGate.check(bytes, channel: .receiver, model: model)
        } catch {
            throw SessionError.blocked(error)
        }
        try await waitForCommandGap()
        try await waitUntilIdle()  // last, so typing during the gap still holds the send back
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
    }

    private func process(_ frame: ReceiverFrame, raw: [UInt8]) {
        eventSink.yield(.frame(raw))
        if let status = BatteryStatus.fromNotice(frame) { eventSink.yield(.battery(status)) }
        guard var request = pending, frame.command == request.command else { return }
        if frame.isError { return finish(request.id, .failed(.deviceError)) }
        guard var assembler = request.assembler else { return finish(request.id, .reply(.frame(frame))) }
        switch assembler.add(frame) {
        case .incomplete:
            request.assembler = assembler
            pending = request
        case .complete(let data): finish(request.id, .reply(.burst(data)))
        case .deviceError: finish(request.id, .failed(.deviceError))
        }
    }

    /// Resumes request `id` exactly once; later calls for it (timer, reply, disconnect) do nothing.
    private func finish(_ id: UInt64, _ outcome: Outcome) {
        guard let request = pending, request.id == id else { return }
        pending = nil
        request.timer.cancel()
        request.waiter.resume(returning: outcome)
    }

    private func inputEnded() {
        disconnected = true
        if let request = pending { finish(request.id, .failed(.disconnected)) }
    }
}

private extension Duration {
    var inSeconds: Double { Double(components.seconds) + Double(components.attoseconds) * 1e-18 }
}
