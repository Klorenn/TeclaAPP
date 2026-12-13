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
/// only, experimental, and off unless the user turned it on:
///
/// - First poll: getFeature 0x1004, then 0x1000, then 0x1001, until one is there; then its read.
///   Later polls: the read only.
/// - The index comes from the device's answer, and another HID++ client on the same interface
///   can cause a reply with the same header. So each getFeature is asked twice, and Tecla goes on
///   only if both answers agree, each ask saw exactly one reply with that header in its whole
///   window, and the index is not 0xFF. 0x00 twice means «not there»: the next feature (nothing
///   is ever sent at index 0).
/// - An error reply, a timeout, a refused frame or any doubt above stops HID++ for this device
///   for good (`gaveUp`): nothing more is sent until it is attached again. Nothing is retried.
public struct HIDPPBatteryReader: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case fresh
        case ready(HIDPPBatteryFeature, index: UInt8)
        case gaveUp
    }

    /// Per request, like Solaar's (0.9 s for a receiver, 4 s for a device). A getFeature ask
    /// listens for all of it, to see a second reply.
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
                let request = HIDPPRequest.getFeature(feature, device: deviceIndex)
                guard let first = await askIndex(request, link), first != 0xFF,
                      let second = await askIndex(request, link), second == first
                else { return stop() }
                if first != 0x00 {
                    state = .ready(feature, index: first)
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

    /// One getFeature ask: the index answered, if exactly one answer with its header came in the
    /// whole window and no error did. `nil` for anything else.
    private func askIndex(_ request: HIDPPRequest, _ link: any HIDPPLink) async -> UInt8? {
        guard await send(request, link) else { return nil }
        var index: UInt8?
        var answers = 0
        let deadline = ContinuousClock.now + Self.timeout
        while true {
            let left = deadline - ContinuousClock.now
            guard left > .zero, let report = await link.nextReport(timeout: left) else { break }
            switch HIDPPReply.match(report, to: request) {
            case .answer(let parameters)?:
                answers += 1
                index = parameters.first
            case .error?:
                return nil
            case nil:
                continue
            }
        }
        return answers == 1 ? index : nil
    }

    /// Sends `request` and waits for its reply, skipping anything else; `nil` when the gate
    /// refuses it, the send fails or the time runs out.
    private func exchange(_ request: HIDPPRequest, _ link: any HIDPPLink) async -> HIDPPReply? {
        guard await send(request, link) else { return nil }
        let deadline = ContinuousClock.now + Self.timeout
        while true {
            let left = deadline - ContinuousClock.now
            guard left > .zero, let report = await link.nextReport(timeout: left) else { return nil }
            if let reply = HIDPPReply.match(report, to: request) { return reply }
        }
    }

    /// Through the gate, then out; `false` if either refuses.
    private func send(_ request: HIDPPRequest, _ link: any HIDPPLink) async -> Bool {
        do {
            try HIDPPSafetyGate.check(request.bytes, resolved: request.resolved)
            try await link.send(request)
            return true
        } catch {
            return false
        }
    }
}
