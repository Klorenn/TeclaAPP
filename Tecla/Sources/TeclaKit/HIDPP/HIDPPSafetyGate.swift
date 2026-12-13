public enum HIDPPSafetyError: Error, Equatable, Sendable {
    /// Not 20 bytes with the long report ID 0x11 first.
    case malformedFrame
    case deviceNotAllowed(UInt8)
    case softwareIDNotAllowed(UInt8)
    case featureNotAllowed(UInt16)
    /// A feature index the device did not give for a battery feature.
    case indexNotResolved(UInt8)
    case functionNotAllowed(feature: UInt16, function: UInt8)
    case parametersNotAllowed
}

/// Every HID++ frame must pass this gate before it leaves; anything else is refused. Read
/// only, by exact shape:
///
/// 1. Root getFeature (index 0, function 0) for 0x1004, 0x1000 or 0x1001, nothing after the ID.
/// 2. At an index the device answered for one of them, only its read: function 1 (getStatus)
///    of 0x1004, function 0 of 0x1000 and 0x1001, with no parameters.
///
/// Long report 0x11, 20 bytes, device 0xFF (cable) or 1 (receiver), Solaar's software ID.
/// DFU, firmware, onboard profiles, lighting and pairing features are refused even if a
/// device were to claim one sits at a resolved index.
public enum HIDPPSafetyGate {
    public static let deviceIndices: Set<UInt8> = [HIDPP.wiredDevice, HIDPP.receiverSlot]
    /// The battery features and their only function.
    public static let readFunctions: [UInt16: UInt8] = Dictionary(
        uniqueKeysWithValues: HIDPPBatteryFeature.allCases.map { ($0.rawValue, $0.readFunction) })
    /// Never, whatever the shape: DFU (0x00C0–0x00D0), FIRMWARE_PROPERTIES 0x1F1F, ONBOARD_PROFILES
    /// 0x8100, LED_CONTROL 0x1300, RGB 0x8070/0x8071, PER_KEY_LIGHTING 0x8080/0x8081 and
    /// FORCE_PAIRING 0x1500.
    public static let neverFeatures: Set<UInt16> = Set(0x00C0...0x00D0)
        .union([0x1F1F, 0x8100, 0x1300, 0x8070, 0x8071, 0x8080, 0x8081, 0x1500])

    public static func check(_ frame: [UInt8], resolved: [UInt8: UInt16]) throws(HIDPPSafetyError) {
        guard frame.count == HIDPP.longLength, frame[0] == HIDPP.longReportID else { throw .malformedFrame }
        guard deviceIndices.contains(frame[1]) else { throw .deviceNotAllowed(frame[1]) }
        guard frame[3] & 0x0F == HIDPP.softwareID else { throw .softwareIDNotAllowed(frame[3] & 0x0F) }
        let index = frame[2]
        let function = frame[3] >> 4
        func zero(from start: Int) -> Bool { frame[start...].allSatisfy { $0 == 0 } }

        if index == 0x00 {
            let feature = UInt16(frame[4]) << 8 | UInt16(frame[5])
            guard function == 0 else { throw .functionNotAllowed(feature: 0x0000, function: function) }
            guard !neverFeatures.contains(feature), readFunctions[feature] != nil else { throw .featureNotAllowed(feature) }
            guard zero(from: 6) else { throw .parametersNotAllowed }
            return
        }
        guard let feature = resolved[index] else { throw .indexNotResolved(index) }
        guard !neverFeatures.contains(feature), let allowed = readFunctions[feature] else { throw .featureNotAllowed(feature) }
        guard function == allowed else { throw .functionNotAllowed(feature: feature, function: function) }
        guard zero(from: 4) else { throw .parametersNotAllowed }
    }
}
