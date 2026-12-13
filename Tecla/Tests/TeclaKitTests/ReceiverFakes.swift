import Foundation
@testable import TeclaKit

/// An F99 Pro behind its receiver, in memory, as a save sees it through the session: every
/// chunk passes `SafetyGate` with the identified model, a write is applied once its last chunk
/// arrives (unless told not to), and every call is logged with the virtual time, whether it
/// waited for the keys, and how many backup folders existed at that moment. It starts with the
/// real blocks (docs/datos-reales).
final class FakeReceiverKeyboard: ReceiverWriteLink, @unchecked Sendable {
    enum Call: Equatable, CustomStringConvertible {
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

    var identityValue: Identity? = Identity(code: ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58]), firmware: [0x01, 0x00])
    var block: [UInt8] = realF99ProBlock
    var palettes: [UInt8] = realF99ProReceiverPalettes
    /// 378 bytes, planes R G B (0x42 / 0x02).
    var perKey: [UInt8] = realF99ProPerKey
    /// 504 bytes of layer 0 (0x41).
    var keymap: [UInt8] = realF99ProKeymap
    /// The keyboard takes the chunks but keeps its old bytes.
    var ignoresWrites = false
    /// Changes one byte of what it stores for a 0x04, a 0x09 or a 0x02 (a corrupted save).
    var corruptsWrite: UInt8?
    /// Echoes lost: each time a chunk is sent, one is taken off its count and it gets no echo.
    var lostEchoes: [Chunk: Int] = [:]
    /// This chunk is answered with the error bit.
    var errorOn: Chunk?
    /// Keys held during this virtual time: a write that waits for the keys gives up then.
    var typing: Range<Duration>?
    /// Every read after the first write throws this.
    var failReadsAfterWrite: (any Error)?
    /// Virtual time each read and each write takes.
    var latency = Duration.zero

    init(clock: VirtualClock, backupRoot: URL? = nil) {
        self.clock = clock
        self.backupRoot = backupRoot
    }

    var entries: [Entry] { lock.withLock { _entries } }
    var calls: [Call] { entries.map(\.call) }
    /// Every write chunk sent, as 20 bytes, in order.
    var frames: [[UInt8]] { entries.compactMap(\.frame) }
    var writtenCommands: [UInt8] { entries.compactMap { if case .write(let c, _) = $0.call { c } else { nil } } }

    var identity: Identity? {
        get async { lock.withLock { identityValue } }
    }

    func inTurn<T: Sendable>(_ body: @Sendable (any ReceiverTurn) async throws -> T) async throws -> T {
        try await body(Turn(keyboard: self))
    }

    private struct Turn: ReceiverTurn {
        let keyboard: FakeReceiverKeyboard

        func read(_ block: Block) async throws -> [UInt8] { try keyboard.read(block) }

        func write(_ chunk: ReceiverFrame, waitForIdle: Bool, ackTimeout: Duration) async throws -> Bool {
            try keyboard.write(chunk, waitForIdle: waitForIdle, ackTimeout: ackTimeout)
        }
    }

    private func read(_ requested: Block) throws -> [UInt8] {
        let result: Result<[UInt8], any Error> = lock.withLock {
            _entries.append(Entry(call: .read(requested.readCommand), at: clock.now(), backups: backupCount(),
                                  waitedForKeys: true, frame: nil))
            if wrote, let error = failReadsAfterWrite { return .failure(error) }
            return switch requested {
            case .lighting: .success(block)
            case .palettes: .success(palettes)
            case .perKeyRGB: .success(perKey)
            case .keymap: .success(keymap)
            default: .success([])
            }
        }
        clock.advance(by: latency)
        return try result.get()
    }

    private func write(_ chunk: ReceiverFrame, waitForIdle: Bool, ackTimeout: Duration) throws -> Bool {
        let bytes = chunk.encoded()
        if waitForIdle, typing?.contains(clock.now()) == true { throw SessionError.userTyping }
        let model = identityValue.flatMap { ModelCatalog.model(for: $0.code) }
        do {
            try SafetyGate.check(bytes, channel: .receiver, model: model)
        } catch {
            throw SessionError.blocked(error)
        }
        let id = Chunk(command: chunk.command, index: chunk.index)
        let lost: Bool = lock.withLock {
            _entries.append(Entry(call: .write(chunk.command, index: chunk.index), at: clock.now(),
                                  backups: backupCount(), waitedForKeys: waitForIdle, frame: bytes))
            wrote = true
            store(chunk)
            guard let count = lostEchoes[id], count > 0 else { return false }
            lostEchoes[id] = count - 1
            return true
        }
        clock.advance(by: latency)
        if errorOn == id { throw SessionError.deviceError }
        if lost { clock.advance(by: ackTimeout) }
        return !lost
    }

    /// Keeps each chunk's data; with the last one, the block is stored (the gate has already
    /// checked the shape, so the page is whole).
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
