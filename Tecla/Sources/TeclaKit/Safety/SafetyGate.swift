/// Transport channel an outgoing report would travel over.
public enum Channel: Sendable, Equatable { case receiver, cable }

public enum SafetyError: Error, Equatable {
    case malformedFrame
    case commandNotAllowed(command: UInt8, channel: Channel)
}

/// Every outgoing report must pass this gate. Default is deny: only commands
/// explicitly listed in `allowedCommands` are accepted, and commands in the
/// per-channel "never" lists are rejected unconditionally.
public enum SafetyGate {
    public static let neverOnReceiver: Set<UInt8> = [
        0x01, 0x02, 0x03, 0x04, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B,
        0x45, 0x46, 0x47, 0x48, 0x52, 0x81, 0x8E, 0xFC, 0xFD, 0xFE,
    ]
    public static let neverOnCable: Set<UInt8> = [
        0x11, 0x81, 0x88, 0x89, 0x8B, 0x8E, 0x91, 0x9D, 0x9E, 0x9F, 0xA0, 0xA1, 0xA2,
    ]

    public static func allowedCommands(channel: Channel, model: KeyboardModel?) -> Set<UInt8> {
        switch channel {
        case .receiver:
            guard model != nil else { return [0x05] }
            return [0x05, 0x4A, 0x41, 0x42, 0x43, 0x44, 0x49, 0x88]
        case .cable:
            return []  // Nothing goes over the cable in this plan.
        }
    }

    public static func check(_ bytes: [UInt8], channel: Channel, model: KeyboardModel?) throws(SafetyError) {
        guard bytes.count == 20, bytes[0] == ReceiverFrame.reportID,
              ReceiverFrame.checksum(bytes[0..<19]) == bytes[19]
        else { throw .malformedFrame }
        let command = bytes[1]
        let never = channel == .receiver ? neverOnReceiver : neverOnCable
        guard !never.contains(command),
              allowedCommands(channel: channel, model: model).contains(command)
        else { throw .commandNotAllowed(command: command, channel: channel) }
    }
}
