/// A lighting write over the 2.4G receiver, cut into the same chunks as the official HUB's
/// receiver class (`i3t`), byte for byte (docs/protocolo-receptor-escritura.md, PRE §3–§6).
///
/// Each chunk is a `ReceiverFrame`: `[13, cmd, total, index, len, 14 data bytes, sum]`, with
/// `len` 14 in every chunk but the last. The block is sent as a page: the bytes read, then zeros,
/// with `5A A5` where the format has it. There is no begin or commit frame. Only these writes
/// exist: there is no keymap (0x01) or macro (0x03) write, and `SafetyGate` refuses both.
public enum ReceiverWrite: Equatable, Sendable {
    /// 0x04: the 128-byte LED block as read with 0x44 (PRE §4), and `padding`: the 12 bytes the
    /// last packet of that read carried after `5A A5`, which the HUB sends back in the last chunk
    /// (PRE 4.4). Refused without `5A A5` at 126–127, or with a padding that is not 12 bytes.
    case lighting([UInt8], padding: [UInt8])
    /// 0x09: the 490-byte palettes as read with 0x49, sent as a 512-byte page (PRE §5).
    case palettes([UInt8])
    /// 0x02: the 378-byte per-key colours (planes R G B) as read with 0x42, sent as a 512-byte
    /// page with no signature (PRE §6).
    case perKey([UInt8])

    /// The exact chunks of one kind of write, for building them and for `SafetyGate`.
    public struct Shape: Equatable, Sendable {
        public let command: UInt8
        /// Chunks in a write; also byte 2 of each.
        public let total: Int
        /// `len` of the last chunk (the HUB's own constant, PRE 3.2).
        public let lastLength: Int
        /// Bytes of the block the chunks carry; the rest of the page is zero.
        public let dataLength: Int
        /// Where `5A A5` goes in the page, if anywhere.
        public let signatureOffset: Int?
        /// The data bytes of the last chunk past its `len` are the keyboard's own, sent back as
        /// they were read: any value. Only the LED block (PRE 4.4); in the other writes they are zero.
        public let lastPaddingAsRead: Bool

        public static let lighting = Shape(command: 0x04, total: 10, lastLength: 2, dataLength: 128, signatureOffset: 126,
                                           lastPaddingAsRead: true)
        public static let palettes = Shape(command: 0x09, total: 37, lastLength: 8, dataLength: 490, signatureOffset: 506,
                                           lastPaddingAsRead: false)
        public static let perKey = Shape(command: 0x02, total: 37, lastLength: 2, dataLength: 378, signatureOffset: nil,
                                         lastPaddingAsRead: false)
        public static let all: [Shape] = [.lighting, .palettes, .perKey]

        public static func of(command: UInt8) -> Shape? { all.first { $0.command == command } }

        /// Bytes the last chunk carries after its `len` data bytes when they are sent back as read
        /// (12 for the LED block); 0 for the writes that send zeros there.
        public var paddingLength: Int { lastPaddingAsRead ? 14 - lastLength : 0 }

        /// The page byte chunk `index` must carry at its data offset `offset` when it is past the
        /// block, or is the signature: `nil` for a byte of the block itself.
        func fixedByte(at offset: Int) -> UInt8? {
            if let signatureOffset, offset == signatureOffset { return 0x5A }
            if let signatureOffset, offset == signatureOffset + 1 { return 0xA5 }
            return offset >= dataLength ? 0x00 : nil
        }

        func length(of index: Int) -> Int { index == total - 1 ? lastLength : 14 }

        /// Whether `bytes` (a whole frame whose command is `command`, checksum already checked)
        /// is exactly one of this write's chunks: total, index, `sub` 0, `len`, the zeros and
        /// `5A A5` the page has past the block, and zero padding after `len`. With
        /// `lastPaddingAsRead`, the padding of the last chunk, and only that, may be anything.
        func accepts(_ bytes: [UInt8]) -> Bool {
            guard bytes.count == 20, bytes[1] == command, Int(bytes[2]) == total, Int(bytes[3]) < total
            else { return false }
            let index = Int(bytes[3])
            let length = self.length(of: index)
            guard bytes[4] == UInt8(length) else { return false }  // sub nibble 0
            let paddingAsRead = lastPaddingAsRead && index == total - 1
            guard paddingAsRead || bytes[(5 + length)..<19].allSatisfy({ $0 == 0 }) else { return false }
            for position in 0..<length {
                if let fixed = fixedByte(at: 14 * index + position), bytes[5 + position] != fixed { return false }
            }
            return true
        }

        /// The chunks for `data`, or `nil` unless it is `dataLength` bytes, already holds the
        /// signature where it falls inside the block, and `padding` is `paddingLength` bytes.
        func chunks(for data: [UInt8], padding: [UInt8] = []) -> [ReceiverFrame]? {
            guard data.count == dataLength, padding.count == paddingLength else { return nil }
            let pageLength = 14 * (total - 1) + lastLength
            var page = data + [UInt8](repeating: 0, count: max(0, pageLength - dataLength))
            if let signatureOffset {
                if signatureOffset < dataLength {
                    guard data[signatureOffset] == 0x5A, data[signatureOffset + 1] == 0xA5 else { return nil }
                } else {
                    page[signatureOffset] = 0x5A
                    page[signatureOffset + 1] = 0xA5
                }
            }
            return (0..<total).map { index in
                let start = 14 * index
                let length = length(of: index)
                let payload = Array(page[start..<(start + length)])
                guard index == total - 1, !padding.isEmpty else {
                    return ReceiverFrame(command: command, total: UInt8(total), index: UInt8(index), payload: payload)
                }
                // `len` still says `lastLength`: the bytes after it travel, but do not count.
                return ReceiverFrame(command: command, total: UInt8(total), index: UInt8(index),
                                     payload: payload + padding, length: length)
            }
        }
    }

    public var shape: Shape {
        switch self {
        case .lighting: .lighting
        case .palettes: .palettes
        case .perKey: .perKey
        }
    }

    public var command: UInt8 { shape.command }

    /// The block as given.
    public var data: [UInt8] {
        switch self {
        case .lighting(let data, _), .palettes(let data), .perKey(let data): data
        }
    }

    /// What the last chunk carries after its `len` data bytes: the LED block's 12 bytes as read;
    /// nothing for the other writes (zeros are sent).
    public var padding: [UInt8] {
        switch self {
        case .lighting(_, let padding): padding
        case .palettes, .perKey: []
        }
    }

    /// Every chunk in order, or `nil` for data of the wrong length (or a lighting block without
    /// its `5A A5`, or without its 12 bytes of padding): nothing to send then.
    public var chunks: [ReceiverFrame]? { shape.chunks(for: data, padding: padding) }
}

/// What the keyboard sent back while one block was written over the receiver. Nothing waits for
/// it and nothing is sent again for the lack of it (the HUB never looks, PRE 2.5): it only says,
/// for the diagnostics, what the keyboard does. Whether the save worked is what the reread says.
public struct ReceiverBlockEcho: Equatable, Sendable {
    /// The write command of the block (0x04, 0x09 or 0x02).
    public let command: UInt8
    /// Chunks of the block that were sent, each once.
    public let sent: Int
    /// Of those, the ones the keyboard sent back: a frame of the same command and index, each
    /// index counted once.
    public let echoed: Int
    /// A frame of the same command came with the error bit (bit 7 of its total byte).
    public let deviceError: Bool

    public init(command: UInt8, sent: Int, echoed: Int, deviceError: Bool = false) {
        self.command = command
        self.sent = sent
        self.echoed = echoed
        self.deviceError = deviceError
    }
}

extension ReceiverBlockEcho {
    /// «10 de 10 trozos de 0x04 · 37 de 37 trozos de 0x09», for «Eco del teclado» in the
    /// diagnostics and `estado.txt`: of the chunks sent of each block, how many the keyboard
    /// echoed, and whether it answered any with an error. `nil` when nothing was sent.
    public static func summary(_ echoes: [ReceiverBlockEcho]) -> String? {
        guard !echoes.isEmpty else { return nil }
        return echoes.map { echo in
            let counts = tr("%1$ld de %2$ld trozos de %3$@", echo.echoed, echo.sent, TextFormat.format("0x%02X", [echo.command]))
            return echo.deviceError ? tr("%@ (el teclado contestó con un error)", counts) : counts
        }.joined(separator: " · ")
    }
}
