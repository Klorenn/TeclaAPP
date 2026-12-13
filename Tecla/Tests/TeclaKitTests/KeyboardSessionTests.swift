import Foundation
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

// MARK: - Turns (receiver saves)

private let ledChunks = ReceiverWrite.lighting(realF99ProBlock).chunks!

/// The chunk sent back with `changes` (checksum fixed), as a keyboard would ack it.
private func echo(_ chunk: ReceiverFrame, _ changes: [Int: UInt8] = [:]) -> [UInt8] {
    var bytes = chunk.encoded()
    for (at, value) in changes { bytes[at] = value }
    bytes[19] = ReceiverFrame.checksum(bytes[0..<19])
    return bytes
}

/// A session that has already identified `code` (0x05 on this connection).
private func sessionIdentified(as code: [UInt8], idle: FakeIdle = FakeIdle()) async throws -> (FakeTransport, KeyboardSession) {
    let (fake, session) = makeSession(idle: idle)
    fake.autoReply[0x05] = [ReceiverFrame(command: 0x05, payload: code + [0x01, 0x00]).encoded()]
    _ = try await session.identify()
    return (fake, session)
}

@Test func turnWritesEachChunkAndWaitsForItsEcho() async throws {
    let (fake, session) = try await identifiedSession()
    fake.echoes = [0x04]
    let acks = try await session.inTurn { turn in
        var acks: [Bool] = []
        for chunk in ledChunks { acks.append(try await turn.write(chunk, waitForIdle: false, ackTimeout: .milliseconds(300))) }
        return acks
    }
    #expect(acks == Array(repeating: true, count: 10))
    #expect(fake.sent == [Request.identity.encoded()] + ledChunks.map { $0.encoded() })
}

@Test func turnReadsBlocks() async throws {
    let (fake, session) = try await identifiedSession()
    fake.autoReply[0x44] = burst(0x44, lightingData)
    let data = try await session.inTurn { turn in try await turn.read(.lighting) }
    #expect(data == lightingData)
    #expect(fake.sent == [Request.identity.encoded(), Request.read(.lighting).encoded()])
}

@Test func ackMustBeTheSameChunk() async throws {
    let (fake, session) = try await identifiedSession()
    // Another chunk's echo, another total, another command: none of them is this chunk's ack.
    fake.queuedReplies[0x04] = [[echo(ledChunks[0], [3: 0x01]), echo(ledChunks[0], [2: 0x0B]),
                                 echo(ledChunks[0], [1: 0x84])]]
    let started = ContinuousClock.now
    let acked = try await session.inTurn { turn in
        try await turn.write(ledChunks[0], waitForIdle: false, ackTimeout: .milliseconds(200))
    }
    #expect(!acked)
    #expect(ContinuousClock.now - started >= .milliseconds(200))
    // A late echo of the chunk before does not ack the next one either.
    fake.queuedReplies[0x04] = [[echo(ledChunks[0])]]
    let next = try await session.inTurn { turn in
        try await turn.write(ledChunks[1], waitForIdle: false, ackTimeout: .milliseconds(100))
    }
    #expect(!next)
}

@Test func noEchoIsNotAnAck() async throws {
    let (fake, session) = try await identifiedSession()
    let acked = try await session.inTurn { turn in
        try await turn.write(ledChunks[0], waitForIdle: false, ackTimeout: .milliseconds(100))
    }
    #expect(!acked)
    #expect(fake.sent.count == 2)  // sent once: retrying is the writer's call
}

@Test func errorBitOnTheEchoIsADeviceError() async throws {
    let (fake, session) = try await identifiedSession()
    fake.queuedReplies[0x04] = [[echo(ledChunks[3], [2: 0x8A])]]
    await #expect(throws: SessionError.deviceError) {
        try await session.inTurn { turn in
            try await turn.write(ledChunks[3], waitForIdle: false, ackTimeout: .milliseconds(300))
        }
    }
}

@Test func turnHoldsEveryOtherRequestBack() async throws {
    let (fake, session) = try await identifiedSession()
    fake.echoes = [0x04]
    fake.autoReply[0x4A] = [battery95]
    let (entered, enteredSink) = AsyncStream.makeStream(of: Void.self)
    let (proceed, proceedSink) = AsyncStream.makeStream(of: Void.self)
    let turn = Task {
        try await session.inTurn { turn in
            enteredSink.yield()
            var wait = proceed.makeAsyncIterator()
            _ = await wait.next()
            for chunk in ledChunks { _ = try await turn.write(chunk, waitForIdle: false, ackTimeout: .milliseconds(300)) }
        }
    }
    var enter = entered.makeAsyncIterator()
    _ = await enter.next()
    let battery = Task { try await session.readBattery() }
    let preview = Task { try await session.sendLive(LivePreview.wholeBoard(red: 1, green: 2, blue: 3)) }
    try await waitUntil { await session.queuedRequests == 2 }
    proceedSink.yield()
    try await turn.value
    _ = try await battery.value
    try await preview.value
    let sent = fake.sent
    #expect(Array(sent[1...10]) == ledChunks.map { $0.encoded() })  // nothing slipped between the chunks
    #expect(Set(sent[11...].map { $0[1] }) == [0x4A, 0x88])
}

/// Keys held while on.
private final class TypingSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    var isOn: Bool {
        get { lock.withLock { on } }
        set { lock.withLock { on = newValue } }
    }
}

@Test func onlyTheFirstWriteWaitsForTheKeys() async throws {
    let typing = TypingSwitch()
    let (fake, session) = try await sessionIdentified(as: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58],
                                                      idle: FakeIdle(live: { typing.isOn ? (true, 0) : (false, 60) }))
    fake.echoes = [0x04]
    typing.isOn = true
    // Typing: a write that waits for the keys gives up and sends nothing.
    await #expect(throws: SessionError.userTyping) {
        try await session.inTurn { turn in
            try await turn.write(ledChunks[0], waitForIdle: true, ackTimeout: .milliseconds(100))
        }
    }
    #expect(fake.sent == [Request.identity.encoded()])
    // Once a save is writing it goes on, typing or not.
    let acked = try await session.inTurn { turn in
        try await turn.write(ledChunks[1], waitForIdle: false, ackTimeout: .milliseconds(100))
    }
    #expect(acked)
    #expect(fake.sent == [Request.identity.encoded(), ledChunks[1].encoded()])
}

@Test func turnWritesGoThroughTheGate() async throws {
    // A keymap or macro write never leaves, whatever its shape.
    let (fake, session) = try await identifiedSession()
    for command: UInt8 in [0x01, 0x02, 0x03, 0x06] {
        var shaped = ledChunks[0]
        shaped.command = command
        let chunk = shaped
        await #expect(throws: SessionError.blocked(.commandNotAllowed(command: command, channel: .receiver))) {
            try await session.inTurn { turn in try await turn.write(chunk, waitForIdle: false, ackTimeout: .milliseconds(50)) }
        }
    }
    // A lighting chunk of another shape neither.
    var shaped = ledChunks[9]
    shaped.payload = [0x5A, 0xA5, 0x01]
    let odd = shaped
    await #expect(throws: SessionError.blocked(.frameShapeNotAllowed(command: 0x04))) {
        try await session.inTurn { turn in try await turn.write(odd, waitForIdle: false, ackTimeout: .milliseconds(50)) }
    }
    #expect(fake.sent == [Request.identity.encoded()])
    // Unidentified, or a model that is not writable: no write at all.
    let (fresh, unidentified) = makeSession()
    await #expect(throws: SessionError.blocked(.commandNotAllowed(command: 0x04, channel: .receiver))) {
        try await unidentified.inTurn { turn in try await turn.write(ledChunks[0], waitForIdle: false, ackTimeout: .milliseconds(50)) }
    }
    #expect(fresh.sent.isEmpty)
    let (h108, session108) = try await sessionIdentified(as: [0x03, 0x00, 0x00, 0x00, 0x03, 0x7C])
    #expect(await session108.model == .h108)
    await #expect(throws: SessionError.blocked(.commandNotAllowed(command: 0x04, channel: .receiver))) {
        try await session108.inTurn { turn in try await turn.write(ledChunks[0], waitForIdle: false, ackTimeout: .milliseconds(50)) }
    }
    #expect(h108.sent.count == 1)
}

@Test func aTurnCannotBeUsedOnceOver() async throws {
    let (fake, session) = try await identifiedSession()
    fake.echoes = [0x04]
    let kept = try await session.inTurn { turn in turn }
    await #expect(throws: CancellationError.self) {
        try await kept.write(ledChunks[0], waitForIdle: false, ackTimeout: .milliseconds(50))
    }
    await #expect(throws: CancellationError.self) { try await kept.read(.lighting) }
    #expect(fake.sent == [Request.identity.encoded()])
}
