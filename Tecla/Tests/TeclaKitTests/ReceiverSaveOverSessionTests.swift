import Foundation
import Testing
@testable import TeclaKit

/// An F99 Pro behind its receiver at the level of the 20-byte reports, for a save through the
/// real `KeyboardSession` and `SafetyGate`: it answers 0x05 and the block reads (with what it
/// holds, so a reread sees what was written), takes the write chunks, echoes each one unless told
/// not to, and can send its own notices in the middle of a block. Every report it gets is logged.
private final class FakeRadioKeyboard: HIDTransport, @unchecked Sendable {
    let inputReports: AsyncStream<[UInt8]>
    private let input: AsyncStream<[UInt8]>.Continuation
    private let lock = NSLock()
    private var _sent: [[UInt8]] = []
    private var _sentAt: [ContinuousClock.Instant] = []
    private var pages: [UInt8: [Int: [UInt8]]] = [:]
    private var _block = realF99ProBlock
    private var _palettes = realF99ProReceiverPalettes
    private var _perKey = realF99ProPerKey

    /// What its last 0x44 packet carries after `5A A5`.
    let padding: [UInt8]
    let echoes: Bool
    /// Reports it sends on its own right after getting the write chunk at this position (0…46).
    let notices: [Int: [[UInt8]]]
    /// Runs as the write chunk at this position (0…46) arrives.
    let onWrite: (@Sendable (Int) async -> Void)?
    /// A read of this command gets only this many packets of its answer, and then nothing.
    let stallsAfter: [UInt8: Int]
    /// Runs as a read request of this command arrives.
    let onRead: (@Sendable (UInt8) -> Void)?

    init(padding: [UInt8] = zeroPadding, echoes: Bool = true, notices: [Int: [[UInt8]]] = [:],
         onWrite: (@Sendable (Int) async -> Void)? = nil, stallsAfter: [UInt8: Int] = [:],
         onRead: (@Sendable (UInt8) -> Void)? = nil) {
        self.padding = padding
        self.echoes = echoes
        self.notices = notices
        self.onWrite = onWrite
        self.stallsAfter = stallsAfter
        self.onRead = onRead
        (inputReports, input) = AsyncStream.makeStream(of: [UInt8].self)
    }

    var sent: [[UInt8]] { lock.withLock { _sent } }
    var sentAt: [ContinuousClock.Instant] { lock.withLock { _sentAt } }
    var block: [UInt8] { lock.withLock { _block } }
    var palettes: [UInt8] { lock.withLock { _palettes } }
    var perKey: [UInt8] { lock.withLock { _perKey } }

    func send(_ report: [UInt8]) async throws {
        var written: Int?
        var replies: [[UInt8]] = lock.withLock {
            _sent.append(report)
            _sentAt.append(.now)
            switch report[1] {
            case 0x05: return [ReceiverFrame(command: 0x05, payload: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58, 0x01, 0x00]).encoded()]
            case 0x44: return lightingBurst(_block, tail: padding)
            case 0x49: return Self.burst(0x49, _palettes)
            case 0x42: return Self.burst(0x42, _perKey)
            case 0x04, 0x09, 0x02:
                let position = _sent.filter { [0x04, 0x09, 0x02].contains($0[1]) }.count - 1
                written = position
                store(report)
                return (echoes ? [report] : []) + (notices[position] ?? [])
            default: return []
            }
        }
        if let packets = stallsAfter[report[1]] { replies = Array(replies.prefix(packets)) }
        for reply in replies { input.yield(reply) }
        if [0x44, 0x49, 0x42].contains(report[1]) { onRead?(report[1]) }
        if let written { await onWrite?(written) }
    }

    private func store(_ report: [UInt8]) {
        let command = report[1], total = Int(report[2]), index = Int(report[3])
        pages[command, default: [:]][index] = Array(report[5..<(5 + Int(report[4] & 0x0F))])
        guard index == total - 1, let page = pages[command] else { return }
        pages[command] = nil
        let data = (0..<total).flatMap { page[$0] ?? [] }
        switch command {
        case 0x04: _block = Array(data.prefix(128))
        case 0x09: _palettes = Array(data.prefix(490))
        default: _perKey = Array(data.prefix(378))
        }
    }

    private static func burst(_ command: UInt8, _ data: [UInt8]) -> [[UInt8]] {
        let chunks = stride(from: 0, to: data.count, by: 14).map { Array(data[$0..<min($0 + 14, data.count)]) }
        return chunks.indices.map {
            ReceiverFrame(command: command, total: UInt8(chunks.count), index: UInt8($0), payload: chunks[$0]).encoded()
        }
    }
}

private func hex(_ text: String) -> [UInt8] { text.split(separator: " ").map { UInt8($0, radix: 16)! } }

/// An unsolicited 0x0A notice with `data` after `13 0A 01 00 04`, as the F99 Pro sends them.
private func notice(_ data: [UInt8]) -> [UInt8] {
    var bytes: [UInt8] = [0x13, 0x0A, 0x01, 0x00, 0x04] + data
    bytes += [UInt8](repeating: 0, count: 19 - bytes.count)
    return bytes + [ReceiverFrame.checksum(bytes[0..<19])]
}

private let estatico = LightingChange(mode: 1, brightness: nil, speed: nil, multicolor: false)
private let blue: (UInt8, UInt8, UInt8) = (0x00, 0x46, 0xFF)
/// The waits divided by ten, on the real clock.
private let fastTiming = ReceiverTiming(chunkGap: .milliseconds(5), settle: .milliseconds(50))

private func save(over radio: FakeRadioKeyboard) async throws -> ReceiverSaveReceipt {
    let session = KeyboardSession(transport: radio, idle: FakeIdle(), timing: .fast)
    _ = try await session.identify()
    let writer = ReceiverLightingWriter(link: session, backups: BackupStore(root: temporaryBackupRoot()), timing: fastTiming)
    return try await writer.apply(estatico, color: blue)
}

/// What a single-colour «Estático» in blue puts on the radio, report by report, through the real
/// session and gate: the identity, the two reads, the ten 0x04 chunks, the 37 0x09 chunks, the
/// two rereads. Nothing else, nothing twice, and every chunk at least `chunkGap` after the one before.
@Test func saveOverTheSessionSendsTheHUBsFramesOnce() async throws {
    let radio = FakeRadioKeyboard()
    let receipt = try await save(over: radio)
    let sent = radio.sent
    #expect(sent.map { $0[1] } == [0x05, 0x44, 0x49] + Array(repeating: 0x04, count: 10)
            + Array(repeating: 0x09, count: 37) + [0x44, 0x49])
    var block = realF99ProBlock
    block[10] = 0x01
    block[59] = 0x30
    var palettes = realF99ProReceiverPalettes
    palettes[21...23] = [0x00, 0x46, 0xFF]
    let expected = (try #require(ReceiverWrite.lighting(block, padding: zeroPadding).chunks)
                    + #require(ReceiverWrite.palettes(palettes).chunks)).map { $0.encoded() }
    #expect(Array(sent[3..<50]) == expected)
    #expect(sent[1] == hex("13 44 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 58"))
    #expect(sent[2] == hex("13 49 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 5D"))
    #expect(sent[3] == hex("13 04 0A 00 0E 00 03 03 02 00 00 04 04 07 00 01 20 01 00 68"))
    #expect(sent[12] == hex("13 04 0A 09 02 5A A5 00 00 00 00 00 00 00 00 00 00 00 00 2B"))
    #expect(sent[49] == hex("13 09 25 24 08 00 00 5A A5 00 00 00 00 00 00 00 00 00 00 6C"))
    let times = radio.sentAt
    for index in 4..<50 { #expect(times[index] - times[index - 1] >= fastTiming.chunkGap) }
    #expect(times[50] - times[49] >= fastTiming.chunkGap + fastTiming.settle)
    #expect(radio.block == block && radio.palettes == palettes)
    #expect(receipt.lighting == ReceiverLighting(block: block, palettes: palettes))
    #expect(receipt.echoes == [ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 10, deviceError: false),
                               ReceiverBlockEcho(command: 0x09, sent: 37, echoed: 37, deviceError: false)])
}

/// A keyboard that echoes nothing gets the very same reports, and the save is good all the same.
@Test func saveOverTheSessionNeedsNoEcho() async throws {
    let echoing = FakeRadioKeyboard()
    _ = try await save(over: echoing)
    let silent = FakeRadioKeyboard(echoes: false)
    let receipt = try await save(over: silent)
    #expect(silent.sent == echoing.sent)
    #expect(receipt.wroteAnything)
    #expect(receipt.lighting == ReceiverLighting(block: silent.block, palettes: silent.palettes))
    #expect(receipt.echoes == [ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 0, deviceError: false),
                               ReceiverBlockEcho(command: 0x09, sent: 37, echoed: 0, deviceError: false)])
}

/// The keyboard's own notices (online, offline, a level, type 07) in the middle of both blocks:
/// the same reports leave, the same echoes are counted, and the save ends the same.
@Test func noticesMidBlockChangeNothingInASave() async throws {
    let plain = FakeRadioKeyboard()
    let expected = try await save(over: plain)
    let noisy = FakeRadioKeyboard(notices: [
        0: [notice([0x02, 0x01, 0x00])], 4: [notice([0x05, 0x49, 0x01]), notice([0x07, 0x00, 0x00])],
        9: [notice([0x02, 0x00, 0x00])], 10: [notice([0x02, 0x01, 0x00])], 30: [notice([0x05, 0x48, 0x01])],
        46: [notice([0x07, 0x00, 0x00])],
    ])
    let receipt = try await save(over: noisy)
    #expect(noisy.sent == plain.sent)
    #expect(receipt.lighting == expected.lighting)
    #expect(receipt.echoes == expected.echoes)
    #expect(receipt.echoes.allSatisfy { $0.echoed == $0.sent && !$0.deviceError })
}

/// The padding of the keyboard's last 0x44 packet travels back, through the real gate, in the
/// last 0x04 chunk.
@Test func saveOverTheSessionCarriesThePaddingBack() async throws {
    let radio = FakeRadioKeyboard(padding: [0xDE, 0xAD, 0xBE, 0xEF, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08])
    let receipt = try await save(over: radio)
    #expect(Array(radio.sent[12][0..<19]) == hex("13 04 0A 09 02 5A A5 DE AD BE EF 01 02 03 04 05 06 07 08"))
    #expect(radio.sent[12][19] == ReceiverFrame.checksum(radio.sent[12][0..<19]))
    #expect(receipt.wroteAnything)
}

/// The save's task is cancelled in the middle of the LED block, through the real session: the
/// ten chunks of that block still leave, each once; the palettes never start; nothing is read
/// back, and the save says it was interrupted.
@Test func cancelledSaveOverTheSessionFinishesTheBlockItBegan() async throws {
    let handle = TaskHandle()
    let radio = FakeRadioKeyboard(onWrite: { if $0 == 2 { handle.cancel() } })
    let (ready, readySink) = AsyncStream.makeStream(of: Void.self)
    let task = Task {
        for await _ in ready { break }
        return try await save(over: radio)
    }
    handle.set(task)
    readySink.yield()
    do {
        _ = try await task.value
        Issue.record("expected writeNotConfirmed")
    } catch ReceiverSaveError.writeNotConfirmed(_, let reason, let reread, let echoes) {
        #expect(reason == .interrupted)
        #expect(reread == nil)
        #expect(echoes == [ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 10, deviceError: false)])
    }
    #expect(radio.sent.map { $0[1] } == [0x05, 0x44, 0x49] + Array(repeating: 0x04, count: 10))
    #expect(radio.sent.last == hex("13 04 0A 09 02 5A A5 00 00 00 00 00 00 00 00 00 00 00 00 2B"))
    var block = realF99ProBlock
    block[10] = 0x01
    block[59] = 0x30
    #expect(radio.block == block)
    #expect(radio.palettes == realF99ProReceiverPalettes)
}

// MARK: - Quitting the app while a save runs

/// What a save started through `RunningSaves` ended with.
@MainActor
private final class SaveEnd {
    var receipt: ReceiverSaveReceipt?
    var error: (any Error)?
}

/// A save of blue «Estático» over `radio`, started as the app starts it: a task `saves` keeps,
/// its writer marking in `saves.blocks` the blocks on their way.
@MainActor
private func startSave(over radio: FakeRadioKeyboard, in saves: RunningSaves, timing: SessionTiming = .fast,
                       idle: FakeIdle = FakeIdle()) async throws -> SaveEnd {
    let session = KeyboardSession(transport: radio, idle: idle, timing: timing)
    _ = try await session.identify()
    let writer = ReceiverLightingWriter(link: session, backups: BackupStore(root: temporaryBackupRoot()),
                                        timing: fastTiming, inFlight: saves.blocks)
    let end = SaveEnd()
    saves.start {
        do {
            end.receipt = try await writer.apply(estatico, color: blue)
        } catch {
            end.error = error
        }
    }
    return end
}

/// A session that waits 30 s for an answer, or for the keys to rest: a quit must not.
private let patient = SessionTiming(commandGap: .milliseconds(5), identityTimeout: .milliseconds(150), replyTimeout: .seconds(30),
                                    burstTimeout: .seconds(30), idleRequired: .milliseconds(40), idleGiveUp: .seconds(30))

/// ⌘Q while the keyboard's answer to 0x44 comes slowly (three packets, then nothing; the session
/// would wait 30 s for the rest): the quit cancels the save in its read, so it ends at once and
/// no write chunk ever leaves. Before, the save went on, and a block begun late was cut by the
/// quit's 15 s.
@MainActor
@Test func quitDuringASlowReadSendsNoWriteChunk() async throws {
    let (reading, readingSink) = AsyncStream.makeStream(of: Void.self)
    let radio = FakeRadioKeyboard(stallsAfter: [0x44: 3], onRead: { if $0 == 0x44 { readingSink.yield() } })
    let saves = RunningSaves()
    let end = try await startSave(over: radio, in: saves, timing: patient)
    for await _ in reading { break }
    let asked = ContinuousClock.now
    #expect(saves.cancelForQuit())
    #expect(await saves.waitToQuit(poll: .milliseconds(1)))
    #expect(ContinuousClock.now - asked < .seconds(5))
    #expect(!saves.isRunning && !saves.blocks.any)
    #expect(end.error is CancellationError)
    #expect(radio.sent.map { $0[1] } == [0x05, 0x44])
    #expect(radio.block == realF99ProBlock && radio.palettes == realF99ProReceiverPalettes)
}

/// ⌘Q while the first chunk waits for the keys to rest (the user types from the moment the reads
/// are done): the save is cancelled in that wait. The chunk never leaves, and the quit does not
/// wait for the keys.
@MainActor
@Test func quitWhileWaitingForTheKeysSendsNoWriteChunk() async throws {
    let (waiting, waitingSink) = AsyncStream.makeStream(of: Void.self)
    let radio = FakeRadioKeyboard()
    let idle = FakeIdle(live: {
        guard radio.sent.contains(where: { $0[1] == 0x49 }) else { return (false, 60) }
        waitingSink.yield()
        return (true, 0)
    })
    let saves = RunningSaves()
    let end = try await startSave(over: radio, in: saves, timing: patient, idle: idle)
    for await _ in waiting { break }
    let asked = ContinuousClock.now
    #expect(saves.cancelForQuit())
    #expect(await saves.waitToQuit(poll: .milliseconds(1)))
    #expect(ContinuousClock.now - asked < .seconds(5))
    #expect(!saves.isRunning && !saves.blocks.any)
    #expect(end.error is CancellationError)
    #expect(radio.sent.map { $0[1] } == [0x05, 0x44, 0x49])
    #expect(radio.block == realF99ProBlock && radio.palettes == realF99ProReceiverPalettes)
}

/// ⌘Q in the middle of the palettes block, and the quit's own limit already over: the quit still
/// waits for that block. Its 37 chunks have all left when the wait returns; nothing is read back.
@MainActor
@Test func quitDuringABlockWaitsForItPastTheCap() async throws {
    let saves = RunningSaves()
    let (asked, askedSink) = AsyncStream.makeStream(of: Bool.self)
    let radio = FakeRadioKeyboard(onWrite: { position in
        guard position == 12 else { return }  // the third chunk of 0x09
        askedSink.yield(await MainActor.run { saves.cancelForQuit() && saves.blocks.any })
    })
    let end = try await startSave(over: radio, in: saves)
    for await runningWithABlockOnItsWay in asked {
        #expect(runningWithABlockOnItsWay)
        break
    }
    _ = await saves.waitToQuit(cap: .zero, poll: .milliseconds(1))
    #expect(!saves.blocks.any)
    #expect(radio.sent.map { $0[1] } == [0x05, 0x44, 0x49] + Array(repeating: 0x04, count: 10) + Array(repeating: 0x09, count: 37))
    #expect(radio.sent.last == hex("13 09 25 24 08 00 00 5A A5 00 00 00 00 00 00 00 00 00 00 6C"))
    #expect(await saves.waitToQuit(poll: .milliseconds(1)))  // and the save ends right after
    guard case ReceiverSaveError.writeNotConfirmed(_, let reason, let reread, let echoes)? = end.error else {
        Issue.record("expected writeNotConfirmed, got \(String(describing: end.error))")
        return
    }
    #expect(reason == .interrupted)
    #expect(reread == nil)
    #expect(echoes == [ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 10, deviceError: false),
                       ReceiverBlockEcho(command: 0x09, sent: 37, echoed: 37, deviceError: false)])
    #expect(radio.sent.count == 50)  // still: no reread after it
}
