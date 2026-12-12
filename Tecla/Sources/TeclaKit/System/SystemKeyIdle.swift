import CoreGraphics

/// Keyboard activity on this Mac, from the combined session state (every keyboard, not just
/// the AULA): any of the 128 virtual key codes held, and the time since the last key event.
public struct SystemKeyIdle: KeyIdleProvider {
    public init() {}

    public func anyKeyDown() -> Bool {
        (0...127).contains { CGEventSource.keyState(.combinedSessionState, key: CGKeyCode($0)) }
    }

    public func secondsSinceLastKeyEvent() -> Double {
        [CGEventType.keyDown, .keyUp, .flagsChanged]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .min() ?? 0
    }
}
