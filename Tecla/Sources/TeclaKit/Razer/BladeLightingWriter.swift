public actor BladeLightingWriter {
    private let transport: any RazerTransport
    private let model: BladeModel
    private let idle: any KeyIdleProvider
    private let timing: BladeTiming
    private let clock: any CableClock
    private var variant: BrightnessVariant?
    private var nextSend: Duration = .zero
    private var active = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public private(set) var busyReplies = 0
    public private(set) var oddReplies = 0
    public private(set) var lastStatus: UInt8?
    public private(set) var lastReplyLength: Int?

    public init(transport: any RazerTransport, model: BladeModel, idle: any KeyIdleProvider,
                timing: BladeTiming = .standard, clock: any CableClock = ContinuousCableClock()) {
        self.transport = transport
        self.model = model
        self.idle = idle
        self.timing = timing
        self.clock = clock
    }

    // Actor methods can reenter during any await. Keep the entire operation together,
    // including the six rows, the display command and brightness verification.
    private func acquire() async {
        if active {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            active = true
        }
    }

    private func release() {
        if waiting.isEmpty { active = false } else { waiting.removeFirst().resume() }
    }

    public func identify() async throws(BladeError) -> BladeIdentity {
        await acquire()
        defer { release() }
        variant = nil
        let firmware = try await exchange(.readFirmware, step: .firmware)
        let layout = try await exchange(.readLayout, step: .layout)
        var selected = BrightnessVariant.blade
        let percent: Int
        do {
            percent = try await brightness(selected)
        } catch .rejected(step: .readBrightness, status: 3), .rejected(step: .readBrightness, status: 5) {
            selected = .led
            percent = try await brightness(selected)
        }
        variant = selected
        let (major, minor) = BladeCommand.firmware(from: firmware)
        return BladeIdentity(firmware: "v\(major).\(minor)", layoutID: BladeCommand.layoutID(from: layout),
                             brightness: percent, variant: selected)
    }

    public func readBrightness() async throws(BladeError) -> Int {
        await acquire()
        defer { release() }
        guard let variant else { throw .notIdentified }
        return try await brightness(variant)
    }

    private func brightness(_ variant: BrightnessVariant) async throws(BladeError) -> Int {
        let reply = try await exchange(.readBrightness(variant), step: .readBrightness)
        return BladeLighting.percent(forByte: BladeCommand.brightness(from: reply, variant: variant))
    }

    public func apply(_ lighting: BladeLighting) async throws(BladeError) -> BladeSaveReceipt {
        await acquire()
        defer { release() }
        guard let variant else { throw .notIdentified }
        guard (0...BladeLighting.maxBrightness).contains(lighting.brightness) else { throw .gate(.valueOutOfRange) }
        let before = busyReplies
        let commands: [BladeCommand]
        do {
            commands = try BladeCommand.effectCommands(for: lighting, model: model)
        } catch {
            throw .gate(error)
        }
        for command in commands {
            let step: BladeStep = switch command {
            case .row(let index, _): .row(index)
            case .show: .show
            default: .effect
            }
            _ = try await exchange(command, step: step)
        }
        let byte = BladeLighting.byte(forPercent: lighting.brightness)
        _ = try await exchange(.setBrightness(variant, byte), step: .setBrightness)
        let read = try? await brightness(variant)
        return BladeSaveReceipt(brightnessRead: read, busyReplies: busyReplies - before)
    }

    private func waitForIdle() async throws {
        let until = clock.now() + timing.idleGiveUp
        let required = Double(timing.idleRequired.components.seconds)
            + Double(timing.idleRequired.components.attoseconds) * 1e-18
        while idle.anyKeyDown() || idle.secondsSinceLastKeyEvent() < required {
            let left = until - clock.now()
            guard left > .zero else { throw BladeError.userTyping }
            try await clock.sleep(for: min(.milliseconds(50), left))
        }
        try Task.checkCancellation()
    }

    private func exchange(_ command: BladeCommand, step: BladeStep) async throws(BladeError) -> RazerReport {
        let request = command.report
        let wire = request.wire
        do {
            try RazerSafetyGate.check(wire, model: model)
            for _ in 0..<2 {
                let pause = nextSend - clock.now()
                if pause > .zero { try await clock.sleep(for: pause) }
                try await waitForIdle()
                defer { nextSend = clock.now() + timing.commandGap }
                lastStatus = nil
                lastReplyLength = nil
                try await transport.send(wire)
                let rereads = max(0, timing.rereads)
                for index in 0...rereads {
                    try await clock.sleep(for: index == 0 ? timing.afterSend : timing.reread)
                    try await waitForIdle()
                    let bytes = try await transport.receive()
                    lastReplyLength = bytes.count
                    guard let reply = RazerReport.parse(bytes), reply.commandClass == request.commandClass,
                          reply.commandID == request.commandID else { continue }
                    lastStatus = reply.status
                    if reply.transactionID != request.transactionID || !reply.checksumIsValid {
                        oddReplies += 1
                    }
                    switch reply.knownStatus {
                    case .ok: return reply
                    case .failed, .noResponse, .notSupported:
                        throw BladeError.rejected(step: step, status: reply.status)
                    case .busy where index == rereads:
                        busyReplies += 1
                        return reply
                    default: continue
                    }
                }
            }
            throw BladeError.noReply(step: step, lastLength: lastReplyLength)
        } catch let error as BladeError {
            throw error
        } catch let error as RazerSafetyError {
            throw .gate(error)
        } catch {
            throw .transport(String(describing: error))
        }
    }
}
