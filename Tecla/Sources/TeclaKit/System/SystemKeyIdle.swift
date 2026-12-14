#if canImport(CoreGraphics)
import CoreGraphics

/// Keyboard activity on this Mac, from the combined session state (every keyboard, not just
/// the AULA): any of the 128 virtual key codes held, and the time since the last key event.
///
/// A key state that stays held with no key event for more than `staleAfter` does not count: a
/// key-up lost across sleep or a re-plug, a Sticky Keys latch, a virtual key of a remapper or a
/// key held at launch would otherwise hold every send back for ever. A key really held keeps
/// sending events (auto-repeat), so it stays fresh.
public struct SystemKeyIdle: KeyIdleProvider {
    private let keyState: @Sendable (CGKeyCode) -> Bool
    private let lastKeyEvent: @Sendable () -> Double

    public init() {
        self.init(keyState: { CGEventSource.keyState(.combinedSessionState, key: $0) },
                  secondsSinceLastKeyEvent: {
                      [CGEventType.keyDown, .keyUp, .flagsChanged]
                          .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
                          .min() ?? 0
                  })
    }

    /// With the two sources injected, for tests.
    init(keyState: @escaping @Sendable (CGKeyCode) -> Bool, secondsSinceLastKeyEvent: @escaping @Sendable () -> Double) {
        self.keyState = keyState
        self.lastKeyEvent = secondsSinceLastKeyEvent
    }

    /// Caps Lock (`kVK_CapsLock`, 0x39): its key state is the lock, on for as long as caps are
    /// on, so it would hold every send back. Seen on the user's Mac: `keyState(0x39)` true with
    /// no key touched. Its presses still count through `flagsChanged`.
    static let ignoredKeyCodes: Set<CGKeyCode> = [0x39]

    /// Seconds without a key event after which a held key state is stale.
    static let staleAfter: Double = 30

    public func anyKeyDown() -> Bool {
        guard secondsSinceLastKeyEvent() <= Self.staleAfter else { return false }
        return (0...127).contains { !Self.ignoredKeyCodes.contains(CGKeyCode($0)) && keyState(CGKeyCode($0)) }
    }

    public func secondsSinceLastKeyEvent() -> Double { lastKeyEvent() }
}
#endif
