public enum HIDPPSafetyError: Error, Equatable, Sendable {
    /// Not 20 bytes with the long report ID 0x11 first.
    case malformedFrame
    case deviceNotAllowed(UInt8)
    case softwareIDNotAllowed(UInt8)
    case featureNotAllowed(UInt16)
    /// The request names no battery feature for this index.
    case indexNotResolved(UInt8)
    /// 0xFF anywhere, or 0x00 named as a battery feature's index.
    case indexNotAllowed(UInt8)
    case functionNotAllowed(feature: UInt16, function: UInt8)
    case parametersNotAllowed
}

/// Every HID++ frame must pass this gate before it leaves; anything else is refused. Read
/// only, by exact shape. It pins the report ID (0x11), the length (20), the device (0xFF on the
/// cable, 1 behind a receiver), Tecla's software ID, the function and zero parameters:
///
/// 1. Root getFeature (index 0, function 0) for 0x1004, 0x1000 or 0x1001, nothing after the ID.
/// 2. At the index the request names for one of them, only its read: function 1 (getStatus) of
///    0x1004, function 0 of 0x1000 and 0x1001, with no parameters.
///
/// What the gate cannot check is which feature really sits at that index: it is the device's own
/// answer to getFeature. `HIDPPBatteryReader` asks for it twice and goes on only if both answers
/// agree, no other reply with the same header arrived meanwhile, and the index is neither 0x00
/// nor 0xFF. The gate refuses index 0xFF everywhere and 0x00 as a feature's index. DFU, firmware,
/// onboard profiles, lighting and pairing can never be asked for at the root, and a request
/// that names one for its index is refused.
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
        guard index != 0xFF, resolved[0x00] == nil else { throw .indexNotAllowed(index) }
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
