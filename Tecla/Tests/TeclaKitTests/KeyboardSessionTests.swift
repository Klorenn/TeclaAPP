import Testing
@testable import TeclaKit

/// F99 Pro identity reply (Task 2).
private let f99ProIdentity = frame([0x13,0x05,0x01,0x00,0x0A,0x03,0,0,0,0x01,0x58,0x01], sum: 0x80)
/// 0x0A battery notice (type 02): 73 %, not charging.
private let notice73 = frame([0x13,0x0A,0x01,0x00,0x04,0x02,0x49,0x00], sum: 0x6D)
/// 0x0A notice of another type (05): not a battery notice.
private let notice05 = frame([0x13,0x0A,0x01,0x00,0x04,0x05,0x49,0x01], sum: 0x71)
private let notice73Event = SessionEvent.battery(BatteryStatus(percent: 73, isCharging: false))
private let lightingData = (0..<128).map { UInt8($0) }
private let paletteData = (0..<490).map { UInt8(truncatingIfNeeded: $0 * 7) }

/// `data` split into 14-byte packets of a `command` burst, in index order.
private func burst(_ command: UInt8, _ data: [UInt8]) -> [[UInt8]] {
    let chunks = stride(from: 0, to: data.count, by: 14).map { Array(data[$0..<min($0 + 14, data.count)]) }
    return chunks.indices.map {
        ReceiverFrame(command: command, total: UInt8(chunks.count), index: UInt8($0), payload: chunks[$0]).encoded()
    }
}

private func makeSession(idle: FakeIdle = FakeIdle()) -> (FakeTransport, KeyboardSession) {
    let fake = FakeTransport()
    return (fake, KeyboardSession(transport: fake, idle: idle, timing: .fast))
}

/// A session that has already identified an F99 Pro (reads need a known model).
private func identifiedSession() async throws -> (FakeTransport, KeyboardSession) {
    let (fake, session) = makeSession()
    fake.autoReply[0x05] = [f99ProIdentity]
    _ = try await session.identify()
    return (fake, session)
}

/// Reply to 0x4A: 95 %, not charging (Task 2).
private let battery95 = frame([0x13,0x4A,0x01,0x00,0x02,0x5F,0x01], sum: 0xC0)

private actor EventLog {
    private(set) var events: [SessionEvent] = []
    private(set) var finished = false
    func append(_ event: SessionEvent) { events.append(event) }
    func finish() { finished = true }
}

/// Collects every event the session emits, and notes when the stream ends.
private func record(_ session: KeyboardSession) -> EventLog {
    let log = EventLog()
    Task {
        for await event in session.events { await log.append(event) }
        await log.finish()
    }
    return log
}

private struct WaitTimedOut: Error {}

private func waitUntil(_ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !(await condition()) {
        guard ContinuousClock.now < deadline else { throw WaitTimedOut() }
        try await Task.sleep(for: .milliseconds(1))
    }
}

@Test func identifyF99ProSetsModel() async throws {
    let (fake, session) = makeSession()
    fake.autoReply[0x05] = [f99ProIdentity]
    let identity = try await session.identify()
    #expect(identity.code == ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58]))
    #expect(await session.identity == identity)
    #expect(await session.model == .f99Pro)
    #expect(fake.sent == [Request.identity.encoded()])
}

@Test func identifyTimeoutIsNoResponse() async {
    let (fake, session) = makeSession()
    await #expect(throws: SessionError.noResponse) { try await session.identify() }
    #expect(fake.sent == [Request.identity.encoded(), Request.identity.encoded()])
    #expect(await session.model == nil)
}

@Test func batteryBlockedUntilIdentified() async {
    let (fake, session) = makeSession()
    await #expect(throws: SessionError.blocked(.commandNotAllowed(command: 0x4A, channel: .receiver))) {
        try await session.readBattery()
    }
    #expect(fake.sent.isEmpty)
}

@Test func batteryNoReplyIsNoResponse() async throws {
    let (fake, session) = try await identifiedSession()
    await #expect(throws: SessionError.noResponse) { try await session.readBattery() }
    #expect(fake.sent == [Request.identity.encoded(), Request.battery.encoded()])
}

@Test func noticesBecomeBatteryEvents() async throws {
    let (fake, session) = makeSession()
    let log = record(session)
    fake.push(notice73)
    try await waitUntil { await log.events.count >= 2 }
    #expect(await log.events == [.frame(notice73), notice73Event])
}

@Test func nonBatteryNoticesOnlyGoToDiagnostics() async throws {
    let (fake, session) = makeSession()
    let log = record(session)
    fake.push(notice05)
    fake.push(notice73)
    try await waitUntil { await log.events.count >= 3 }
    #expect(await log.events == [.frame(notice05), .frame(notice73), notice73Event])
}

@Test func keystrokeReportsAreDropped() async throws {
    let (fake, session) = makeSession()
    let log = record(session)
    // The notice relabelled as keystroke report 0x04 with its checksum fixed: only the report ID differs.
    var disguised = notice73
    disguised[0] = 0x04
    disguised[19] = ReceiverFrame.checksum(disguised[0..<19])
    fake.push([0x04] + Array(repeating: 0, count: 19))
    fake.push(disguised)
    fake.push(Array(notice73.dropFirst()))  // 19 bytes: no report ID to prove it is 0x13
    try await Task.sleep(for: .milliseconds(200))
    #expect(await log.events.isEmpty)
    fake.push(notice73)  // still listening, and nothing from above was queued ahead of it
    try await waitUntil { await log.events.count >= 2 }
    #expect(await log.events == [.frame(notice73), notice73Event])
}

@Test func requestsAreSerialized() async throws {
    let (fake, session) = try await identifiedSession()
    let log = record(session)
    let lighting = Task { try await session.readBlock(.lighting) }
    try await waitUntil { fake.sent.count == 2 }
    let palettes = Task { try await session.readBlock(.palettes) }
    try await waitUntil { await session.queuedRequests == 1 }
    #expect(fake.sent.count == 2)  // queued behind the read in flight, not sent
    let lightingPackets = burst(0x44, lightingData)
    lightingPackets.forEach(fake.push)
    #expect(try await lighting.value == lightingData)
    try await waitUntil { fake.sent.count == 3 }
    #expect(fake.sent[2] == Request.read(.palettes).encoded())
    burst(0x49, paletteData).forEach(fake.push)
    #expect(try await palettes.value == paletteData)
    // The second request went out only after the packet that completed the first one.
    let events = await log.events
    let completedFirst = try #require(events.firstIndex(of: .frame(lightingPackets.last!)))
    let sentSecond = try #require(events.firstIndex(of: .sent(Request.read(.palettes).encoded())))
    #expect(sentSecond > completedFirst)
}

@Test func unplugFailsPendingFast() async throws {
    let (fake, session) = try await identifiedSession()
    let inFlight = Task { try await session.readBlock(.lighting) }
    try await waitUntil { fake.sent.count == 2 }
    let queued = Task { try await session.readBlock(.macros) }
    try await waitUntil { await session.queuedRequests == 1 }
    let unpluggedAt = ContinuousClock.now
    fake.unplug()
    await #expect(throws: SessionError.disconnected) { try await inFlight.value }
    await #expect(throws: SessionError.disconnected) { try await queued.value }
    #expect(ContinuousClock.now - unpluggedAt < .milliseconds(100))
    await #expect(throws: SessionError.disconnected) { try await session.readBattery() }
    #expect(fake.sent.count == 2)
}

@Test func waitsWhileKeyHeldThenGivesUp() async {
    let (fake, session) = makeSession(idle: FakeIdle(anyKeyDown: true))
    fake.autoReply[0x05] = [f99ProIdentity]
    let start = ContinuousClock.now
    await #expect(throws: SessionError.userTyping) { try await session.identify() }
    #expect(ContinuousClock.now - start >= .milliseconds(300))
    #expect(fake.sent.isEmpty)
}

@Test func sendsOnceKeysReleased() async throws {
    let start = ContinuousClock.now
    let (fake, session) = makeSession(idle: .stopsTyping(after: 0.1))
    fake.autoReply[0x05] = [f99ProIdentity]
    _ = try await session.identify()
    #expect(fake.sent == [Request.identity.encoded()])
    // Released at 0.1 s, then idleRequired (0.04 s) without key events.
    #expect(fake.sentAt[0] - start >= .milliseconds(140))
}

@Test func readBlockRetriesIncompleteBurst() async throws {
    let (fake, session) = try await identifiedSession()
    let packets = burst(0x44, lightingData)
    #expect(packets.count == 10)
    fake.queuedReplies[0x44] = [Array(packets.prefix(9)), packets]  // first burst lacks packet 9
    #expect(try await session.readBlock(.lighting) == lightingData)
    #expect(fake.sent.filter { $0[1] == 0x44 } == [Request.read(.lighting).encoded(), Request.read(.lighting).encoded()])
}

@Test func sentReportsAreEmitted() async throws {
    let (fake, session) = makeSession()
    let log = record(session)
    fake.autoReply[0x05] = [f99ProIdentity]
    _ = try await session.identify()
    try await waitUntil { await log.events.count >= 2 }
    #expect(await log.events == [.sent(Request.identity.encoded()), .frame(f99ProIdentity)])
}

@Test func replyDuringSlowSendIsKept() async throws {
    let (fake, session) = makeSession()
    let log = record(session)
    fake.autoReply[0x05] = [f99ProIdentity]
    fake.sendLatency = .milliseconds(20)  // the reply arrives while send is still running
    _ = try await session.identify()
    #expect(fake.sent == [Request.identity.encoded()])
    try await waitUntil { await log.events.count >= 2 }
    #expect(await log.events == [.sent(Request.identity.encoded()), .frame(f99ProIdentity)])
}

@Test func errorReplyIsDeviceError() async {
    let (fake, session) = makeSession()
    fake.autoReply[0x05] = [ReceiverFrame(command: 0x05, total: 0x81).encoded()]
    await #expect(throws: SessionError.deviceError) { try await session.identify() }
    #expect(fake.sent == [Request.identity.encoded()])
    #expect(await session.identity == nil)
}

@Test func liveFramesAreGatedThenSent() async throws {
    let red = LivePreview.wholeBoard(red: 0xFF, green: 0, blue: 0)
    let (fake, session) = makeSession()
    await #expect(throws: SessionError.blocked(.commandNotAllowed(command: 0x88, channel: .receiver))) {
        try await session.sendLive(red)
    }
    #expect(fake.sent.isEmpty)
    fake.autoReply[0x05] = [f99ProIdentity]
    _ = try await session.identify()
    try await session.sendLive(red)
    #expect(fake.sent == [Request.identity.encoded(), red.encoded()])
}

@Test func silentBlockReadIsNoResponseWithoutRetry() async throws {
    let (fake, session) = try await identifiedSession()
    let start = ContinuousClock.now
    await #expect(throws: SessionError.noResponse) { try await session.readBlock(.lighting) }
    let elapsed = ContinuousClock.now - start
    #expect(fake.sent == [Request.identity.encoded(), Request.read(.lighting).encoded()])  // asked once
    #expect(elapsed >= .milliseconds(500) && elapsed < .seconds(1))  // replyTimeout, not burstTimeout (2 s)
}

@Test func eventsFinishOnUnplug() async throws {
    let (fake, session) = makeSession()
    let log = record(session)
    fake.push(notice73)
    fake.unplug()
    try await waitUntil { await log.finished }
    #expect(await log.events == [.frame(notice73), notice73Event])
}

@Test func cancelledQueuedRequestNeverSends() async throws {
    let (fake, session) = try await identifiedSession()
    let packets = burst(0x44, lightingData)
    let inFlight = Task { try await session.readBlock(.lighting) }
    try await waitUntil { fake.sent.count == 2 }
    fake.push(packets[0])
    let queued = Task { try await session.readBlock(.macros) }
    try await waitUntil { await session.queuedRequests == 1 }
    queued.cancel()
    await #expect(throws: CancellationError.self) { try await queued.value }
    #expect(await session.queuedRequests == 0)  // left the queue while the first read was still in flight
    packets.dropFirst().forEach(fake.push)
    #expect(try await inFlight.value == lightingData)
    fake.autoReply[0x4A] = [battery95]
    #expect(try await session.readBattery() == BatteryStatus(percent: 95, isCharging: false))
    #expect(fake.sent == [Request.identity.encoded(), Request.read(.lighting).encoded(), Request.battery.encoded()])
}

@Test func cancellingBurstWaitFreesQueue() async throws {
    let (fake, session) = try await identifiedSession()
    let reading = Task { try await session.readBlock(.lighting) }
    try await waitUntil { fake.sent.count == 2 }
    fake.push(burst(0x44, lightingData)[0])  // part of the burst: it would wait for burstTimeout, then re-send
    fake.autoReply[0x4A] = [battery95]
    let battery = Task { try await session.readBattery() }
    try await waitUntil { await session.queuedRequests == 1 }
    let cancelledAt = ContinuousClock.now
    reading.cancel()
    await #expect(throws: CancellationError.self) { try await reading.value }
    #expect(try await battery.value == BatteryStatus(percent: 95, isCharging: false))
    #expect(ContinuousClock.now - cancelledAt < .milliseconds(200))  // burstTimeout is 2 s
    #expect(fake.sent == [Request.identity.encoded(), Request.read(.lighting).encoded(), Request.battery.encoded()])
}

@Test func cancelWhileWaitingForKeysNeverSends() async throws {
    let (polls, polled) = AsyncStream.makeStream(of: Void.self)
    let idle = FakeIdle(live: {
        polled.yield()
        return (true, 0)
    })
    let (fake, session) = makeSession(idle: idle)
    fake.autoReply[0x05] = [f99ProIdentity]
    let identifying = Task { try await session.identify() }
    var poll = polls.makeAsyncIterator()
    _ = await poll.next()  // now inside the idle wait
    let cancelledAt = ContinuousClock.now
    identifying.cancel()
    await #expect(throws: CancellationError.self) { try await identifying.value }
    #expect(ContinuousClock.now - cancelledAt < .milliseconds(100))  // idleGiveUp is 0.3 s
    #expect(fake.sent.isEmpty)
}

@Test func readBlockLayerOutOfRangeIsBlocked() async throws {
    let (fake, session) = try await identifiedSession()
    await #expect(throws: SessionError.blocked(.frameShapeNotAllowed(command: 0x41))) {
        try await session.readBlock(.keymap, layer: 2)
    }
    await #expect(throws: SessionError.blocked(.frameShapeNotAllowed(command: 0x41))) {
        try await session.readBlock(.keymap, layer: 0xFF)  // would not even fit the frame's nibble
    }
    #expect(fake.sent == [Request.identity.encoded()])
}
