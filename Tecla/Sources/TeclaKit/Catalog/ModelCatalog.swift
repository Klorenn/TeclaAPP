/// The 6-byte model code reported by the keyboard in its identity reply.
public struct ModelCode: Hashable, Sendable {
    public let bytes: [UInt8]

    public init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// Uppercase hex, space separated, e.g. `"03 00 00 00 01 58"`.
    public var hex: String {
        bytes.map { byte in
            let digits = String(byte, radix: 16, uppercase: true)
            return digits.count == 1 ? "0" + digits : digits
        }.joined(separator: " ")
    }
}

public enum KeyboardModel: String, CaseIterable, Sendable {
    case f75, f87, f87Pro, f99, f99Pro, h108

    public var displayName: String {
        switch self {
        case .f75: "AULA F75"
        case .f87: "AULA F87"
        case .f87Pro: "AULA F87 Pro"
        case .f99: "AULA F99"
        case .f99Pro: "AULA F99 Pro"
        case .h108: "AULA H108"
        }
    }
}

public enum ModelCatalog {
    private static let table: [[UInt8]: KeyboardModel] = [
        [0x03, 0x00, 0x00, 0x00, 0x00, 0xCD]: .f75,
        [0x03, 0x00, 0x00, 0x00, 0x00, 0x8F]: .f87,
        [0x03, 0x00, 0x00, 0x00, 0x01, 0x0B]: .f87Pro,
        [0x03, 0x00, 0x00, 0x00, 0x03, 0xE3]: .f87Pro,
        [0x03, 0x00, 0x00, 0x00, 0x00, 0xA4]: .f99,
        [0x03, 0x00, 0x00, 0x00, 0x01, 0x58]: .f99Pro,
        [0x03, 0x00, 0x00, 0x00, 0x03, 0x7C]: .h108,
    ]

    /// Matches all six bytes; other brands sharing the receiver return `nil`.
    public static func model(for code: ModelCode) -> KeyboardModel? {
        table[code.bytes]
    }
}
