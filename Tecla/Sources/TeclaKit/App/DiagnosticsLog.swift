/// The last 50 0x13 frames, sent (`→`) or received (`←`), as uppercase hex for the Diagnóstico view.
public struct DiagnosticsLog: Sendable, Equatable {
    public static let capacity = 50
    public private(set) var lines: [String] = []

    public init() {}

    public static func line(for event: SessionEvent) -> String? {
        switch event {
        case .sent(let bytes): "→ " + hex(bytes)
        case .frame(let bytes): "← " + hex(bytes)
        case .battery: nil
        }
    }

    /// The two data bytes of a cable battery reply (0x87), `[level, flags]`, as «← 87 58 10».
    public static func cableBatteryLine(_ data: [UInt8]) -> String {
        "← " + hex([0x87] + data.prefix(2))
    }

    public mutating func append(_ event: SessionEvent) {
        append(line: Self.line(for: event))
    }

    public mutating func appendCableBattery(_ data: [UInt8]) {
        append(line: Self.cableBatteryLine(data))
    }

    private mutating func append(line: String?) {
        guard let line else { return }
        lines.append(line)
        if lines.count > Self.capacity { lines.removeFirst(lines.count - Self.capacity) }
    }

    private static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { byte in
            let digits = String(byte, radix: 16, uppercase: true)
            return digits.count == 1 ? "0" + digits : digits
        }.joined(separator: " ")
    }
}
