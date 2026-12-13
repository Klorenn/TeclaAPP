import Foundation
import Synchronization
import Testing
@testable import TeclaKit

/// 20 bytes: `head` then zeros.
private func long(_ head: [UInt8]) -> [UInt8] { head + Array(repeating: 0, count: 20 - head.count) }
/// 7 bytes: `head` then zeros.
private func short(_ head: [UInt8]) -> [UInt8] { head + Array(repeating: 0, count: 7 - head.count) }

// MARK: - Frames (Solaar `base.py`: request id = feature index << 8 | function << 4 | software ID)

/// Root getFeature is function 0 of feature index 0 (Solaar's `request(0x0000, pack("!H", id))`),
/// with the feature ID big-endian; long report 0x11, 20 bytes. Software ID 0x0E: Solaar's
/// `base.py` lists 0x01 (kernel), 0x07 (OpenRGB), 0x0A (LGSTrayEx), 0x0B (Solaar), 0x0D (G HUB)
/// and 0x0F (firmware); logiops uses 0x02/0x03 and libratbag 0x08.
@Test func getFeatureFramesMatchSolaar() {
    #expect(HIDPPRequest.getFeature(.unifiedBattery, device: 0xFF).bytes
            == long([0x11, 0xFF, 0x00, 0x0E, 0x10, 0x04]))
    #expect(HIDPPRequest.getFeature(.batteryStatus, device: 0xFF).bytes
            == long([0x11, 0xFF, 0x00, 0x0E, 0x10, 0x00]))
    #expect(HIDPPRequest.getFeature(.batteryVoltage, device: 0x01).bytes
            == long([0x11, 0x01, 0x00, 0x0E, 0x10, 0x01]))
    #expect(HIDPPRequest.getFeature(.unifiedBattery, device: 0xFF).resolved == [:])
}

/// UNIFIED_BATTERY is read with function 1 (Solaar's `feature_request(UNIFIED_BATTERY, 0x10)`),
/// BATTERY_STATUS and BATTERY_VOLTAGE with function 0; no parameters.
@Test func batteryFramesMatchSolaar() {
    let unified = HIDPPRequest.readBattery(.unifiedBattery, index: 0x06, device: 0xFF)
    #expect(unified.bytes == long([0x11, 0xFF, 0x06, 0x1E]))
    #expect(unified.resolved == [0x06: 0x1004])
    #expect(HIDPPRequest.readBattery(.batteryStatus, index: 0x04, device: 0x01).bytes == long([0x11, 0x01, 0x04, 0x0E]))
    #expect(HIDPPRequest.readBattery(.batteryVoltage, index: 0x05, device: 0xFF).bytes == long([0x11, 0xFF, 0x05, 0x0E]))
    #expect(HIDPP.softwareID == 0x0E)
    #expect(![0x00, 0x01, 0x02, 0x03, 0x07, 0x08, 0x0A, 0x0B, 0x0D, 0x0F].contains(HIDPP.softwareID))
}

// MARK: - The gate

private let resolvedIndex: UInt8 = 0x06

@Test func everyFrameTeclaBuildsPassesTheGate() throws {
    for device: UInt8 in [0xFF, 0x01] {
        for feature in HIDPPBatteryFeature.allCases {
            let get = HIDPPRequest.getFeature(feature, device: device)
            try HIDPPSafetyGate.check(get.bytes, resolved: get.resolved)
            let read = HIDPPRequest.readBattery(feature, index: resolvedIndex, device: device)
            try HIDPPSafetyGate.check(read.bytes, resolved: read.resolved)
        }
    }
}

/// Byte 3 (function << 4 | software ID) over all 256 values: on the root only getFeature with
/// Tecla's software ID; on each battery feature only its read function.
@Test(arguments: [nil] + HIDPPBatteryFeature.allCases.map(Optional.some))
func functionSweep(feature: HIDPPBatteryFeature?) {
    var allowed: [UInt8] = []
    for byte in 0...255 {
        var frame: [UInt8]
        var resolved: [UInt8: UInt16] = [:]
        if let feature {
            frame = HIDPPRequest.readBattery(feature, index: resolvedIndex, device: 0xFF).bytes
            resolved = [resolvedIndex: feature.rawValue]
        } else {
            frame = HIDPPRequest.getFeature(.unifiedBattery, device: 0xFF).bytes
        }
        frame[3] = UInt8(byte)
        if (try? HIDPPSafetyGate.check(frame, resolved: resolved)) != nil { allowed.append(UInt8(byte)) }
    }
    switch feature {
    case nil: #expect(allowed == [0x0E])
    case .unifiedBattery?: #expect(allowed == [0x1E])
    case .batteryStatus?, .batteryVoltage?: #expect(allowed == [0x0E])
    }
}

/// Every feature ID through the root: only the three battery features.
@Test func featureSweepOnlyBatteryFeatures() {
    var allowed: [UInt16] = []
    var frame = HIDPPRequest.getFeature(.unifiedBattery, device: 0xFF).bytes
    for feature in 0...0xFFFF {
        frame[4] = UInt8(feature >> 8)
        frame[5] = UInt8(feature & 0xFF)
        if (try? HIDPPSafetyGate.check(frame, resolved: [:])) != nil { allowed.append(UInt16(feature)) }
    }
    #expect(allowed == [0x1000, 0x1001, 0x1004])
}

/// Byte 2 (feature index): only the index the request names for its battery feature. The gate
/// cannot know what really sits there: that is the device's own answer, which the reader asks
/// for twice (`readerNeedsTheSameIndexTwice`).
@Test func featureIndexSweep() {
    var allowed: [UInt8] = []
    var frame = HIDPPRequest.readBattery(.batteryStatus, index: resolvedIndex, device: 0xFF).bytes
    for index in 0...255 {
        frame[2] = UInt8(index)
        if (try? HIDPPSafetyGate.check(frame, resolved: [resolvedIndex: 0x1000])) != nil { allowed.append(UInt8(index)) }
    }
    #expect(allowed == [resolvedIndex])
}

/// 0x00 is the root and 0xFF is no feature index: never named as a battery feature's.
@Test func gateRefusesIndexesZeroAndFF() {
    for feature in HIDPPBatteryFeature.allCases {
        for index: UInt8 in [0x00, 0xFF] {
            let read = HIDPPRequest.readBattery(feature, index: index, device: 0xFF)
            #expect(throws: HIDPPSafetyError.indexNotAllowed(index)) {
                try HIDPPSafetyGate.check(read.bytes, resolved: read.resolved) }
        }
    }
    var frame = HIDPPRequest.getFeature(.unifiedBattery, device: 0x01).bytes
    frame[2] = 0xFF
    #expect(throws: HIDPPSafetyError.indexNotAllowed(0xFF)) { try HIDPPSafetyGate.check(frame, resolved: [:]) }
}

@Test func deviceIndexSweep() {
    var allowed: [UInt8] = []
    var frame = HIDPPRequest.getFeature(.unifiedBattery, device: 0xFF).bytes
    for device in 0...255 {
        frame[1] = UInt8(device)
        if (try? HIDPPSafetyGate.check(frame, resolved: [:])) != nil { allowed.append(UInt8(device)) }
    }
    #expect(allowed == [0x01, 0xFF])
}

/// DFU, firmware properties, onboard profiles, lighting and pairing can never be asked for at
/// the root, and a request that names one for its index is refused. (What really sits at an
/// index is the device's answer: the gate pins report, length, software ID, function and zero
/// parameters, not the feature.)
@Test func neverFeaturesCannotBeAskedForOrNamed() {
    let never: [UInt16] = [0x00C0, 0x00C1, 0x00C2, 0x00C3, 0x00D0, 0x1F1F, 0x8100, 0x1300, 0x8070, 0x8071,
                           0x8080, 0x8081, 0x1500]
    for feature in never {
        #expect(HIDPPSafetyGate.neverFeatures.contains(feature))
        var root = HIDPPRequest.getFeature(.unifiedBattery, device: 0xFF).bytes
        root[4] = UInt8(feature >> 8)
        root[5] = UInt8(feature & 0xFF)
        #expect(throws: HIDPPSafetyError.self) { try HIDPPSafetyGate.check(root, resolved: [:]) }
        for function: UInt8 in 0...15 {
            let frame = long([0x11, 0xFF, 0x07, function << 4 | 0x0E])
            #expect(throws: HIDPPSafetyError.self) { try HIDPPSafetyGate.check(frame, resolved: [0x07: feature]) }
        }
    }
    #expect(HIDPPSafetyGate.neverFeatures.isDisjoint(with: HIDPPBatteryFeature.allCases.map(\.rawValue)))
}

@Test func malformedFramesAreRefused() {
    let good = HIDPPRequest.getFeature(.unifiedBattery, device: 0xFF).bytes
    #expect(throws: HIDPPSafetyError.malformedFrame) { try HIDPPSafetyGate.check(Array(good.prefix(19)), resolved: [:]) }
    #expect(throws: HIDPPSafetyError.malformedFrame) { try HIDPPSafetyGate.check(good + [0], resolved: [:]) }
    // Short report 0x10: Tecla only sends long ones.
    #expect(throws: HIDPPSafetyError.malformedFrame) {
        try HIDPPSafetyGate.check(short([0x10, 0xFF, 0x00, 0x0E, 0x10, 0x04]), resolved: [:]) }
    // Any parameter byte past the feature ID.
    for position in 6..<20 {
        var frame = good
        frame[position] = 1
        #expect(throws: HIDPPSafetyError.parametersNotAllowed) { try HIDPPSafetyGate.check(frame, resolved: [:]) }
    }
    for position in 4..<20 {
        var frame = HIDPPRequest.readBattery(.unifiedBattery, index: 6, device: 0xFF).bytes
        frame[position] = 1
        #expect(throws: HIDPPSafetyError.parametersNotAllowed) {
            try HIDPPSafetyGate.check(frame, resolved: [6: 0x1004]) }
    }
}

// MARK: - Replies

@Test func repliesMatchTheirRequest() {
    let get = HIDPPRequest.getFeature(.unifiedBattery, device: 0xFF)
    #expect(HIDPPReply.match(long([0x11, 0xFF, 0x00, 0x0E, 0x06, 0x00, 0x02]), to: get)
            == .answer(Array(long([0x06, 0x00, 0x02]).prefix(16))))
    // Bluetooth devices answer 0xFF with 0x00 (Solaar: `devnumber ^ 0xFF`).
    #expect(HIDPPReply.match(long([0x11, 0x00, 0x00, 0x0E, 0x06]), to: get)?.isAnswer == true)
    // HID++ 2.0 error: 0xFF, the request's index and function, the error code.
    #expect(HIDPPReply.match(long([0x11, 0xFF, 0xFF, 0x00, 0x0E, 0x05]), to: get) == .error(0x05))
    // HID++ 1.0 error from a receiver: short report, 0x8F.
    let receiver = HIDPPRequest.readBattery(.unifiedBattery, index: 6, device: 0x01)
    #expect(HIDPPReply.match(short([0x10, 0x01, 0x8F, 0x06, 0x1E, 0x09]), to: receiver) == .error(0x09))
    // Not ours: another device, another function, a notification (software ID 0), DJ report.
    #expect(HIDPPReply.match(long([0x11, 0x02, 0x06, 0x1E, 0x50]), to: receiver) == nil)
    #expect(HIDPPReply.match(long([0x11, 0x01, 0x06, 0x0E, 0x50]), to: receiver) == nil)
    #expect(HIDPPReply.match(long([0x11, 0x01, 0x06, 0x10, 0x50]), to: receiver) == nil)
    #expect(HIDPPReply.match(long([0x11, 0x01, 0xFF, 0x06, 0x0E, 0x05]), to: receiver) == nil)
    #expect(HIDPPReply.match([0x20, 0x01, 0x41, 0x0C], to: receiver) == nil)
    #expect(HIDPPReply.match([0x11, 0x01], to: receiver) == nil)
}

/// UNIFIED_BATTERY status: percent, level (8 full, 4 good, 2 low, 1 critical), status
/// (1 recharging, 2 almost full, 3 full, 4 slow recharge count as charging), per Solaar.
@Test func unifiedBatteryParsing() {
    let parse = HIDPPBatteryFeature.unifiedBattery.parse
    #expect(parse([0x57, 0x04, 0x00, 0x00]) == RecognizedBattery(percent: 87, source: .hidpp))
    #expect(parse([0x40, 0x04, 0x01, 0x01]) == RecognizedBattery(percent: 64, isCharging: true, source: .hidpp))
    #expect(parse([0x64, 0x08, 0x03, 0x01]) == RecognizedBattery(percent: 100, isCharging: true, isFull: true, source: .hidpp))
    #expect(parse([0x30, 0x04, 0x04, 0x01])?.isCharging == true)
    #expect(parse([0x30, 0x04, 0x05, 0x00])?.isCharging == false)
    // No percent: the level.
    #expect(parse([0x00, 0x08, 0x00, 0x00]) == RecognizedBattery(level: .full, source: .hidpp))
    #expect(parse([0x00, 0x04, 0x00, 0x00])?.level == .good)
    #expect(parse([0x00, 0x02, 0x00, 0x00])?.level == .low)
    #expect(parse([0x00, 0x01, 0x00, 0x00])?.level == .critical)
    // Nothing usable: nothing shown.
    #expect(parse([0x00, 0x00, 0x01, 0x00]) == nil)
    #expect(parse([0xC8, 0x00, 0x00, 0x00]) == nil)
    #expect(parse([0x57, 0x04]) == nil)
}

/// BATTERY_STATUS: discharge level (0 unknown), next level, status.
@Test func batteryStatusParsing() {
    let parse = HIDPPBatteryFeature.batteryStatus.parse
    #expect(parse([0x50, 0x32, 0x00]) == RecognizedBattery(percent: 80, source: .hidpp))
    #expect(parse([0x1E, 0x14, 0x01]) == RecognizedBattery(percent: 30, isCharging: true, source: .hidpp))
    #expect(parse([0x64, 0x00, 0x03]) == RecognizedBattery(percent: 100, isCharging: true, isFull: true, source: .hidpp))
    #expect(parse([0x00, 0x00, 0x01]) == nil)
    #expect(parse([0x50, 0x32]) == nil)
}

/// BATTERY_VOLTAGE: millivolts big-endian and flags (bit 7 charging, low bits 1 = full), with
/// Solaar's voltage table for the percent.
@Test func batteryVoltageParsing() {
    let parse = HIDPPBatteryFeature.batteryVoltage.parse
    // 3946 mV: between 3989 (80) and 3922 (70) → 73.6 → 74.
    #expect(parse([0x0F, 0x6A, 0x00]) == RecognizedBattery(percent: 74, source: .hidpp))
    #expect(parse([0x0F, 0x6A, 0x80]) == RecognizedBattery(percent: 74, isCharging: true, source: .hidpp))
    #expect(parse([0x10, 0x5A, 0x81]) == RecognizedBattery(percent: 100, isCharging: true, isFull: true, source: .hidpp))
    #expect(parse([0x0E, 0xE3, 0x00])?.percent == 50)       // 3811 mV, a table point
    #expect(parse([0x0D, 0xAC, 0x00]) == RecognizedBattery(level: .critical, source: .hidpp))  // 3500 mV → 0 %
    #expect(parse([0x00, 0x00, 0x00]) == nil)
    #expect(HIDPPBatteryFeature.percent(millivolts: 5000) == 100)
    #expect(HIDPPBatteryFeature.percent(millivolts: 3000) == 0)
    #expect(HIDPPBatteryFeature.percent(millivolts: 3579) == 2)
    #expect(HIDPPBatteryFeature.percent(millivolts: 3700) == 16)  // 3671 (10) to 3717 (20): 16.3
}

// MARK: - Reading, on a fake link

/// Answers each request it is sent with the reports scripted for it: first those in `sequence`
/// (one list per send, in order), then `script` (the same every time). With none left, the wait
/// times out at once. Records every frame.
final class FakeHIDPPLink: HIDPPLink {
    private struct State {
        var script: [[UInt8]: [[UInt8]]]
        var sequence: [[UInt8]: [[[UInt8]]]]
        var pending: [[UInt8]] = []
        var sent: [[UInt8]] = []
        var closed = false
    }
    private let state: Mutex<State>

    init(_ script: [[UInt8]: [[UInt8]]] = [:], sequence: [[UInt8]: [[[UInt8]]]] = [:]) {
        state = Mutex(State(script: script, sequence: sequence))
    }

    func send(_ request: HIDPPRequest) async throws {
        state.withLock { state in
            state.sent.append(request.bytes)
            if var next = state.sequence[request.bytes], !next.isEmpty {
                state.pending += next.removeFirst()
                state.sequence[request.bytes] = next
            } else {
                state.pending += state.script[request.bytes] ?? []
            }
        }
    }

    func nextReport(timeout: Duration) async -> [UInt8]? {
        state.withLock { state in state.pending.isEmpty ? nil : state.pending.removeFirst() }
    }

    func close() { state.withLock { $0.closed = true } }

    var sent: [[UInt8]] { state.withLock { $0.sent } }
    var closed: Bool { state.withLock { $0.closed } }
}

private let getUnified = HIDPPRequest.getFeature(.unifiedBattery, device: 0xFF).bytes
private let getStatus = HIDPPRequest.getFeature(.batteryStatus, device: 0xFF).bytes
private let getVoltage = HIDPPRequest.getFeature(.batteryVoltage, device: 0xFF).bytes

@Test func readerFindsUnifiedBatteryThenReadsOnlyIt() async {
    let read = HIDPPRequest.readBattery(.unifiedBattery, index: 0x06, device: 0xFF).bytes
    let link = FakeHIDPPLink([
        getUnified: [long([0x11, 0xFF, 0x00, 0x0E, 0x06, 0x00, 0x02])],
        read: [long([0x11, 0xFF, 0x06, 0x1E, 0x57, 0x04, 0x00, 0x00])],
    ])
    var reader = HIDPPBatteryReader(deviceIndex: 0xFF)
    #expect(await reader.poll(over: link) == RecognizedBattery(percent: 87, source: .hidpp))
    #expect(reader.state == .ready(.unifiedBattery, index: 0x06))
    #expect(await reader.poll(over: link)?.percent == 87)
    // getFeature twice (the same index both times), then only the read.
    #expect(link.sent == [getUnified, getUnified, read, read])
}

/// Index 0 means «not there» (twice): the next feature, in Solaar's order 0x1004, 0x1000, 0x1001.
/// Nothing is ever sent at index 0.
@Test func readerFallsBackToOlderBatteryFeatures() async {
    let read = HIDPPRequest.readBattery(.batteryVoltage, index: 0x05, device: 0xFF).bytes
    let link = FakeHIDPPLink([
        getUnified: [long([0x11, 0xFF, 0x00, 0x0E, 0x00])],
        getStatus: [long([0x11, 0xFF, 0x00, 0x0E, 0x00])],
        getVoltage: [long([0x11, 0xFF, 0x00, 0x0E, 0x05])],
        read: [long([0x11, 0xFF, 0x05, 0x0E, 0x0F, 0x6A, 0x80])],
    ])
    var reader = HIDPPBatteryReader(deviceIndex: 0xFF)
    #expect(await reader.poll(over: link) == RecognizedBattery(percent: 74, isCharging: true, source: .hidpp))
    #expect(link.sent == [getUnified, getUnified, getStatus, getStatus, getVoltage, getVoltage, read])
}

@Test func readerSkipsNotificationsWhileWaiting() async {
    let read = HIDPPRequest.readBattery(.batteryStatus, index: 0x04, device: 0x01).bytes
    let getStatus1 = HIDPPRequest.getFeature(.batteryStatus, device: 0x01).bytes
    let getUnified1 = HIDPPRequest.getFeature(.unifiedBattery, device: 0x01).bytes
    let link = FakeHIDPPLink([
        getUnified1: [long([0x11, 0x01, 0x00, 0x0E, 0x00])],
        getStatus1: [[0x20, 0x01, 0x41, 0x0C, 0x00], long([0x11, 0x01, 0x04, 0x00, 0x50]),
                     long([0x11, 0x01, 0x00, 0x0E, 0x04])],
        read: [long([0x11, 0x01, 0x04, 0x0E, 0x50, 0x32, 0x00])],
    ])
    var reader = HIDPPBatteryReader(deviceIndex: 0x01)
    #expect(await reader.poll(over: link)?.percent == 80)
}

/// An error reply stops HID++ for the device: nothing more is ever sent until it is
/// attached again (a new reader).
@Test(arguments: [long([0x11, 0xFF, 0xFF, 0x00, 0x0E, 0x05]), short([0x10, 0xFF, 0x8F, 0x00, 0x0E, 0x09])])
func readerGivesUpOnAnErrorReply(error: [UInt8]) async {
    let link = FakeHIDPPLink([getUnified: [error]])
    var reader = HIDPPBatteryReader(deviceIndex: 0xFF)
    #expect(await reader.poll(over: link) == nil)
    #expect(reader.state == .gaveUp)
    #expect(await reader.poll(over: link) == nil)
    #expect(link.sent == [getUnified])
}

@Test func readerGivesUpOnATimeoutWithoutRetrying() async {
    let link = FakeHIDPPLink()
    var reader = HIDPPBatteryReader(deviceIndex: 0x01)
    #expect(await reader.poll(over: link) == nil)
    #expect(reader.state == .gaveUp)
    #expect(await reader.poll(over: link) == nil)
    #expect(link.sent == [HIDPPRequest.getFeature(.unifiedBattery, device: 0x01).bytes])
}

@Test func readerGivesUpWhenTheBatteryReadFails() async {
    let link = FakeHIDPPLink([getUnified: [long([0x11, 0xFF, 0x00, 0x0E, 0x06])]])
    var reader = HIDPPBatteryReader(deviceIndex: 0xFF)
    #expect(await reader.poll(over: link) == nil)
    #expect(reader.state == .gaveUp)
    #expect(link.sent.count == 3)
}

@Test func readerGivesUpWithoutBatteryFeatures() async {
    let none = long([0x11, 0xFF, 0x00, 0x0E, 0x00])
    let link = FakeHIDPPLink([getUnified: [none], getStatus: [none], getVoltage: [none]])
    var reader = HIDPPBatteryReader(deviceIndex: 0xFF)
    #expect(await reader.poll(over: link) == nil)
    #expect(reader.state == .gaveUp)
    #expect(await reader.poll(over: link) == nil)
    #expect(link.sent == [getUnified, getUnified, getStatus, getStatus, getVoltage, getVoltage])
}

/// The index is the device's answer, and another HID++ client on the same interface can cause a
/// reply with the same header: two answers that differ mean «not sure», so no read is sent.
@Test func readerNeedsTheSameIndexTwice() async {
    let link = FakeHIDPPLink(sequence: [getUnified: [[long([0x11, 0xFF, 0x00, 0x0E, 0x06])],
                                                     [long([0x11, 0xFF, 0x00, 0x0E, 0x0D])]]])
    var reader = HIDPPBatteryReader(deviceIndex: 0xFF)
    #expect(await reader.poll(over: link) == nil)
    #expect(reader.state == .gaveUp)
    #expect(await reader.poll(over: link) == nil)
    #expect(link.sent == [getUnified, getUnified])
    // «Not there» once and an index the other time: not sure either.
    let mixed = FakeHIDPPLink(sequence: [getUnified: [[long([0x11, 0xFF, 0x00, 0x0E, 0x00])],
                                                      [long([0x11, 0xFF, 0x00, 0x0E, 0x06])]]])
    var second = HIDPPBatteryReader(deviceIndex: 0xFF)
    #expect(await second.poll(over: mixed) == nil)
    #expect(mixed.sent == [getUnified, getUnified])
}

/// More than one getFeature reply inside the window of an ask (the first or the second): give
/// up, without sending the read.
@Test func readerGivesUpOnTwoRepliesInOneWindow() async {
    let first = FakeHIDPPLink([getUnified: [long([0x11, 0xFF, 0x00, 0x0E, 0x06]), long([0x11, 0xFF, 0x00, 0x0E, 0x06])]])
    var reader = HIDPPBatteryReader(deviceIndex: 0xFF)
    #expect(await reader.poll(over: first) == nil)
    #expect(reader.state == .gaveUp)
    #expect(first.sent == [getUnified])
    // A Bluetooth-style device number (0x00 for 0xFF) has the same header too.
    let second = FakeHIDPPLink(sequence: [getUnified: [[long([0x11, 0xFF, 0x00, 0x0E, 0x06])],
                                                       [long([0x11, 0xFF, 0x00, 0x0E, 0x06]),
                                                        long([0x11, 0x00, 0x00, 0x0E, 0x0D])]]])
    var again = HIDPPBatteryReader(deviceIndex: 0xFF)
    #expect(await again.poll(over: second) == nil)
    #expect(again.state == .gaveUp)
    #expect(second.sent == [getUnified, getUnified])
}

/// 0xFF is no feature index: give up at once, nothing more is sent.
@Test func readerGivesUpOnIndexFF() async {
    let link = FakeHIDPPLink([getUnified: [long([0x11, 0xFF, 0x00, 0x0E, 0xFF])]])
    var reader = HIDPPBatteryReader(deviceIndex: 0xFF)
    #expect(await reader.poll(over: link) == nil)
    #expect(reader.state == .gaveUp)
    #expect(await reader.poll(over: link) == nil)
    #expect(link.sent == [getUnified])
}

/// A device index Tecla never uses: nothing leaves.
@Test func readerSendsNothingTheGateRefuses() async {
    let link = FakeHIDPPLink()
    var reader = HIDPPBatteryReader(deviceIndex: 0x02)
    #expect(await reader.poll(over: link) == nil)
    #expect(reader.state == .gaveUp)
    #expect(link.sent.isEmpty)
}

// MARK: - The real pieces, by their source (nothing real is opened in tests)

private func systemSource(_ file: String) throws -> String {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/TeclaKit/System/\(file)")
    return try String(contentsOf: url, encoding: .utf8)
}

/// The registry reader and the feed open nothing; the HID++ link opens without exclusivity,
/// only sends output report 0x11, and checks the gate first.
@Test func realHIDPPPiecesStayReadOnlyAndShared() throws {
    let feed = try systemSource("RecognizedKeyboardsFeed.swift")
    for call in ["IOHIDDeviceOpen(", "IOHIDManagerOpen(", "IOHIDDeviceSetReport(", "IOHIDDeviceGetReport(",
                 "IORegistryEntrySetCFProperty"] {
        #expect(!feed.contains(call), "\(call) in RecognizedKeyboardsFeed")
    }
    let link = try systemSource("IOKitHIDPPLink.swift")
    #expect(!link.contains("kIOHIDOptionsTypeSeizeDevice"))
    #expect(!link.contains("IOHIDManagerOpen("))
    #expect(!link.contains("IOHIDDeviceGetReport("))
    #expect(!link.contains("kIOHIDReportTypeFeature"))
    #expect(link.components(separatedBy: "IOHIDDeviceSetReport(").count == 2)
    #expect(link.contains("IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(HIDPP.longReportID)"))
    let check = try #require(link.range(of: "try HIDPPSafetyGate.check(request.bytes"))
    let send = try #require(link.range(of: "IOHIDDeviceSetReport("))
    #expect(check.lowerBound < send.lowerBound)
}

@Test func reportInboxHandsOverInOrderAndTimesOut() async {
    let inbox = ReportInbox()
    inbox.put([0x11, 1])
    inbox.put([0x11, 2])
    #expect(await inbox.next(timeout: .seconds(1)) == [0x11, 1])
    #expect(await inbox.next(timeout: .seconds(1)) == [0x11, 2])
    #expect(await inbox.next(timeout: .milliseconds(10)) == nil)
    // A report that arrives while someone waits goes straight to them.
    async let waiting = inbox.next(timeout: .seconds(5))
    try? await Task.sleep(for: .milliseconds(20))
    inbox.put([0x11, 3])
    #expect(await waiting == [0x11, 3])
    // Finished: nothing more, at once.
    inbox.put([0x11, 4])
    inbox.finish()
    #expect(await inbox.next(timeout: .seconds(5)) == nil)
    inbox.put([0x11, 5])
    #expect(await inbox.next(timeout: .seconds(5)) == nil)
}
