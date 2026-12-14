import Foundation
import Synchronization

// The part of `SystemKeyIdle` off macOS that does not depend on the system: how its sources are
// layered, the 30 s staleness rule, the Tecla window's own keys and the chain of idle sources.
// `WindowsKeyIdle.swift` and `LinuxKeyIdle.swift` only plug the system's sources in; this file
// is compiled and tested on every system, the Mac included.

/// Seconds on a monotonic clock: never goes back, whatever happens to the time of day.
func monotonicSeconds() -> Double {
    (ContinuousClock.now - monotonicOrigin) / .seconds(1)
}

private let monotonicOrigin = ContinuousClock.now

/// The keys the Tecla window itself sees, as the bridge reports them: `down` true while any key
/// is held in the window, false when none is. Each report is a key event at that moment. Only
/// that is kept; never which key. Callable from any thread.
final class WindowKeyActivity: Sendable {
    /// What `SystemKeyIdle.windowKeyActivity(down:)` feeds, for the whole process.
    static let shared = WindowKeyActivity()

    private struct State {
        var held = false
        var lastEvent: Double?
    }

    private let state = Mutex(State())
    private let now: @Sendable () -> Double

    init(now: @escaping @Sendable () -> Double = monotonicSeconds) {
        self.now = now
    }

    func record(down: Bool) {
        let time = now()
        state.withLock {
            $0.held = down
            $0.lastEvent = time
        }
    }

    /// A key held in the window (fresh or not: staleness is `KeyIdleLayers`' business).
    var held: Bool { state.withLock { $0.held } }

    /// Seconds since the window's last key report; `nil` before the first one.
    func secondsSinceLastEvent() -> Double? {
        let time = now()
        guard let last = state.withLock({ $0.lastEvent }) else { return nil }
        return max(0, time - last)
    }
}

/// A `KeyIdleProvider` from layered sources: the system's (a key held, the time since the last
/// key event, each when the system can tell) and the Tecla window's own keys.
///
/// - The time since the last key event is the smallest any source has. With none (no system
///   source and no key in the window yet) it is `noSource`, large and finite: sends go ahead.
/// - A key is down if any source says one is held, unless the last key event (from any source)
///   is more than `staleAfter` old. As on the Mac: a held state with no key event for that long
///   is a key-up lost across sleep or a re-plug, a latch or a key held at launch, and would hold
///   every send back for ever; a key really held keeps sending events (auto-repeat).
struct KeyIdleLayers: KeyIdleProvider {
    /// Seconds without a key event after which a held state is stale (the Mac's limit).
    static let staleAfter: Double = 30
    /// The time since the last key event when no source knows it: a year.
    static let noSource: Double = 365 * 86_400

    let keyHeld: @Sendable () -> Bool
    let systemSeconds: @Sendable () -> Double?
    let window: WindowKeyActivity

    func secondsSinceLastKeyEvent() -> Double {
        [systemSeconds(), window.secondsSinceLastEvent()].compactMap { $0 }.min() ?? Self.noSource
    }

    func anyKeyDown() -> Bool {
        guard secondsSinceLastKeyEvent() <= Self.staleAfter else { return false }
        return window.held || keyHeld()
    }
}

/// Idle seconds from the first of several sources that answers, in order (Linux: Mutter, the
/// freedesktop screen saver, X11). A source answers with seconds or `nil` when it cannot.
///
/// The session asks twice per 50 ms poll, and a source may take a moment (a call to another
/// process): a reading is reused for `reuseFor`; it is not aged meanwhile, so it can only make
/// the keyboard look busier, never quieter. The source that answered is asked first next time.
/// One that fails is not asked again for `retryAfter`. Sources are asked one at a time.
final class IdleSourceChain: Sendable {
    static let reuseFor: Double = 0.1
    static let retryAfter: Double = 10

    private struct State {
        var active: Int?
        var skipUntil: [Double]
        var reading: (at: Double, seconds: Double?)?
    }

    private let sources: [@Sendable () -> Double?]
    private let now: @Sendable () -> Double
    private let state: Mutex<State>

    init(sources: [@Sendable () -> Double?], now: @escaping @Sendable () -> Double = monotonicSeconds) {
        self.sources = sources
        self.now = now
        state = Mutex(State(skipUntil: Array(repeating: -.infinity, count: sources.count)))
    }

    /// A source answered last time it was asked.
    var inUse: Bool { state.withLock { $0.active != nil } }

    func secondsIdle() -> Double? {
        state.withLock { state in
            let time = now()
            if let reading = state.reading, time >= reading.at, time - reading.at < Self.reuseFor {
                return reading.seconds
            }
            var order = Array(sources.indices)
            if let active = state.active { order.removeAll { $0 == active }; order.insert(active, at: 0) }
            var answer: Double?
            state.active = nil
            for index in order where state.skipUntil[index] <= time {
                if let seconds = sources[index]() {
                    answer = seconds
                    state.active = index
                    break
                }
                state.skipUntil[index] = time + Self.retryAfter
            }
            state.reading = (time, answer)
            return answer
        }
    }
}

#if canImport(CoreGraphics)
extension SystemKeyIdle {
    /// The Mac's source counts keys only.
    public static var includesPointer: Bool { false }

    /// Nothing to do on the Mac: its source already sees every key, the window's included.
    public static func windowKeyActivity(down: Bool) {}
}
#endif
