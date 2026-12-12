public struct Identity: Equatable, Sendable {
    public let code: ModelCode
    public let firmware: [UInt8]

    public init(code: ModelCode, firmware: [UInt8]) {
        self.code = code
        self.firmware = firmware
    }

    public static func parse(_ f: ReceiverFrame) -> Identity? {
        guard f.command == 0x05, !f.isError, f.length >= 6, f.payload.count >= 8 else { return nil }
        return Identity(code: ModelCode(bytes: Array(f.payload[0..<6])), firmware: Array(f.payload[6...7]))
    }
}

public struct BatteryStatus: Equatable, Sendable {
    public let percent: Int
    public let isCharging: Bool
    /// The keyboard says it is full. Only the cable reply (0x87, flag 0x01) sets it so far.
    public let isFull: Bool

    public init(percent: Int, isCharging: Bool, isFull: Bool = false) {
        self.percent = percent
        self.isCharging = isCharging
        self.isFull = isFull
    }

    /// Reply to `Request.battery` (command 0x4A).
    public static func fromBatteryReply(_ f: ReceiverFrame) -> BatteryStatus? {
        guard f.command == 0x4A, !f.isError, f.payload.count >= 2 else { return nil }
        return make(percent: Int(f.payload[0]), flags: f.payload[1])
    }

    /// Unsolicited battery notice (command 0x0A).
    public static func fromNotice(_ f: ReceiverFrame) -> BatteryStatus? {
        guard f.command == 0x0A, !f.isError, f.length >= 3, f.payload.count >= 3 else { return nil }
        return make(percent: Int(f.payload[1]), flags: f.payload[2])
    }

    private static func make(percent: Int, flags: UInt8) -> BatteryStatus? {
        guard percent <= 100 else { return nil }
        return BatteryStatus(percent: percent, isCharging: flags & 0x10 != 0)
    }
}

public enum Block: String, CaseIterable, Sendable {
    case keymap, perKeyRGB, macros, lighting, palettes

    public var readCommand: UInt8 {
        switch self {
        case .keymap: 0x41
        case .perKeyRGB: 0x42
        case .macros: 0x43
        case .lighting: 0x44
        case .palettes: 0x49
        }
    }

    public var length: Int {
        switch self {
        case .keymap: 504
        case .perKeyRGB: 378
        case .macros: 512
        case .lighting: 128
        case .palettes: 490
        }
    }
}

public enum Request {
    public static let identity = ReceiverFrame(command: 0x05)
    public static let battery = ReceiverFrame(command: 0x4A)

    /// Only `.keymap` uses a layer other than 0.
    public static func read(_ block: Block, layer: UInt8 = 0) -> ReceiverFrame {
        ReceiverFrame(command: block.readCommand, sub: layer)
    }
}
