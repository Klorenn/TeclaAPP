/// One opened HID++ interface (page 0xFF00, usage 2), for the length of one poll.
public protocol HIDPPLink: Sendable {
    /// Sends one 20-byte long report. The link checks `HIDPPSafetyGate` again before it leaves.
    func send(_ request: HIDPPRequest) async throws
    /// The next HID++ input report (0x10 or 0x11 first), or `nil` once `timeout` passes.
    func nextReport(timeout: Duration) async -> [UInt8]?
    func close()
}

/// Opens a HID++ interface by registry ID, without exclusivity; `nil` if it cannot be opened
/// (no Input Monitoring permission, gone…).
public protocol HIDPPOpening: Sendable {
    func open(registryID: UInt64) -> (any HIDPPLink)?
}

/// The HID++ 2.0 battery of one Logitech keyboard, from its attachment to its removal. Read
/// only, experimental:
///
/// - First poll: getFeature 0x1004, then 0x1000, then 0x1001, until one is there (index ≠ 0);
///   then its read. Later polls: the read only.
/// - An error reply, a timeout or a refused frame stops HID++ for this device for good
///   (`gaveUp`): nothing more is sent until it is attached again. Nothing is ever retried.
public struct HIDPPBatteryReader: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case fresh
        case ready(HIDPPBatteryFeature, index: UInt8)
        case gaveUp
    }

    /// Per request, like Solaar's (0.9 s for a receiver, 4 s for a device).
    public static let timeout: Duration = .seconds(2)

    public let deviceIndex: UInt8
    public private(set) var state: State = .fresh

    public init(deviceIndex: UInt8) {
        self.deviceIndex = deviceIndex
    }

    /// The interface could not be opened.
    public mutating func giveUp() {
        state = .gaveUp
    }

    public mutating func poll(over link: any HIDPPLink) async -> RecognizedBattery? {
        if state == .fresh {
            for feature in HIDPPBatteryFeature.allCases {
                guard case .answer(let parameters)? = await exchange(.getFeature(feature, device: deviceIndex), link),
                      let index = parameters.first
                else { return stop() }
                if index != 0 {
                    state = .ready(feature, index: index)
                    break
                }
            }
            // None of the three: no battery to read.
            if state == .fresh { return stop() }
        }
        guard case .ready(let feature, let index) = state else { return nil }
        guard case .answer(let parameters)? = await exchange(.readBattery(feature, index: index, device: deviceIndex), link)
        else { return stop() }
        return feature.parse(parameters)
    }

    private mutating func stop() -> RecognizedBattery? {
        state = .gaveUp
        return nil
    }

    /// Sends `request` and waits for its reply, skipping anything else; `nil` when the gate
    /// refuses it, the send fails or the time runs out.
    private func exchange(_ request: HIDPPRequest, _ link: any HIDPPLink) async -> HIDPPReply? {
        do {
            try HIDPPSafetyGate.check(request.bytes, resolved: request.resolved)
            try await link.send(request)
        } catch {
            return nil
        }
        let deadline = ContinuousClock.now + Self.timeout
        while true {
            let left = deadline - ContinuousClock.now
            guard left > .zero, let report = await link.nextReport(timeout: left) else { return nil }
            if let reply = HIDPPReply.match(report, to: request) { return reply }
        }
    }
}
