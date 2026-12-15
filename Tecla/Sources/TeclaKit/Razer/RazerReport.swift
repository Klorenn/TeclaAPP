/// The 90-byte report of a Razer Blade's built-in keyboard (design «Protocolo», notes §2), sent
/// and read as a feature report with id 0: through hidapi it is 91 bytes, the first `00`.
///
/// ```
/// 90-byte offset  0       status (00 when sent)
///                 1       transaction id (FF)
///                 2–3     remaining packets (00 00)
///                 4       protocol type (00)
///                 5       data size
///                 6       command class
///                 7       command id (bit 7 = a read)
///                 8–87    arguments, the rest zero
///                 88      checksum: XOR of 2…87
///                 89      00
/// ```
///
/// This type only holds and parses bytes; what may be sent is `RazerSafetyGate`'s.
public struct RazerReport: Equatable, Sendable {
    /// The status byte of a reply (the request carries `new`).
    public enum Status: UInt8, Sendable {
        case new = 0, busy, ok, failed, noResponse, notSupported
    }

    /// Bytes in the report without the report id.
    public static let length = 90
    /// Bytes through hidapi: the report id `00`, then the 90.
    public static let wireLength = 91
    /// Bytes of arguments.
    public static let argumentLength = 80

    public var status: UInt8
    public var transactionID: UInt8
    public var dataSize: UInt8
    public var commandClass: UInt8
    public var commandID: UInt8
    /// Always 80 bytes: the data, then zeros.
    public let arguments: [UInt8]
    /// Bytes 2…4 (remaining packets and protocol type): `00 00 00` in a request, kept as read in a reply.
    private var middle: [UInt8]
    /// Bytes 88 and 89 as read; `init` computes the first.
    private var tail: [UInt8]

    /// A request: status 0, transaction id `FF`, zero padded. `arguments` longer than 80 bytes are cut.
    public init(commandClass: UInt8, commandID: UInt8, dataSize: UInt8, arguments: [UInt8]) {
        status = 0x00
        transactionID = 0xFF
        self.dataSize = dataSize
        self.commandClass = commandClass
        self.commandID = commandID
        self.arguments = Array(arguments.prefix(Self.argumentLength))
            + [UInt8](repeating: 0, count: max(0, Self.argumentLength - arguments.count))
        middle = [0, 0, 0]
        tail = [0, 0]
        tail[0] = Self.checksum(ninety)
    }

    private init(ninety bytes: [UInt8]) {
        status = bytes[0]
        transactionID = bytes[1]
        middle = Array(bytes[2...4])
        dataSize = bytes[5]
        commandClass = bytes[6]
        commandID = bytes[7]
        arguments = Array(bytes[8..<88])
        tail = Array(bytes[88...89])
    }

    /// The status as one of the six the spec lists, `nil` for any other value.
    public var knownStatus: Status? { Status(rawValue: status) }

    /// The 90 bytes, with the checksum as held.
    private var ninety: [UInt8] {
        [status, transactionID] + middle + [dataSize, commandClass, commandID] + arguments + tail
    }

    /// The 91 bytes for hidapi: `00`, then the 90.
    public var wire: [UInt8] { [0x00] + ninety }

    /// XOR of bytes 2…87 of the 90.
    public static func checksum(_ ninety: [UInt8]) -> UInt8 {
        guard ninety.count >= 88 else { return 0 }
        return ninety[2...87].reduce(0, ^)
    }

    /// Whether the checksum byte matches the bytes. A reply is read either way (OpenRazer does not
    /// compare it): the writer notes a mismatch in the diagnosis.
    public var checksumIsValid: Bool { tail[0] == Self.checksum(ninety) }

    /// A reply or request from its 91 bytes: exactly 91, the first `00`. Never rejected for its
    /// checksum, transaction id or status.
    public static func parse(_ wire: [UInt8]) -> RazerReport? {
        guard wire.count == wireLength, wire[0] == 0x00 else { return nil }
        return RazerReport(ninety: Array(wire[1...]))
    }
}
