/// Raw report channel to the receiver.
///
/// `send` takes the full 20-byte report, report ID 0x13 included. `inputReports` yields only
/// 0x13 reports normalized to 20 bytes (the session filters again) and finishes when the
/// device goes away.
public protocol HIDTransport: Sendable {
    func send(_ report: [UInt8]) async throws
    var inputReports: AsyncStream<[UInt8]> { get }
}

/// Feature-report channel to the keyboard's cable interface (258A:010C, page 0xFF00, report 0x06).
///
/// `setFeature` takes the whole 520-byte frame, report ID 0x06 first. `getFeature` returns the
/// reply with the report ID 0x06 first, whatever IOKit gave back. Both run off the caller's
/// thread and give up after 3 s (`CableError.noResponse`); neither retries.
public protocol CableTransport: Sendable {
    func setFeature(_ bytes: [UInt8]) async throws
    func getFeature() async throws -> [UInt8]
}

/// Keyboard activity on this Mac, so nothing is sent while the user types.
public protocol KeyIdleProvider: Sendable {
    func anyKeyDown() -> Bool
    func secondsSinceLastKeyEvent() -> Double
}

public struct SessionTiming: Sendable {
    public var commandGap, identityTimeout, replyTimeout, burstTimeout, idleRequired, idleGiveUp: Duration

    public init(commandGap: Duration, identityTimeout: Duration, replyTimeout: Duration,
                burstTimeout: Duration, idleRequired: Duration, idleGiveUp: Duration) {
        self.commandGap = commandGap
        self.identityTimeout = identityTimeout
        self.replyTimeout = replyTimeout
        self.burstTimeout = burstTimeout
        self.idleRequired = idleRequired
        self.idleGiveUp = idleGiveUp
    }

    public static let standard = SessionTiming(
        commandGap: .milliseconds(50), identityTimeout: .milliseconds(1500), replyTimeout: .seconds(5),
        burstTimeout: .seconds(20), idleRequired: .milliseconds(400), idleGiveUp: .seconds(10))
}
