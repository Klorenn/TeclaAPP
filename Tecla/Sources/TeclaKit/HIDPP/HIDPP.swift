/// Logitech HID++ 2.0, only as far as reading a keyboard's battery. Checked against Solaar
/// (`lib/logitech_receiver/base.py`, `hidpp20.py`, `common.py`):
///
/// - Report 0x10 is short (7 bytes), 0x11 long (20 bytes). Tecla only sends long reports, on the
///   interface whose collection is page 0xFF00, usage 2 (the long one).
/// - Request: `[0x11][device][feature index][function << 4 | software ID][parameters…]`.
///   Tecla's software ID is 0x0E, one no known client uses: Solaar's `base.py` lists 0x01
///   (Linux kernel), 0x07 (OpenRGB), 0x0A (LGSTrayEx), 0x0B (Solaar), 0x0D (G HUB) and 0x0F
///   (firmware); logiops uses 0x02 and 0x03, libratbag 0x08. So their replies never carry it.
/// - Device index: 0xFF for a keyboard on its cable, 1 to 6 behind a receiver (Tecla: 1 only).
/// - Root feature 0x0000 sits at index 0; its function 0 (getFeature) takes a feature ID and
///   answers its index (0: not there). Function 1 is the ping, not used.
/// - Replies echo the first four bytes; a Bluetooth device may answer device 0xFF as 0x00.
///   Errors: long `[0x11][device][0xFF][index][function|sw][code]` (HID++ 2.0) and short
///   `[0x10][device][0x8F][index][function|sw][code]` (HID++ 1.0, from a receiver).
public enum HIDPP {
    public static let shortReportID: UInt8 = 0x10
    public static let longReportID: UInt8 = 0x11
    public static let longLength = 20
    public static let softwareID: UInt8 = 0x0E
    /// The device on its own cable.
    public static let wiredDevice: UInt8 = 0xFF
    /// The first (and only) device Tecla asks for behind a LIGHTSPEED receiver.
    public static let receiverSlot: UInt8 = 0x01
}

/// The three battery features, in the order they are tried (Solaar's).
public enum HIDPPBatteryFeature: UInt16, Sendable, CaseIterable {
    /// UNIFIED_BATTERY: percent, level, status.
    case unifiedBattery = 0x1004
    /// BATTERY_STATUS: level, next level, status.
    case batteryStatus = 0x1000
    /// BATTERY_VOLTAGE: millivolts and flags.
    case batteryVoltage = 0x1001

    /// The only function sent: getStatus (1) for UNIFIED_BATTERY, function 0 for the others.
    public var readFunction: UInt8 { self == .unifiedBattery ? 1 : 0 }

    /// The reply's parameters (after the four echoed bytes) as a battery; `nil` if they carry
    /// neither a percent nor a level.
    public func parse(_ parameters: [UInt8]) -> RecognizedBattery? {
        switch self {
        case .unifiedBattery:
            guard parameters.count >= 3 else { return nil }
            let level: RecognizedBattery.Level? = switch parameters[1] {
            case 8: .full
            case 4: .good
            case 2: .low
            case 1: .critical
            default: nil
            }
            return battery(percent: Self.percent(parameters[0]), level: level, status: parameters[2])
        case .batteryStatus:
            guard parameters.count >= 3 else { return nil }
            return battery(percent: Self.percent(parameters[0]), level: nil, status: parameters[2])
        case .batteryVoltage:
            guard parameters.count >= 3 else { return nil }
            let millivolts = Int(parameters[0]) << 8 | Int(parameters[1])
            guard millivolts > 0 else { return nil }
            let flags = parameters[2]
            let charging = flags & 0x80 != 0
            let percent = Self.percent(millivolts: millivolts)
            return RecognizedBattery(percent: percent > 0 ? percent : nil, level: percent > 0 ? nil : .critical,
                                     isCharging: charging, isFull: charging && flags & 0x03 == 0x01, source: .hidpp)
        }
    }

    /// Status 1 recharging, 2 almost full, 3 full and 4 slow recharge count as charging
    /// (Solaar's `Battery.charging()`); 3 is full.
    private func battery(percent: Int?, level: RecognizedBattery.Level?, status: UInt8) -> RecognizedBattery? {
        guard percent != nil || level != nil else { return nil }
        return RecognizedBattery(percent: percent, level: percent == nil ? level : nil,
                                 isCharging: (1...4).contains(status), isFull: status == 3, source: .hidpp)
    }

    /// 1 to 100; 0 (unknown) and anything above 100: `nil`.
    private static func percent(_ byte: UInt8) -> Int? {
        (1...100).contains(byte) ? Int(byte) : nil
    }

    /// Solaar's `estimate_battery_level_percentage`: its 13-point table, linear in between.
    static let voltageTable: [(millivolts: Int, percent: Int)] = [
        (4186, 100), (4067, 90), (3989, 80), (3922, 70), (3859, 60), (3811, 50), (3778, 40),
        (3751, 30), (3717, 20), (3671, 10), (3646, 5), (3579, 2), (3500, 0),
    ]

    static func percent(millivolts: Int) -> Int {
        let table = voltageTable
        if millivolts >= table[0].millivolts { return table[0].percent }
        if millivolts <= table[table.count - 1].millivolts { return table[table.count - 1].percent }
        for (high, low) in zip(table, table.dropFirst()) where millivolts <= high.millivolts && millivolts >= low.millivolts {
            let span = Double(millivolts - low.millivolts) / Double(high.millivolts - low.millivolts)
            return Int((Double(low.percent) + span * Double(high.percent - low.percent)).rounded())
        }
        return 0
    }
}

/// One request Tecla may send, with the feature index it relies on (learnt from the device).
public struct HIDPPRequest: Sendable, Equatable {
    public let bytes: [UInt8]
    /// Feature index → feature ID this request uses; empty for the root.
    public let resolved: [UInt8: UInt16]

    public var deviceIndex: UInt8 { bytes[1] }
    public var featureIndex: UInt8 { bytes[2] }
    public var functionAndSoftwareID: UInt8 { bytes[3] }

    private init(device: UInt8, index: UInt8, function: UInt8, parameters: [UInt8], resolved: [UInt8: UInt16]) {
        var bytes = [HIDPP.longReportID, device, index, function << 4 | HIDPP.softwareID] + parameters
        bytes += Array(repeating: 0, count: HIDPP.longLength - bytes.count)
        self.bytes = bytes
        self.resolved = resolved
    }

    /// Root getFeature (index 0, function 0) for `feature`.
    public static func getFeature(_ feature: HIDPPBatteryFeature, device: UInt8) -> HIDPPRequest {
        HIDPPRequest(device: device, index: 0x00, function: 0,
                     parameters: [UInt8(feature.rawValue >> 8), UInt8(feature.rawValue & 0xFF)], resolved: [:])
    }

    /// The battery read of `feature` at the `index` the device answered.
    public static func readBattery(_ feature: HIDPPBatteryFeature, index: UInt8, device: UInt8) -> HIDPPRequest {
        HIDPPRequest(device: device, index: index, function: feature.readFunction, parameters: [],
                     resolved: [index: feature.rawValue])
    }
}

public enum HIDPPReply: Sendable, Equatable {
    /// The parameters after the four echoed bytes.
    case answer([UInt8])
    /// A HID++ 2.0 (0xFF) or 1.0 (0x8F) error, with its code.
    case error(UInt8)

    public var isAnswer: Bool {
        if case .answer = self { true } else { false }
    }

    /// `report` answers `request`, is its error, or is something else (`nil`: a notification,
    /// another device's reply…), as Solaar matches them.
    public static func match(_ report: [UInt8], to request: HIDPPRequest) -> HIDPPReply? {
        guard report.count >= 4, report[0] == HIDPP.shortReportID || report[0] == HIDPP.longReportID,
              report[1] == request.deviceIndex || report[1] == request.deviceIndex ^ 0xFF
        else { return nil }
        let echoes = { (offset: Int) in
            report.count > offset + 2 && report[offset] == request.featureIndex
                && report[offset + 1] == request.functionAndSoftwareID
        }
        if report[2] == 0xFF, echoes(3) { return .error(report[5]) }
        if report[0] == HIDPP.shortReportID, report[2] == 0x8F, echoes(3) { return .error(report[5]) }
        guard report[2] == request.featureIndex, report[3] == request.functionAndSoftwareID else { return nil }
        return .answer(Array(report[4...]))
    }
}
