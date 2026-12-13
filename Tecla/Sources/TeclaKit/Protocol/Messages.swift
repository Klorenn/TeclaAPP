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
    /// The keyboard says it is full. Set by the 0x0A notice (flag 0x01) and the cable reply (0x87).
    public let isFull: Bool

    public init(percent: Int, isCharging: Bool, isFull: Bool = false) {
        self.percent = percent
        self.isCharging = isCharging
        self.isFull = isFull
    }

    /// Reply to `Request.battery` (command 0x4A).
    public static func fromBatteryReply(_ f: ReceiverFrame) -> BatteryStatus? {
        guard f.command == 0x4A, !f.isError, f.payload.count >= 2 else { return nil }
        return make(percent: Int(f.payload[0]), flags: f.payload[1], reportsFull: false)
    }

    /// Unsolicited battery notice. Like the official HUB, only a frame whose bytes after the report ID
    /// are exactly `0A 01 00 04 02` counts (command, total 1, index 0, sub 0 / length 4, type 02); then
    /// `payload[1]` is the percent and `payload[2]` the flags. Other 0x0A types are not battery.
    ///
    /// The same type 02 also carries the keyboard's connection to the receiver: the HUB reads
    /// `payload[1] == 1` as «online» (`deviceStatus` case 1), and the F99 Pro sends `02 01 00` and
    /// `02 00 00` when it wakes and sleeps. Those are not a level of 1 % or 0 %.
    public static func fromNotice(_ f: ReceiverFrame) -> BatteryStatus? {
        guard f.command == 0x0A, f.total == 0x01, f.index == 0x00, f.sub == 0, f.length == 4,
              f.payload.count >= 3, f.payload[0] == 0x02 else { return nil }
        if f.payload[1] <= 1, f.payload[2] == 0 { return nil }  // connection notice
        return make(percent: Int(f.payload[1]), flags: f.payload[2], reportsFull: true)
    }

    private static func make(percent: Int, flags: UInt8, reportsFull: Bool) -> BatteryStatus? {
        guard percent <= 100 else { return nil }
        return BatteryStatus(percent: percent, isCharging: flags & 0x10 != 0, isFull: reportsFull && flags & 0x01 != 0)
    }
}

/// The keyboard's connection to its receiver, from the unsolicited type-02 notice
/// (`0A 01 00 04 02 01 00` when it wakes, `… 02 00 00` when it sleeps): what the official HUB
/// reads as «online» (`deviceStatus` case 1). `nil` for any other frame, a battery level included.
public enum ConnectionNotice: Equatable, Sendable {
    case online, offline

    public init?(_ raw: [UInt8]) {
        guard let f = ReceiverFrame(decoding: raw), f.command == 0x0A, f.total == 0x01, f.index == 0x00, f.sub == 0,
              f.length == 4, f.payload.count >= 3, f.payload[0] == 0x02, f.payload[1] <= 1, f.payload[2] == 0
        else { return nil }
        self = f.payload[1] == 1 ? .online : .offline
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
