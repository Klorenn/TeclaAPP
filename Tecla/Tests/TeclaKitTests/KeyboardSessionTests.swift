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
    // Well under the 500 ms reply timeout of `.fast`, so neither waited for it. 250 ms, not
    // 100: under load (Docker on the Mac, a busy machine) waking both tasks took over 100 ms.
    #expect(ContinuousClock.now - unpluggedAt < .milliseconds(250))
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

private let ledChunks = ReceiverWrite.lighting(realF99ProBlock, padding: zeroPadding).chunks!

/// The chunk sent back with `changes` (checksum fixed), as a keyboard would echo it.
private func echo(_ chunk: ReceiverFrame, _ changes: [Int: UInt8] = [:]) -> [UInt8] {
    var bytes = chunk.encoded()
    for (at, value) in changes { bytes[at] = value }
    bytes[19] = ReceiverFrame.checksum(bytes[0..<19])
    return bytes
}

/// An unsolicited 0x0A notice with `data` after `13 0A 01 00 04`, as the F99 Pro sends them.
private func notice(_ data: [UInt8]) -> [UInt8] {
    var bytes: [UInt8] = [0x13, 0x0A, 0x01, 0x00, 0x04] + data
    bytes += [UInt8](repeating: 0, count: 19 - bytes.count)
    return bytes + [ReceiverFrame.checksum(bytes[0..<19])]
}

/// What the user's F99 Pro sends on its own, at any time: online, offline, a level, and type 07.
private let realNotices = [notice([0x02, 0x01, 0x00]), notice([0x02, 0x00, 0x00]), notice([0x05, 0x49, 0x01]),
                           notice([0x07, 0x00, 0x00])]

/// A session that has already identified `code` (0x05 on this connection).
private func sessionIdentified(as code: [UInt8], idle: FakeIdle = FakeIdle()) async throws -> (FakeTransport, KeyboardSession) {
    let (fake, session) = makeSession(idle: idle)
    fake.autoReply[0x05] = [ReceiverFrame(command: 0x05, payload: code + [0x01, 0x00]).encoded()]
    _ = try await session.identify()
    return (fake, session)
}

/// Each chunk leaves once, in order; what comes back is counted, never waited for.
@Test func turnSendsEachChunkOnceAndCountsItsEcho() async throws {
    let (fake, session) = try await identifiedSession()
    fake.echoes = [0x04]
    let echoes = try await session.inTurn { turn in
        for chunk in ledChunks { try await turn.send(chunk, waitForIdle: false) }
        try await waitUntil { await turn.echoes(of: 0x04).echoed == 10 }
        return await turn.echoes(of: 0x04)
    }
    #expect(echoes == ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 10, deviceError: false))
    #expect(fake.sent == [Request.identity.encoded()] + ledChunks.map { $0.encoded() })
}

/// A keyboard that never echoes: every chunk still leaves, once, at the session's own pace, and
/// no send waits for anything.
@Test func noEchoIsNotWaitedForAndNothingIsResent() async throws {
    let (fake, session) = try await identifiedSession()
    let started = ContinuousClock.now
    let echoes = try await session.inTurn { turn in
        for chunk in ledChunks { try await turn.send(chunk, waitForIdle: false) }
        return await turn.echoes(of: 0x04)
    }
    // Ten sends 5 ms apart (`SessionTiming.fast`): far less than one old echo wait.
    #expect(ContinuousClock.now - started < .milliseconds(500))
    #expect(echoes == ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 0, deviceError: false))
    #expect(fake.sent == [Request.identity.encoded()] + ledChunks.map { $0.encoded() })
    let times = fake.sentAt
    for index in 2..<times.count { #expect(times[index] - times[index - 1] >= .milliseconds(5)) }
}

/// An echo is a frame of the same command and the index of a chunk that was sent; each chunk
/// counts once.
@Test func onlyTheSameCommandAndIndexIsAnEcho() async throws {
    let (fake, session) = try await identifiedSession()
    // To chunk 0: another chunk's index, another command, a read's reply; then its own echo, twice.
    fake.queuedReplies[0x04] = [[echo(ledChunks[0], [3: 0x01]), echo(ledChunks[0], [1: 0x84]),
                                 echo(ledChunks[0], [1: 0x44])],
                                [echo(ledChunks[1]), echo(ledChunks[1])]]
    let log = record(session)
    let (first, second) = try await session.inTurn { turn in
        try await turn.send(ledChunks[0], waitForIdle: false)
        try await waitUntil { await log.events.count >= 4 }  // sent + three frames
        let first = await turn.echoes(of: 0x04)
        try await turn.send(ledChunks[1], waitForIdle: false)
        try await waitUntil { await log.events.count >= 7 }
        return (first, await turn.echoes(of: 0x04))
    }
    #expect(first == ReceiverBlockEcho(command: 0x04, sent: 1, echoed: 0, deviceError: false))
    #expect(second == ReceiverBlockEcho(command: 0x04, sent: 2, echoed: 1, deviceError: false))
}

/// A reply with the error bit is noted; the send does not fail and the next chunks still leave.
@Test func errorBitIsRecordedAndStopsNothing() async throws {
    let (fake, session) = try await identifiedSession()
    fake.echoes = [0x04]
    fake.queuedReplies[0x04] = [[echo(ledChunks[0])], [echo(ledChunks[1])], [echo(ledChunks[2])],
                                [echo(ledChunks[3], [2: 0x8A])]]
    let echoes = try await session.inTurn { turn in
        for chunk in ledChunks { try await turn.send(chunk, waitForIdle: false) }
        try await waitUntil { await turn.echoes(of: 0x04).echoed == 9 }
        return await turn.echoes(of: 0x04)
    }
    #expect(echoes == ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 9, deviceError: true))
    #expect(fake.sent == [Request.identity.encoded()] + ledChunks.map { $0.encoded() })
}

/// The keyboard's own 0x0A notices, in the middle of a block, are neither echoes nor errors:
/// the count and the sends are the same as without them. They still reach the diagnostics.
@Test func noticesInTheMiddleOfABlockChangeNothing() async throws {
    let (fake, session) = try await identifiedSession()
    fake.echoes = [0x04]
    let log = record(session)
    let echoes = try await session.inTurn { turn in
        for (index, chunk) in ledChunks.enumerated() {
            if (2...5).contains(index) { fake.push(realNotices[index - 2]) }
            try await turn.send(chunk, waitForIdle: false)
        }
        try await waitUntil { await turn.echoes(of: 0x04).echoed == 10 }
        return (await turn.echoes(of: 0x04), await turn.echoes(of: 0x0A))
    }
    #expect(echoes.0 == ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 10, deviceError: false))
    #expect(echoes.1 == ReceiverBlockEcho(command: 0x0A, sent: 0, echoed: 0, deviceError: false))
    #expect(fake.sent == [Request.identity.encoded()] + ledChunks.map { $0.encoded() })
    let events = await log.events
    for raw in realNotices { #expect(events.contains(.frame(raw))) }
    #expect(!events.contains { if case .battery = $0 { true } else { false } })
}

/// An echo that comes after its send has returned, even much later in the turn, still counts.
@Test func aLateEchoStillCounts() async throws {
    let (fake, session) = try await identifiedSession()
    fake.autoReply[0x44] = lightingBurst()
    let echoes = try await session.inTurn { turn in
        for chunk in ledChunks { try await turn.send(chunk, waitForIdle: false) }
        fake.push(echo(ledChunks[9]))
        _ = try await turn.read(.lighting)  // while a read waits for its own answer, too
        fake.push(echo(ledChunks[4]))
        try await waitUntil { await turn.echoes(of: 0x04).echoed == 2 }
        return await turn.echoes(of: 0x04)
    }
    #expect(echoes == ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 2, deviceError: false))
}

/// Each turn counts its own chunks.
@Test func echoesAreCountedPerTurn() async throws {
    let (fake, session) = try await identifiedSession()
    fake.echoes = [0x04]
    try await session.inTurn { turn in
        try await turn.send(ledChunks[0], waitForIdle: false)
        try await waitUntil { await turn.echoes(of: 0x04).echoed == 1 }
    }
    let fresh = try await session.inTurn { turn in await turn.echoes(of: 0x04) }
    #expect(fresh == ReceiverBlockEcho(command: 0x04, sent: 0, echoed: 0, deviceError: false))
}

@Test func turnReadsBlocks() async throws {
    let (fake, session) = try await identifiedSession()
    fake.autoReply[0x44] = burst(0x44, lightingData)
    let data = try await session.inTurn { turn in try await turn.read(.lighting) }
    #expect(data == lightingData)
    #expect(fake.sent == [Request.identity.encoded(), Request.read(.lighting).encoded()])
}

/// The raw read keeps what the last 0x44 packet carries after `5A A5` (past its `len` 2): the
/// real twelve zeros, or anything else.
@Test func turnReadKeepsTheLastPacketsPadding() async throws {
    for tail in [zeroPadding, (0..<12).map { UInt8(0xC0 + $0) }] {
        let (fake, session) = try await identifiedSession()
        fake.autoReply[0x44] = lightingBurst(tail: tail)
        let read = try await session.inTurn { turn in try await turn.readRaw(.lighting) }
        #expect(read == BlockRead(data: realF99ProBlock, raw: realF99ProBlock + tail))
        #expect(try await session.readBlock(.lighting) == realF99ProBlock)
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
            for chunk in ledChunks { try await turn.send(chunk, waitForIdle: false) }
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

@Test func onlyTheFirstSendWaitsForTheKeys() async throws {
    let typing = TypingSwitch()
    let (fake, session) = try await sessionIdentified(as: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58],
                                                      idle: FakeIdle(live: { typing.isOn ? (true, 0) : (false, 60) }))
    typing.isOn = true
    // Typing: a send that waits for the keys gives up and sends nothing.
    await #expect(throws: SessionError.userTyping) {
        try await session.inTurn { turn in try await turn.send(ledChunks[0], waitForIdle: true) }
    }
    #expect(fake.sent == [Request.identity.encoded()])
    // Once a save is writing it goes on, typing or not.
    let echoes = try await session.inTurn { turn in
        try await turn.send(ledChunks[1], waitForIdle: false)
        return await turn.echoes(of: 0x04)
    }
    #expect(echoes.sent == 1)
    #expect(fake.sent == [Request.identity.encoded(), ledChunks[1].encoded()])
}

@Test func turnSendsGoThroughTheGate() async throws {
    // A keymap or macro write never leaves, whatever its shape.
    let (fake, session) = try await identifiedSession()
    for command: UInt8 in [0x01, 0x03, 0x06, 0x07, 0x0B, 0x8E] {
        for index in [0, 9] {
            var shaped = ledChunks[index]
            shaped.command = command
            let chunk = shaped
            await #expect(throws: SessionError.blocked(.commandNotAllowed(command: command, channel: .receiver))) {
                try await session.inTurn { turn in try await turn.send(chunk, waitForIdle: false) }
            }
        }
    }
    // A lighting chunk of another shape neither: the last one with `len` 3, or without `5A A5`.
    let odd = ReceiverFrame(command: 0x04, total: 10, index: 9, payload: [0x5A, 0xA5, 0x01])
    let unsigned = ReceiverFrame(command: 0x04, total: 10, index: 9, payload: [0x5A, 0x00] + zeroPadding, length: 2)
    for chunk in [odd, unsigned] {
        await #expect(throws: SessionError.blocked(.frameShapeNotAllowed(command: 0x04))) {
            try await session.inTurn { turn in try await turn.send(chunk, waitForIdle: false) }
        }
    }
    #expect(fake.sent == [Request.identity.encoded()])
    // The last chunk with the keyboard's own padding after `5A A5` does leave, as it is.
    let padded = ReceiverWrite.lighting(realF99ProBlock, padding: (1...12).map { UInt8($0) }).chunks![9]
    try await session.inTurn { turn in try await turn.send(padded, waitForIdle: false) }
    #expect(fake.sent.last == [0x13, 0x04, 0x0A, 0x09, 0x02, 0x5A, 0xA5, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 0x79])
    // Unidentified, or a model that is not writable: no write at all.
    let (fresh, unidentified) = makeSession()
    await #expect(throws: SessionError.blocked(.commandNotAllowed(command: 0x04, channel: .receiver))) {
        try await unidentified.inTurn { turn in try await turn.send(ledChunks[0], waitForIdle: false) }
    }
    #expect(fresh.sent.isEmpty)
    let (h108, session108) = try await sessionIdentified(as: [0x03, 0x00, 0x00, 0x00, 0x03, 0x7C])
    #expect(await session108.model == .h108)
    await #expect(throws: SessionError.blocked(.commandNotAllowed(command: 0x04, channel: .receiver))) {
        try await session108.inTurn { turn in try await turn.send(ledChunks[0], waitForIdle: false) }
    }
    #expect(h108.sent.count == 1)
}

/// The receiver pulled out in the middle of a block: the next send fails, nothing more leaves.
@Test func sendAfterUnplugIsDisconnected() async throws {
    let (fake, session) = try await identifiedSession()
    let log = record(session)
    await #expect(throws: SessionError.disconnected) {
        try await session.inTurn { turn in
            try await turn.send(ledChunks[0], waitForIdle: false)
            fake.unplug()
            try await waitUntil { await log.finished }
            try await turn.send(ledChunks[1], waitForIdle: false)
        }
    }
    #expect(fake.sent == [Request.identity.encoded(), ledChunks[0].encoded()])
}

@Test func aTurnCannotBeUsedOnceOver() async throws {
    let (fake, session) = try await identifiedSession()
    fake.echoes = [0x04]
    let kept = try await session.inTurn { turn in turn }
    await #expect(throws: CancellationError.self) { try await kept.send(ledChunks[0], waitForIdle: false) }
    await #expect(throws: CancellationError.self) { try await kept.read(.lighting) }
    #expect(await kept.echoes(of: 0x04) == ReceiverBlockEcho(command: 0x04, sent: 0, echoed: 0, deviceError: false))
    #expect(fake.sent == [Request.identity.encoded()])
}
