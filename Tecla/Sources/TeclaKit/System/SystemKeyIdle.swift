import CoreGraphics

/// Keyboard activity on this Mac, from the combined session state (every keyboard, not just
/// the AULA): any of the 128 virtual key codes held, and the time since the last key event.
public struct SystemKeyIdle: KeyIdleProvider {
    public init() {}

    /// Caps Lock (`kVK_CapsLock`, 0x39): its key state is the lock, on for as long as caps are
    /// on, so it would hold every send back. Seen on the user's Mac: `keyState(0x39)` true with
    /// no key touched. Its presses still count through `flagsChanged`.
    static let ignoredKeyCodes: Set<CGKeyCode> = [0x39]

    public func anyKeyDown() -> Bool {
        (0...127).contains {
            !Self.ignoredKeyCodes.contains(CGKeyCode($0))
                && CGEventSource.keyState(.combinedSessionState, key: CGKeyCode($0))
        }
    }

    public func secondsSinceLastKeyEvent() -> Double {
        [CGEventType.keyDown, .keyUp, .flagsChanged]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .min() ?? 0
    }
}
