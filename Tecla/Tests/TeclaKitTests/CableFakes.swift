import Foundation
@testable import TeclaKit

/// Time that only moves when someone sleeps on it: every timestamp in a test is exact.
final class VirtualClock: CableClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current = Duration.zero
    private var hook: (@Sendable (Duration) async -> Void)?

    /// Runs at the start of each sleep, before the time moves.
    var onSleep: (@Sendable (Duration) async -> Void)? {
        get { lock.withLock { hook } }
        set { lock.withLock { hook = newValue } }
    }

    func now() -> Duration { lock.withLock { current } }

    func sleep(for duration: Duration) async throws {
        try Task.checkCancellation()
        await onSleep?(duration)
        lock.withLock { current += max(duration, .zero) }
        await Task.yield()
    }

    func advance(by duration: Duration) { lock.withLock { current += duration } }
}

/// An F99 Pro on its cable, in memory: answers each GET from the SET before it, applies the
/// writes it gets (unless told not to), and logs every call with the virtual time and how
/// many backup folders existed at that moment. It starts with the real lighting block, palette,
/// per-key colours and keymap (docs/datos-reales), and an empty macro page (PTM §G.4).
final class FakeCableTransport: CableTransport, @unchecked Sendable {
    enum Call: Equatable, CustomStringConvertible {
        case set(UInt8), get

        var description: String {
            switch self {
            case .set(let command): "SET \(String(command, radix: 16, uppercase: true))"
            case .get: "GET"
            }
        }
    }

    struct Entry {
        let call: Call
        let at: Duration
        let backups: Int
    }

    private let lock = NSLock()
    private let clock: VirtualClock
    private let backupRoot: URL?
    private var _entries: [Entry] = []
    private var _frames: [[UInt8]] = []
    private var lastSet: [UInt8]?

    var modelCode: [UInt8] = [0x03, 0x00, 0x00, 0x00, 0x01, 0x58]
    var batteryData: [UInt8] = [88, 0x10]
    var block: [UInt8]
    var palette: [UInt8]
    /// 378 bytes, planes R G B (0x86 / 0x06).
    var perKey: [UInt8]
    /// 504 bytes of layer 0 (0x83, written by 0x03).
    var keymap: [UInt8]
    /// Data bytes the 0x83 reply carries after the 504 of the keymap (PTM §C.2, §I.1).
    var keymapExtra: [UInt8] = []
    /// Frame bytes 512–517 of the last 0x03.
    var keymapTailWritten: [UInt8]?
    /// The 512-byte macro page (0x85, written by 0x05).
    var macros = [UInt8](repeating: 0, count: 512)
    /// Like the F75 the community measured (PTM §D.14): every 0x05 is stored with `5A A5` at page
    /// bytes 126–127.
    var stampsMarker = false
    /// A SET of this command throws this (the cable drops as it leaves).
    var failSet: [UInt8: any Error] = [:]
    /// The device takes the writes but keeps its old bytes (a failed save).
    var ignoresWrites = false
    /// Changes one byte of what it stores for a 0x04, a 0x0A, a 0x06, a 0x03 or a 0x05 (a corrupted save).
    var corruptsWrite: UInt8?
    /// Raw GET reply after a SET of this command, instead of the normal answer.
    var replyOverride: [UInt8: [UInt8]] = [:]
    /// Replies padded to 520 bytes instead of 8 + length.
    var longReplies = false
    /// What a GET answers after this SET command, as an error.
    var failGet: [UInt8: any Error] = [:]
    /// Every GET after the first write (0x04, 0x0A, 0x06, 0x03 or 0x05) throws this (the keyboard stops
    /// answering mid-save).
    var failGetsAfterWrite: (any Error)?
    /// Virtual time each SET and GET takes.
    var latency = Duration.zero
    /// Awaited as each SET or GET is about to reach the keyboard (a test stops the save there).
    var gate: (@Sendable (Call) async -> Void)?
    private var wrote = false

    init(clock: VirtualClock, backupRoot: URL? = nil, block: [UInt8] = realF99ProBlock,
         palette: [UInt8] = Array(realF99ProReceiverPalettes.prefix(483)), perKey: [UInt8] = realF99ProPerKey,
         keymap: [UInt8] = realF99ProKeymap) {
        self.clock = clock
        self.backupRoot = backupRoot
        self.block = block
        self.palette = palette
        self.perKey = perKey
        self.keymap = keymap
    }

    var entries: [Entry] { lock.withLock { _entries } }
    var calls: [Call] { entries.map(\.call) }
    /// Commands of every SET, in order.
    var setCommands: [UInt8] { entries.compactMap { if case .set(let c) = $0.call { c } else { nil } } }
    var frames: [[UInt8]] { lock.withLock { _frames } }

    func setFeature(_ bytes: [UInt8]) async throws {
        await gate?(.set(bytes[1]))
        let refusal: (any Error)? = lock.withLock {
            guard let error = failSet[bytes[1]] else { return nil }
            _entries.append(Entry(call: .set(bytes[1]), at: clock.now(), backups: backupCount()))
            return error
        }
        if let refusal { throw refusal }
        lock.withLock {
            _frames.append(bytes)
            _entries.append(Entry(call: .set(bytes[1]), at: clock.now(), backups: backupCount()))
            lastSet = bytes
            if [0x04, 0x0A, 0x06, 0x03, 0x05].contains(bytes[1]) { wrote = true }
            guard !ignoresWrites else { return }
            if bytes[1] == 0x04 {
                block = Array(bytes[8..<136])
                if corruptsWrite == 0x04 { block[100] ^= 0x01 }
            }
            if bytes[1] == 0x0A {
                palette = Array(bytes[8..<491])
                if corruptsWrite == 0x0A { palette[400] ^= 0x01 }
            }
            if bytes[1] == 0x06 {
                perKey = Array(bytes[8..<386])
                if corruptsWrite == 0x06 { perKey[300] ^= 0x01 }
            }
            if bytes[1] == 0x03 {
                keymap = Array(bytes[8..<512])
                keymapTailWritten = Array(bytes[512..<518])
                if corruptsWrite == 0x03 { keymap[200] ^= 0x01 }
            }
            if bytes[1] == 0x05 {
                macros = Array(bytes[8..<520])
                if corruptsWrite == 0x05 { macros[300] ^= 0x01 }
                if stampsMarker {
                    macros[126] = 0x5A
                    macros[127] = 0xA5
                }
            }
        }
        clock.advance(by: latency)
    }

    func getFeature() async throws -> [UInt8] {
        await gate?(.get)
        let result: Result<[UInt8], any Error> = lock.withLock {
            _entries.append(Entry(call: .get, at: clock.now(), backups: backupCount()))
            guard let set = lastSet else { return .success([]) }
            let command = set[1]
            if let error = failGet[command] { return .failure(error) }
            if wrote, let error = failGetsAfterWrite { return .failure(error) }
            if let raw = replyOverride[command] { return .success(raw) }
            let data: [UInt8] = switch command {
            case 0x82: modelCode
            case 0x87: batteryData
            case 0x84: block
            case 0x8A: palette
            case 0x86: perKey
            case 0x83: keymap + keymapExtra
            case 0x85: macros
            default: []
            }
            var reply = [0x06] + Array(set[1..<8]) + data
            if longReplies { reply += [UInt8](repeating: 0, count: max(0, 520 - reply.count)) }
            return .success(reply)
        }
        clock.advance(by: latency)
        return try result.get()
    }

    private func backupCount() -> Int {
        guard let backupRoot,
              let items = try? FileManager.default.contentsOfDirectory(atPath: backupRoot.path) else { return 0 }
        return items.count
    }
}

extension FakeIdle {
    /// Keys held until `typingUntil` on the virtual clock, then idle since then.
    static func typing(until end: Duration, on clock: VirtualClock) -> FakeIdle {
        FakeIdle(live: {
            let now = clock.now()
            return now < end ? (true, 0) : (false, (now - end).secondsValue)
        })
    }
}

extension Duration {
    var secondsValue: Double { Double(components.seconds) + Double(components.attoseconds) * 1e-18 }
}

func temporaryBackupRoot() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("tecla-cable-\(UUID().uuidString)", isDirectory: true)
}
