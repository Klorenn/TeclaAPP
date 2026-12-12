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

    public init(command: UInt8, expectedLength: Int) {
        self.command = command
        self.expectedLength = expectedLength
    }

    public mutating func add(_ f: ReceiverFrame) -> AssemblyResult {
        guard f.command == command else { return .incomplete }
        if f.isError { return .deviceError }
        if packets[f.index] == nil {
            packets[f.index] = Array(f.payload.prefix(f.length))
        }
        let total = Int(f.total & 0x7F)
        guard total > 0, packets.count >= total else { return .incomplete }
        let data = packets.keys.sorted().flatMap { packets[$0]! }
        return .complete(Array(data.prefix(expectedLength)))
    }
}
