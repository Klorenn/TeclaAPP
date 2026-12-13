extension KeyboardState {
    /// What the menu shows: the receiver's state while it reaches the keyboard (connected or an
    /// unknown model); otherwise the cable's when one is plugged in (a keyboard on its cable has
    /// its radio off), whatever the receiver's failure, or `.noPermission` when the cable could
    /// not be opened for lack of it; with no cable, a recognised keyboard while there is no
    /// receiver (or, for an AULA one only, no permission and no receiver seen), else the
    /// receiver's state. Another brand's keyboard never hides the missing permission.
    public static func combined(receiver: KeyboardState, receiverSeen: Bool, cablePlugged: Bool, cableOpen: Bool,
                                cablePermissionDenied: Bool, cableModel: KeyboardModel?,
                                recognized: RecognizedKeyboard?) -> KeyboardState {
        switch receiver {
        case .connected, .unknownModel: return receiver
        default: break
        }
        guard cablePlugged else {
            if let recognized,
               receiver == .noReceiver || (receiver == .noPermission && !receiverSeen && recognized.isAula) {
                return .recognized(recognized)
            }
            return receiver
        }
        if cablePermissionDenied, !cableOpen { return .noPermission }
        return .cable(cableModel)
    }
}

/// The extra line of a link: the last problem, and whether a battery read left it, so the next
/// good battery reading clears it (a notice or a poll alike).
public struct LinkMessage: Equatable, Sendable {
    public private(set) var text: String?
    private var fromBattery = false

    public init() {}

    public mutating func set(_ text: String?, fromBattery: Bool = false) {
        self.text = text
        self.fromBattery = text != nil && fromBattery
    }

    /// A battery reading arrived: a message a battery read left goes away.
    public mutating func batteryRead() {
        guard fromBattery else { return }
        set(nil)
    }
}
