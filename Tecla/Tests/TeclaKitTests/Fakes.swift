import Foundation
@testable import TeclaKit

/// In-memory receiver: records every report sent, answers per command, can be unplugged.
final class FakeTransport: HIDTransport, @unchecked Sendable {
    let inputReports: AsyncStream<[UInt8]>
    private let input: AsyncStream<[UInt8]>.Continuation
    private let lock = NSLock()
    private var _sent: [[UInt8]] = []
    private var _sentAt: [ContinuousClock.Instant] = []
    private var _autoReply: [UInt8: [[UInt8]]] = [:]
    private var _queuedReplies: [UInt8: [[[UInt8]]]] = [:]
    private var _sendLatency = Duration.zero
    private var _echoes: Set<UInt8> = []

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: [UInt8].self)
        inputReports = stream
        input = continuation
    }

    /// Every report passed to `send`, in order.
    var sent: [[UInt8]] { lock.withLock { _sent } }
    /// When each report in `sent` was sent.
    var sentAt: [ContinuousClock.Instant] { lock.withLock { _sentAt } }

    /// Reports pushed back every time a command (byte 1) is sent.
    var autoReply: [UInt8: [[UInt8]]] {
        get { lock.withLock { _autoReply } }
        set { lock.withLock { _autoReply = newValue } }
    }

    /// One set of reports per send of a command, consumed in order before falling back to `autoReply`.
    var queuedReplies: [UInt8: [[[UInt8]]]] {
        get { lock.withLock { _queuedReplies } }
        set { lock.withLock { _queuedReplies = newValue } }
    }

    /// Commands whose every report comes straight back as it went (a write chunk's ack), when
    /// nothing is queued or set in `autoReply` for them.
    var echoes: Set<UInt8> {
        get { lock.withLock { _echoes } }
        set { lock.withLock { _echoes = newValue } }
    }

    /// How long `send` keeps running after its replies are pushed (a slow SetReport).
    var sendLatency: Duration {
        get { lock.withLock { _sendLatency } }
        set { lock.withLock { _sendLatency = newValue } }
    }

    func send(_ report: [UInt8]) async throws {
        let replies: [[UInt8]] = lock.withLock {
            _sent.append(report)
            _sentAt.append(.now)
            let command = report[1]
            if let next = _queuedReplies[command]?.first {
                _queuedReplies[command]?.removeFirst()
                return next
            }
            return _autoReply[command] ?? (_echoes.contains(command) ? [report] : [])
        }
        for reply in replies { input.yield(reply) }
        let latency = sendLatency
        if latency > .zero { try await Task.sleep(for: latency) }
    }

    /// Delivers a raw input report, as the receiver would.
    func push(_ raw: [UInt8]) { input.yield(raw) }

    /// Ends `inputReports`, as when the receiver is pulled out.
    func unplug() { input.finish() }
}

/// Configurable keyboard activity.
struct FakeIdle: KeyIdleProvider {
    var keyDown: Bool
    var idleSeconds: Double
    /// When set, overrides both values on every call (e.g. «deja de teclear tras N s»).
    var live: (@Sendable () -> (keyDown: Bool, idleSeconds: Double))?

    init(anyKeyDown: Bool = false, secondsSinceLastKeyEvent: Double = 60,
         live: (@Sendable () -> (keyDown: Bool, idleSeconds: Double))? = nil) {
        keyDown = anyKeyDown
        idleSeconds = secondsSinceLastKeyEvent
        self.live = live
    }

    /// Keys held from now until `seconds` later, then released and untouched.
    static func stopsTyping(after seconds: Double) -> FakeIdle {
        let start = ContinuousClock.now
        return FakeIdle(live: {
            let elapsed = (ContinuousClock.now - start).inSeconds
            return elapsed < seconds ? (true, 0) : (false, elapsed - seconds)
        })
    }

    func anyKeyDown() -> Bool { live?().keyDown ?? keyDown }
    func secondsSinceLastKeyEvent() -> Double { live?().idleSeconds ?? idleSeconds }
}

extension SessionTiming {
    /// `standard` divided by 10, except `idleGiveUp` (0.3 s).
    static let fast = SessionTiming(
        commandGap: .milliseconds(5), identityTimeout: .milliseconds(150), replyTimeout: .milliseconds(500),
        burstTimeout: .seconds(2), idleRequired: .milliseconds(40), idleGiveUp: .milliseconds(300))
}

private extension Duration {
    var inSeconds: Double { Double(components.seconds) + Double(components.attoseconds) * 1e-18 }
}
