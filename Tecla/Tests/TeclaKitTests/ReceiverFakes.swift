import Foundation
@testable import TeclaKit

/// What the user's F99 Pro sends after `5A A5` in the last packet of a 0x44 read: twelve zeros.
let zeroPadding = [UInt8](repeating: 0, count: 12)

/// An F99 Pro behind its receiver, in memory, as a save sees it through the session: every
/// chunk passes `SafetyGate` with the identified model, a write is applied once its last chunk
/// arrives (unless told not to), and every call is logged with the virtual time, whether it
/// waited for the keys, and how many backup folders existed at that moment. It echoes each chunk
/// it gets (unless told not to), and nothing ever waits for that. It starts with the real blocks
/// (docs/datos-reales). Like the session, it sends nothing for a cancelled task.
final class FakeReceiverKeyboard: ReceiverWriteLink, @unchecked Sendable {
    enum Call: Hashable, CustomStringConvertible {
        case read(UInt8), write(UInt8, index: UInt8)

        var description: String {
            switch self {
            case .read(let command): "read \(String(command, radix: 16, uppercase: true))"
            case .write(let command, let index): "write \(String(command, radix: 16, uppercase: true))#\(index)"
            }
        }
    }

    struct Entry {
        let call: Call
        let at: Duration
        let backups: Int
        let waitedForKeys: Bool
        /// The 20 bytes of a write.
        let frame: [UInt8]?
    }

    struct Chunk: Hashable {
        let command: UInt8
        let index: UInt8
    }

    private let lock = NSLock()
    private let clock: VirtualClock
    private let backupRoot: URL?
    private var _entries: [Entry] = []
    private var pages: [UInt8: [Int: [UInt8]]] = [:]
    private var wrote = false
    private var unplugged = false
    /// Per write command, in the running turn: the chunks sent, those echoed, an error reply.
    private var sentChunks: [UInt8: Set<UInt8>] = [:]
    private var echoedChunks: [UInt8: Set<UInt8>] = [:]
    private var errorReplies: Set<UInt8> = []

    var identityValue: Identity? = Identity(code: ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58]), firmware: [0x01, 0x00])
    var block: [UInt8] = realF99ProBlock
    var palettes: [UInt8] = realF99ProReceiverPalettes
    /// 378 bytes, planes R G B (0x42 / 0x02).
    var perKey: [UInt8] = realF99ProPerKey
    /// 504 bytes of layer 0 (0x41).
    var keymap: [UInt8] = realF99ProKeymap
    /// What the last packet of a 0x44 read carries after `5A A5`, past its `len`.
    var lightingPadding = zeroPadding
    /// The 14 data bytes of every 0x44 packet, when they are not `block + lightingPadding` (a
    /// reply of another shape).
    var lightingRaw: [UInt8]?
    /// The keyboard takes the chunks but keeps its old bytes.
    var ignoresWrites = false
    /// Changes one byte of what it stores for a 0x04, a 0x09 or a 0x02 (a corrupted save).
    var corruptsWrite: UInt8?
    /// It sends no chunk back.
    var neverEchoes = false
    /// Chunks it does not send back.
    var lostEchoes: Set<Chunk> = []
    /// This chunk is answered with the error bit instead of its echo.
    var errorOn: Chunk?
    /// The receiver goes away as this chunk is about to be sent: it does not leave, and neither
    /// does anything after it.
    var unpluggedAt: Chunk?
    /// Keys held during this virtual time: a write that waits for the keys gives up then.
    var typing: Range<Duration>?
    /// Every read after the first write throws this.
    var failReadsAfterWrite: (any Error)?
    /// Virtual time each read and each write takes.
    var latency = Duration.zero
    /// Runs right after each chunk has left, on the task that sent it.
    var onSend: (@Sendable (Chunk) -> Void)?
    /// Awaited as each read or chunk is about to reach the keyboard, before anything else
    /// happens to it (a test stops the save exactly there).
    var gate: (@Sendable (Call) async -> Void)?

    init(clock: VirtualClock, backupRoot: URL? = nil) {
        self.clock = clock
        self.backupRoot = backupRoot
    }

    var entries: [Entry] { lock.withLock { _entries } }
    var calls: [Call] { entries.map(\.call) }
    /// Every write chunk sent, as 20 bytes, in order.
    var frames: [[UInt8]] { entries.compactMap(\.frame) }
    var writtenCommands: [UInt8] { entries.compactMap { if case .write(let c, _) = $0.call { c } else { nil } } }
    /// Only the writes, in order.
    var writes: [Entry] { entries.filter { if case .write = $0.call { true } else { false } } }

    var identity: Identity? {
        get async { lock.withLock { identityValue } }
    }

    func inTurn<T: Sendable>(_ body: @Sendable (any ReceiverTurn) async throws -> T) async throws -> T {
        lock.withLock {
            sentChunks = [:]
            echoedChunks = [:]
            errorReplies = []
        }
        return try await body(Turn(keyboard: self))
    }

    private struct Turn: ReceiverTurn {
        let keyboard: FakeReceiverKeyboard

        func readRaw(_ block: Block) async throws -> BlockRead {
            await keyboard.gate?(.read(block.readCommand))
            return try keyboard.read(block)
        }

        func send(_ chunk: ReceiverFrame, waitForIdle: Bool) async throws {
            await keyboard.gate?(.write(chunk.command, index: chunk.index))
            try keyboard.send(chunk, waitForIdle: waitForIdle)
        }
        func echoes(of command: UInt8) async -> ReceiverBlockEcho { keyboard.echoes(of: command) }
    }

    private func read(_ requested: Block) throws -> BlockRead {
        try Task.checkCancellation()
        if lock.withLock({ unplugged }) { throw SessionError.disconnected }
        let result: Result<BlockRead, any Error> = lock.withLock {
            _entries.append(Entry(call: .read(requested.readCommand), at: clock.now(), backups: backupCount(),
                                  waitedForKeys: true, frame: nil))
            if wrote, let error = failReadsAfterWrite { return .failure(error) }
            let data: [UInt8] = switch requested {
            case .lighting: block
            case .palettes: palettes
            case .perKeyRGB: perKey
            case .keymap: keymap
            default: []
            }
            if requested == .lighting { return .success(BlockRead(data: data, raw: lightingRaw ?? data + lightingPadding)) }
            return .success(BlockRead(data: data, raw: data + [UInt8](repeating: 0, count: (14 - data.count % 14) % 14)))
        }
        clock.advance(by: latency)
        return try result.get()
    }

    private func send(_ chunk: ReceiverFrame, waitForIdle: Bool) throws {
        try Task.checkCancellation()
        let bytes = chunk.encoded()
        let id = Chunk(command: chunk.command, index: chunk.index)
        if lock.withLock({ unplugged }) { throw SessionError.disconnected }
        if waitForIdle, typing?.contains(clock.now()) == true { throw SessionError.userTyping }
        let model = identityValue.flatMap { ModelCatalog.model(for: $0.code) }
        do {
            try SafetyGate.check(bytes, channel: .receiver, model: model)
        } catch {
            throw SessionError.blocked(error)
        }
        if unpluggedAt == id {
            lock.withLock { unplugged = true }
            throw SessionError.disconnected
        }
        lock.withLock {
            _entries.append(Entry(call: .write(chunk.command, index: chunk.index), at: clock.now(),
                                  backups: backupCount(), waitedForKeys: waitForIdle, frame: bytes))
            wrote = true
            store(chunk)
            sentChunks[chunk.command, default: []].insert(chunk.index)
            if errorOn == id {
                errorReplies.insert(chunk.command)
            } else if !neverEchoes, !lostEchoes.contains(id) {
                echoedChunks[chunk.command, default: []].insert(chunk.index)
            }
        }
        onSend?(id)
        clock.advance(by: latency)
    }

    private func echoes(of command: UInt8) -> ReceiverBlockEcho {
        lock.withLock {
            ReceiverBlockEcho(command: command, sent: sentChunks[command]?.count ?? 0,
                              echoed: echoedChunks[command]?.count ?? 0, deviceError: errorReplies.contains(command))
        }
    }

    /// Keeps each chunk's data (its `len` bytes: what comes after does not count); with the last
    /// one, the block is stored (the gate has already checked the shape, so the page is whole).
    private func store(_ chunk: ReceiverFrame) {
        pages[chunk.command, default: [:]][Int(chunk.index)] = Array(chunk.payload.prefix(chunk.length))
        guard Int(chunk.index) == Int(chunk.total) - 1, let page = pages[chunk.command] else { return }
        pages[chunk.command] = nil
        let data = (0..<Int(chunk.total)).flatMap { page[$0] ?? [] }
        guard !ignoresWrites else { return }
        switch chunk.command {
        case 0x04:
            block = Array(data.prefix(128))
            if corruptsWrite == 0x04 { block[100] ^= 0x01 }
        case 0x09:
            palettes = Array(data.prefix(490))
            if corruptsWrite == 0x09 { palettes[400] ^= 0x01 }
        case 0x02:
            perKey = Array(data.prefix(378))
            if corruptsWrite == 0x02 { perKey[300] ^= 0x01 }
        default:
            break
        }
    }

    private func backupCount() -> Int {
        guard let backupRoot,
              let items = try? FileManager.default.contentsOfDirectory(atPath: backupRoot.path) else { return 0 }
        return items.count
    }
}

/// A task that can be cancelled from anywhere, once it is known.
final class TaskHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelIt: (@Sendable () -> Void)?
    private var cancelled = false

    /// The task to cancel; cancels it at once if `cancel()` already ran.
    func set<T: Sendable>(_ task: Task<T, any Error>) {
        let already = lock.withLock {
            cancelIt = { task.cancel() }
            return cancelled
        }
        if already { task.cancel() }
    }

    func cancel() {
        let action = lock.withLock {
            cancelled = true
            return cancelIt
        }
        action?()
    }
}
