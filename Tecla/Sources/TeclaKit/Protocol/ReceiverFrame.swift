/// A 20-byte frame exchanged with the Compx 2.4G receiver (report ID 0x13).
///
/// Layout: `[0x13, command, total, index, (sub << 4) | length, payload (14, zero padded), checksum]`.
public struct ReceiverFrame: Equatable, Sendable {
    public static let reportID: UInt8 = 0x13

    public var command: UInt8
    public var total: UInt8
    public var index: UInt8
    public var sub: UInt8
    /// Up to 14 bytes. Decoded frames always carry the full 14 bytes; use `length` for the meaningful count.
    public var payload: [UInt8]
    private var declaredLength: Int?

    /// `length`: the `len` nibble when it is not the payload's count. Only the last chunk of a
    /// lighting write needs it: it says 2 and carries 14 bytes (docs/protocolo-receptor-escritura.md 4.4).
    public init(command: UInt8, total: UInt8 = 1, index: UInt8 = 0, sub: UInt8 = 0, payload: [UInt8] = [],
                length: Int? = nil) {
        precondition(payload.count <= 14, "payload must be at most 14 bytes")
        precondition(sub <= 0x0F, "sub must fit in a nibble")
        precondition(length.map { (0...payload.count).contains($0) } ?? true, "length must be within the payload")
        self.command = command
        self.total = total
        self.index = index
        self.sub = sub
        self.payload = payload
        self.declaredLength = length
    }

    /// Low nibble of byte 4 when decoded, or as given; otherwise `payload.count`.
    public var length: Int { declaredLength ?? payload.count }

    /// Bit 7 of `total` flags an error response.
    public var isError: Bool { total & 0x80 != 0 }

    public func encoded() -> [UInt8] {
        var bytes: [UInt8] = [
            Self.reportID, command, total, index,
            (sub << 4) | UInt8(truncatingIfNeeded: length & 0x0F),
        ]
        bytes += payload
        bytes += Array(repeating: 0, count: 14 - payload.count)
        bytes.append(Self.checksum(bytes[0..<19]))
        return bytes
    }

    public static func checksum(_ bytes: ArraySlice<UInt8>) -> UInt8 {
        bytes.reduce(UInt8(0)) { $0 &+ $1 }
    }

    /// Accepts 20 bytes starting with 0x13, or 19 bytes without the report ID.
    public init?(decoding raw: [UInt8]) {
        let bytes: [UInt8]
        switch raw.count {
        case 20: bytes = raw
        case 19: bytes = [Self.reportID] + raw
        default: return nil
        }
        guard bytes[0] == Self.reportID, Self.checksum(bytes[0..<19]) == bytes[19] else { return nil }
        self.command = bytes[1]
        self.total = bytes[2]
        self.index = bytes[3]
        self.sub = bytes[4] >> 4
        self.declaredLength = Int(bytes[4] & 0x0F)
        self.payload = Array(bytes[5..<19])
    }
}
