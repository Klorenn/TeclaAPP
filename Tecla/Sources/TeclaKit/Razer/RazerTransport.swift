/// A single request may require several reads, so the writer owns the whole exchange.
public protocol RazerTransport: Sendable {
    func send(_ wire: [UInt8]) async throws
    func receive() async throws -> [UInt8]
}

public struct BladeTiming: Sendable {
    public var afterSend: Duration = .milliseconds(2)
    public var reread: Duration = .milliseconds(10)
    public var rereads = 5
    public var commandGap: Duration = .milliseconds(10)
    public var idleRequired: Duration = .milliseconds(400)
    public var idleGiveUp: Duration = .seconds(10)
    public static let standard = BladeTiming()
}

public enum BladeStep: Equatable, Sendable {
    case firmware, layout, readBrightness, effect, row(Int), show, setBrightness
}

public enum BladeError: Error, Equatable {
    case userTyping
    case rejected(step: BladeStep, status: UInt8)
    case noReply(step: BladeStep, lastLength: Int?)
    case gate(RazerSafetyError)
    case transport(String)
    case notIdentified
}

public struct BladeIdentity: Equatable, Sendable {
    public let firmware: String
    public let layoutID: Int
    public let brightness: Int
    public let variant: BrightnessVariant
}

public struct BladeSaveReceipt: Equatable, Sendable {
    public let brightnessRead: Int?
    public let busyReplies: Int
}
