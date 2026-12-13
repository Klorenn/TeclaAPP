/// Outcome of feeding a frame to a `BurstAssembler`.
public enum AssemblyResult: Equatable {
    case incomplete
    case complete([UInt8])
    case deviceError
}

/// Reassembles a multi-packet response (packets may arrive out of order or duplicated).
public struct BurstAssembler {
    private let command: UInt8
    private let expectedLength: Int
    private var packets: [UInt8: [UInt8]] = [:]
    /// The 14 data bytes of each packet, whatever its `len`.
    private var payloads: [UInt8: [UInt8]] = [:]

    public init(command: UInt8, expectedLength: Int) {
        self.command = command
        self.expectedLength = expectedLength
    }

    public mutating func add(_ f: ReceiverFrame) -> AssemblyResult {
        guard f.command == command else { return .incomplete }
        if f.isError { return .deviceError }
        if packets[f.index] == nil {
            packets[f.index] = Array(f.payload.prefix(f.length))
            payloads[f.index] = f.payload + [UInt8](repeating: 0, count: max(0, 14 - f.payload.count))
        }
        let total = Int(f.total & 0x7F)
        guard total > 0, packets.count >= total else { return .incomplete }
        let data = packets.keys.sorted().flatMap { packets[$0]! }
        return .complete(Array(data.prefix(expectedLength)))
    }

    /// The 14 data bytes of every packet received, in index order, without looking at `len`: the
    /// block as the official HUB keeps it (docs/protocolo-receptor-escritura.md 2.6). For the LED
    /// block, 140 bytes: the 128 of the block and the 12 its last packet carries after `5A A5`.
    public var raw: [UInt8] { payloads.keys.sorted().flatMap { payloads[$0]! } }
}
