import Foundation
import Testing
@testable import TeclaKit

/// «Estático», single colour, in blue: the LED block and the palettes change.
private let estatico = LightingChange(mode: 1, brightness: nil, speed: nil, multicolor: false)
private let blue: (UInt8, UInt8, UInt8) = (0x00, 0x46, 0xFF)

private let led = (0..<10).map { FakeReceiverKeyboard.Call.write(0x04, index: UInt8($0)) }
private let pal = (0..<37).map { FakeReceiverKeyboard.Call.write(0x09, index: UInt8($0)) }

private func backupFolders(_ root: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
}

/// What a save started through `RunningSaves` ended with.
@MainActor
private final class SaveEnd<Receipt> {
    var receipt: Receipt?
    var error: (any Error)?
}

extension SaveEnd where Receipt == ReceiverSaveReceipt {
    /// The save was not confirmed: why, what was read back and the echoes.
    var notConfirmed: (reason: ReceiverSaveError.NotConfirmed, reread: ReceiverLighting?, echoes: [ReceiverBlockEcho])? {
        guard case ReceiverSaveError.writeNotConfirmed(_, let reason, let reread, let echoes)? = error else { return nil }
        return (reason, reread, echoes)
    }
}

/// What a quit found at the moment it cancelled the saves (looked at right there, with the save
/// held at that point).
private struct Quit: Sendable {
    /// A save was running: the quit has to wait.
    let running: Bool
    /// A block was marked as on its way.
    let blockInFlight: Bool

    @MainActor
    init(cancelling saves: RunningSaves) {
        running = saves.cancelForQuit()
        blockInFlight = saves.blocks.any
    }
}

private extension AsyncStream where Element: Sendable {
    /// Its first element.
    var first: Element? {
        get async {
            for await element in self { return element }
            return nil
        }
    }
}

/// An F99 Pro on the virtual clock, the saves of a run, and a writer that marks in them the
/// blocks on their way (as the app wires them).
@MainActor
private struct Fixture {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    let saves = RunningSaves()
    let keyboard: FakeReceiverKeyboard
    let writer: ReceiverLightingWriter

    init() {
        keyboard = FakeReceiverKeyboard(clock: clock, backupRoot: root)
        writer = ReceiverLightingWriter(link: keyboard, backups: BackupStore(root: root), clock: clock, inFlight: saves.blocks)
    }

    /// ⌘Q as `call` (its `occurrence`-th time) is about to reach the keyboard: the first thing
    /// `applicationShouldTerminate` does, cancelling the saves, happens exactly there. The
    /// stream says once it has.
    func quit(at call: FakeReceiverKeyboard.Call, occurrence: Int = 1) -> AsyncStream<Quit> {
        let (asked, sink) = AsyncStream.makeStream(of: Quit.self)
        let seen = Counter()
        keyboard.gate = { [saves] reached in
            guard reached == call, seen.next() == occurrence else { return }
            sink.yield(await MainActor.run { Quit(cancelling: saves) })
        }
        return asked
    }

    /// ⌘Q as the writer starts its `number`-th wait (the 50 ms after each chunk, the 500 ms
    /// before a reread).
    func quit(atWait number: Int) -> AsyncStream<Quit> {
        let (asked, sink) = AsyncStream.makeStream(of: Quit.self)
        let seen = Counter()
        clock.onSleep = { [saves] _ in
            guard seen.next() == number else { return }
            sink.yield(await MainActor.run { Quit(cancelling: saves) })
        }
        return asked
    }

    /// Starts `save` as the app does, and returns where its end will be.
    func start(_ save: @escaping @Sendable (ReceiverLightingWriter) async throws -> ReceiverSaveReceipt)
        -> SaveEnd<ReceiverSaveReceipt> {
        let end = SaveEnd<ReceiverSaveReceipt>()
        saves.start { [writer] in
            do {
                end.receipt = try await save(writer)
            } catch {
                end.error = error
            }
        }
        return end
    }

    /// The rest of the quit: waiting for the saves, here on the real clock (the writer's is the
    /// virtual one, and must not be moved by the wait).
    func waitToQuit(cap: Duration = QuitWhileSaving.cap) async -> Bool {
        await saves.waitToQuit(clock: ContinuousCableClock(), cap: cap, poll: .milliseconds(1))
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int { lock.withLock { count += 1; return count } }
}

// MARK: - A quit and the save over the receiver

/// ⌘Q during the reads before the save: the save is cancelled there. No write chunk leaves, no
/// backup is made, and the quit does not have to wait.
@MainActor
@Test func quitDuringTheInitialReadsSendsNoWriteChunk() async throws {
    for (call, before) in [(FakeReceiverKeyboard.Call.read(0x44), [FakeReceiverKeyboard.Call]()), (.read(0x49), [.read(0x44)])] {
        let fixture = Fixture()
        let asked = fixture.quit(at: call)
        let end = fixture.start { try await $0.apply(estatico, color: blue) }
        let quit = await asked.first
        #expect(quit?.running == true && quit?.blockInFlight == false)
        #expect(await fixture.waitToQuit())
        #expect(end.error is CancellationError)
        #expect(fixture.keyboard.calls == before)
        #expect(fixture.keyboard.writtenCommands.isEmpty)
        #expect(backupFolders(fixture.root).isEmpty)
        #expect(!fixture.saves.isRunning && !fixture.saves.blocks.any)
    }
}

/// ⌘Q before the very first chunk (the reads done, the backup made): it never leaves.
@MainActor
@Test func quitBeforeTheFirstChunkSendsNothing() async throws {
    let fixture = Fixture()
    let asked = fixture.quit(at: .write(0x04, index: 0))
    let end = fixture.start { try await $0.apply(estatico, color: blue) }
    #expect(await asked.first?.running == true)
    #expect(await fixture.waitToQuit())
    #expect(end.error is CancellationError)
    #expect(fixture.keyboard.calls == [.read(0x44), .read(0x49)])
    #expect(fixture.keyboard.block == realF99ProBlock && fixture.keyboard.palettes == realF99ProReceiverPalettes)
    #expect(!fixture.saves.blocks.any)
}

/// ⌘Q during chunk k of a block: chunks k…n−1 still go out, each once and at the same pace; then
/// the save ends with no other block and no reread, and the quit goes ahead.
@MainActor
@Test func quitDuringABlockLetsItFinishAndStartsNothingElse() async throws {
    // In the LED block (k = 3 of 10): the palettes never start.
    let fixture = Fixture()
    let asked = fixture.quit(at: .write(0x04, index: 3))
    let end = fixture.start { try await $0.apply(estatico, color: blue) }
    let quit = await asked.first
    #expect(quit?.running == true && quit?.blockInFlight == true)
    #expect(await fixture.waitToQuit())
    #expect(fixture.keyboard.calls == [.read(0x44), .read(0x49)] + led)
    #expect(fixture.keyboard.writes.map(\.at) == (0..<10).map { .milliseconds(50 * $0) })
    #expect(end.notConfirmed?.reason == .interrupted)
    #expect(end.notConfirmed?.reread == nil)
    #expect(end.notConfirmed?.echoes == [ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 10, deviceError: false)])
    #expect(fixture.keyboard.palettes == realF99ProReceiverPalettes)
    #expect(!fixture.saves.isRunning && !fixture.saves.blocks.any)

    // In the palettes block (k = 20 of 37): it goes whole, and nothing is read back.
    let second = Fixture()
    let askedLater = second.quit(at: .write(0x09, index: 20))
    let endLater = second.start { try await $0.apply(estatico, color: blue) }
    #expect(await askedLater.first?.blockInFlight == true)
    #expect(await second.waitToQuit())
    #expect(second.keyboard.calls == [.read(0x44), .read(0x49)] + led + pal)
    #expect(second.keyboard.writes.map(\.at) == (0..<47).map { .milliseconds(50 * $0) })
    #expect(endLater.notConfirmed?.reason == .interrupted)
    #expect(endLater.notConfirmed?.reread == nil)
    #expect(Array(second.keyboard.palettes[21...23]) == [0x00, 0x46, 0xFF])
}

/// A block is on its way when the quit's limit runs out: the quit waits for that block all the
/// same. When the wait returns, every chunk of it has left.
@MainActor
@Test func quitWaitsForABlockInFlightPastItsCap() async throws {
    let fixture = Fixture()
    let asked = fixture.quit(at: .write(0x09, index: 1))
    _ = fixture.start { try await $0.apply(estatico, color: blue) }
    #expect(await asked.first?.blockInFlight == true)
    _ = await fixture.waitToQuit(cap: .zero)
    #expect(!fixture.saves.blocks.any)
    #expect(fixture.keyboard.calls == [.read(0x44), .read(0x49)] + led + pal)
    #expect(await fixture.waitToQuit())
    #expect(fixture.keyboard.calls == [.read(0x44), .read(0x49)] + led + pal)  // and no reread after it
}

/// ⌘Q between two blocks: the second block does not start, and nothing is read back.
@MainActor
@Test func quitBetweenTwoBlocksStartsNoSecondBlock() async throws {
    // In the 50 ms after the last chunk of the LED block (its tenth wait), the palettes next.
    let fixture = Fixture()
    let asked = fixture.quit(atWait: 10)
    let end = fixture.start { try await $0.apply(estatico, color: blue) }
    #expect(await asked.first?.running == true)
    #expect(await fixture.waitToQuit())
    #expect(fixture.keyboard.calls == [.read(0x44), .read(0x49)] + led)
    #expect(end.notConfirmed?.reason == .interrupted)
    #expect(end.notConfirmed?.reread == nil)
    #expect(fixture.keyboard.palettes == realF99ProReceiverPalettes)
    #expect(!fixture.saves.isRunning && !fixture.saves.blocks.any)

    // As the first chunk of the palettes is about to be sent: it is not.
    let late = Fixture()
    let askedLate = late.quit(at: .write(0x09, index: 0))
    let endLate = late.start { try await $0.apply(estatico, color: blue) }
    #expect(await askedLate.first?.running == true)
    #expect(await late.waitToQuit())
    #expect(late.keyboard.calls == [.read(0x44), .read(0x49)] + led)
    #expect(endLate.notConfirmed?.reason == .interrupted)
    #expect(late.keyboard.palettes == realF99ProReceiverPalettes)

    // Per-key colours, in the 500 ms between the switch to «Personalizado» and its reread (the
    // eleventh wait), and at that reread: the colours are never sent.
    var bytes = realF99ProPerKey
    bytes[0] = 0xFF
    let colors = try #require(PerKeyColors.parse(bytes))
    for atReread in [false, true] {
        let painting = Fixture()
        let askedPainting = atReread ? painting.quit(at: .read(0x44), occurrence: 2) : painting.quit(atWait: 11)
        let endPainting = painting.start { try await $0.applyPerKey(colors, ensureCustomMode: true) }
        let quit = await askedPainting.first
        #expect(quit?.running == true && quit?.blockInFlight == false)
        #expect(await painting.waitToQuit())
        #expect(painting.keyboard.calls == [.read(0x44), .read(0x42)] + led)
        #expect(endPainting.notConfirmed?.reason == .interrupted)
        #expect(endPainting.notConfirmed?.reread == nil)
        #expect(painting.keyboard.perKey == realF99ProPerKey)
    }
}

/// The same as the app saves, through `ReceiverConnection`: after the block it had begun, the
/// cancelled save reads nothing back, the connection does not go and read the keyboard again,
/// and it is not left busy.
@MainActor
@Test func quitDuringASaveOfTheConnectionSendsNothingAfterTheBlock() async throws {
    let fixture = Fixture()
    let connection = ReceiverConnection(model: .f99Pro, link: fixture.writer, clock: fixture.clock)
    await connection.round()
    #expect(connection.saveAvailability == .ready)
    let before = fixture.keyboard.calls.count
    let asked = fixture.quit(at: .write(0x09, index: 5))
    let end = SaveEnd<CableSaveOutcome>()
    fixture.saves.start {
        end.receipt = await connection.applyLighting(estatico, color: KeyColor(r: blue.0, g: blue.1, b: blue.2), beforeSending: {})
    }
    #expect(await asked.first?.blockInFlight == true)
    #expect(await fixture.waitToQuit())
    #expect(Array(fixture.keyboard.calls.dropFirst(before)) == [.read(0x44), .read(0x49)] + led + pal)
    #expect(end.receipt?.isError == true)
    #expect(end.receipt?.echo == "10 de 10 trozos de 0x04 · 37 de 37 trozos de 0x09")
    #expect(!connection.busy && !fixture.saves.isRunning)
}

// MARK: - A quit and the save by cable

/// An F99 Pro on its cable, identified, and the saves of a run.
@MainActor
private struct CableFixture {
    let clock = VirtualClock()
    let root = temporaryBackupRoot()
    let saves = RunningSaves()
    let transport: FakeCableTransport
    let writer: CableLightingWriter

    init() async throws {
        transport = FakeCableTransport(clock: clock, backupRoot: root)
        writer = CableLightingWriter(transport: transport, idle: FakeIdle(), backups: BackupStore(root: root), clock: clock)
        _ = try await writer.identify()
    }

    /// ⌘Q as the SET of `command` is about to reach the keyboard.
    func quit(atSetOf command: UInt8) -> AsyncStream<Quit> {
        let (asked, sink) = AsyncStream.makeStream(of: Quit.self)
        let seen = Counter()
        transport.gate = { [saves] call in
            guard call == .set(command), seen.next() == 1 else { return }
            sink.yield(await MainActor.run { Quit(cancelling: saves) })
        }
        return asked
    }

    func startSave() -> SaveEnd<CableSaveReceipt> {
        let end = SaveEnd<CableSaveReceipt>()
        saves.start { [writer] in
            do {
                end.receipt = try await writer.apply(estatico, color: blue)
            } catch {
                end.error = error
            }
        }
        return end
    }
}

/// ⌘Q during the reads before a save by cable: the save is cancelled there, and no write report
/// is sent (by cable a block is one report, so none can be cut either).
@MainActor
@Test func quitDuringTheReadsOfACableSaveWritesNothing() async throws {
    let fixture = try await CableFixture()
    let before = fixture.transport.setCommands.count
    let asked = fixture.quit(atSetOf: 0x84)
    let end = fixture.startSave()
    #expect(await asked.first?.running == true)
    #expect(await fixture.saves.waitToQuit(clock: ContinuousCableClock(), poll: .milliseconds(1)))
    #expect(end.error is CancellationError)
    #expect(Array(fixture.transport.setCommands.dropFirst(before)) == [0x84])
    #expect(backupFolders(fixture.root).isEmpty)
    #expect(fixture.transport.block == realF99ProBlock)
}

/// ⌘Q as the first block of a save by cable goes: that report is sent, the second block (the
/// palette) is not, and nothing is read back.
@MainActor
@Test func quitBetweenTheBlocksOfACableSaveStartsNoSecondBlock() async throws {
    let fixture = try await CableFixture()
    let before = fixture.transport.setCommands.count
    let palette = fixture.transport.palette
    let asked = fixture.quit(atSetOf: 0x04)
    let end = fixture.startSave()
    #expect(await asked.first?.running == true)
    #expect(await fixture.saves.waitToQuit(clock: ContinuousCableClock(), poll: .milliseconds(1)))
    #expect(Array(fixture.transport.setCommands.dropFirst(before)) == [0x84, 0x8A, 0x04])
    guard case CableError.writeNotConfirmed(_, let mismatch)? = end.error else {
        Issue.record("expected writeNotConfirmed, got \(String(describing: end.error))")
        return
    }
    #expect(!mismatch)
    #expect(fixture.transport.palette == palette)
    #expect(fixture.transport.calls.last == .set(0x04))
}

// MARK: - The saves of a run

/// A save started is running until it ends; with none, a quit has nothing to stop or wait for.
@MainActor
@Test func runningSavesKnowWhenASaveRuns() async {
    let saves = RunningSaves()
    #expect(!saves.isRunning)
    let (release, releaseSink) = AsyncStream.makeStream(of: Void.self)
    let (done, doneSink) = AsyncStream.makeStream(of: Void.self)
    saves.start {
        for await _ in release { break }
        doneSink.yield()
    }
    #expect(saves.isRunning)
    releaseSink.yield()
    for await _ in done { break }
    #expect(await saves.waitToQuit(clock: VirtualClock()))
    #expect(!saves.isRunning)

    let idle = RunningSaves()
    #expect(!idle.cancelForQuit())
    let clock = VirtualClock()
    #expect(await idle.waitToQuit(clock: clock))
    #expect(clock.now() == .zero)
}

/// A quit cancels every save running, at once, and from then on no save starts.
@MainActor
@Test func aQuitCancelsEverySaveAndLetsNoneStart() async {
    let saves = RunningSaves()
    let cancelled = Counter()
    // Each save waits here: until it is cancelled, or until the test lets it go at its end.
    let (hold, holdSink) = AsyncStream.makeStream(of: Void.self)
    defer { holdSink.finish() }
    for _ in 0..<2 {
        saves.start {
            for await _ in hold { break }
            if Task.isCancelled { _ = cancelled.next() }
        }
    }
    #expect(saves.isRunning)
    #expect(saves.cancelForQuit())
    #expect(await saves.waitToQuit(clock: ContinuousCableClock(), cap: .seconds(2), poll: .milliseconds(1)))
    #expect(!saves.isRunning)
    #expect(cancelled.next() == 3)  // both were

    let started = Counter()
    saves.start { _ = started.next() }
    #expect(!saves.isRunning)
    for _ in 0..<20 { await Task.yield() }
    #expect(started.next() == 1)  // it never ran
    #expect(!saves.cancelForQuit())
}

// MARK: - The wait

/// The limit does not cut a block: while one is on its way the wait goes on past the cap, and
/// ends as soon as that block is over (the save cancelled, no other block can begin).
@MainActor
@Test func theCapDoesNotCutABlockInFlight() async {
    let clock = VirtualClock()
    let returned = await QuitWhileSaving.wait(clock: clock, saving: { true },
                                              sending: { clock.now() < .milliseconds(16_250) })
    #expect(!returned)
    #expect(clock.now() == .milliseconds(16_300))  // the first look after the block ended

    // The save ends while its block is being waited for: it ended, so `true`.
    let clock2 = VirtualClock()
    #expect(await QuitWhileSaving.wait(clock: clock2, saving: { clock2.now() < .seconds(17) }, sending: { true }))
    #expect(clock2.now() == .seconds(17))

    // No block on its way at the cap: the wait ends there, as before.
    let clock3 = VirtualClock()
    #expect(!(await QuitWhileSaving.wait(clock: clock3, saving: { true }, sending: { false })))
    #expect(clock3.now() == .seconds(15))

    // A block on its way before the cap, over by then: the cap stands.
    let clock4 = VirtualClock()
    #expect(!(await QuitWhileSaving.wait(clock: clock4, saving: { true }, sending: { clock4.now() < .seconds(2) })))
    #expect(clock4.now() == .seconds(15))
}

/// The writer marks a block as on its way from before its first chunk to after its last one,
/// and not between blocks, during the reads or once the save is over.
@MainActor
@Test func writerMarksTheBlocksOnTheirWay() async throws {
    let fixture = Fixture()
    let seen = Seen()
    fixture.keyboard.gate = { [blocks = fixture.saves.blocks] call in seen.note(call, blocks.any) }
    let end = fixture.start { try await $0.apply(estatico, color: blue) }
    #expect(await fixture.waitToQuit())
    #expect(end.receipt?.wroteAnything == true)
    #expect(!fixture.saves.blocks.any)
    for (call, inFlight) in seen.all {
        switch call {
        case .read: #expect(!inFlight, "\(call)")
        case .write: #expect(inFlight, "\(call)")
        }
    }
    #expect(seen.all.count == 51)
}

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(FakeReceiverKeyboard.Call, Bool)] = []
    func note(_ call: FakeReceiverKeyboard.Call, _ inFlight: Bool) { lock.withLock { entries.append((call, inFlight)) } }
    var all: [(FakeReceiverKeyboard.Call, Bool)] { lock.withLock { entries } }
}
