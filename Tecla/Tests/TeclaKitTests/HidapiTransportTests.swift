import Foundation
import Synchronization
import Testing
@testable import TeclaKit

// MARK: - Cable

@Test func hidapiCableSendsTheWholeFrameAfterTheGate() async throws {
    let handle = FakeHidHandle()
    let cable = HidapiCableTransport(handle: handle)
    let identity = CableRequest.identity.bytes
    try await cable.setFeature(identity)
    #expect(handle.features == [identity])
    #expect(handle.features.first?.count == 520 && handle.features.first?.first == 0x06)
}

@Test func hidapiCableFrameTheGateRefusesNeverReachesTheBackend() async {
    let handle = FakeHidHandle()
    let cable = HidapiCableTransport(handle: handle)
    var unknown = CableRequest.identity.bytes
    unknown[1] = 0x88
    await #expect(throws: CableError.blocked(.cableCommandNotAllowed(command: 0x88))) {
        try await cable.setFeature(unknown)
    }
    await #expect(throws: CableError.blocked(.malformedFrame)) {
        try await cable.setFeature(CableRequest.identity.bytes + [0])
    }
    await #expect(throws: CableError.blocked(.malformedFrame)) {
        try await cable.setFeature(Array(CableRequest.identity.bytes.prefix(20)))
    }
    #expect(handle.features.isEmpty)
}

@Test func hidapiCableRepliesComeBackWithTheReportIDFirst() async throws {
    let handle = FakeHidHandle()
    let cable = HidapiCableTransport(handle: handle)
    let withID = [0x06, 0x82] + [UInt8](repeating: 0x11, count: 518)
    let withoutID = [0x82] + [UInt8](repeating: 0x11, count: 518)
    handle.state.withLock {
        $0.featureReplies = [withID, withoutID, [0x06], [0x82], [], withID + [0]]
    }
    #expect(try await cable.getFeature() == withID)
    #expect(try await cable.getFeature() == withID)          // 519 bytes, no ID: 0x06 put in front
    #expect(try await cable.getFeature() == [0x06])          // one byte, the ID
    #expect(try await cable.getFeature() == [0x06, 0x82])    // one byte, no ID
    #expect(try await cable.getFeature() == [])              // empty: `CableReply` reports it
    #expect(try await cable.getFeature() == [])              // longer than 520: dropped
    let calls = handle.state.withLock { $0.getFeatureCalls }
    #expect(calls.count == 6 && calls.allSatisfy { $0.reportID == 0x06 && $0.length == 520 })
}

@Test func hidapiCableErrorsPassThroughAndCloseIsOnce() async throws {
    let handle = FakeHidHandle()
    let cable = HidapiCableTransport(handle: handle)
    handle.state.withLock { $0.featureError = .hidIOFailed }
    await #expect(throws: IOKitError.hidIOFailed) { try await cable.getFeature() }
    await #expect(throws: IOKitError.hidIOFailed) { try await cable.setFeature(CableRequest.identity.bytes) }
    cable.close()
    cable.close()
    await #expect(throws: IOKitError.notOpen) { try await cable.getFeature() }
    await #expect(throws: IOKitError.notOpen) { try await cable.setFeature(CableRequest.identity.bytes) }
    #expect(handle.closeCount == 1)
    #expect(handle.violations.isEmpty)
}

@Test func hidapiCableClosesOnlyAfterTheCallInProgress() async throws {
    let handle = FakeHidHandle()
    let cable = HidapiCableTransport(handle: handle)
    handle.state.withLock { $0.sendFeatureDelay = .milliseconds(200) }
    let call = Task { try await cable.setFeature(CableRequest.identity.bytes) }
    try await hidWaitUntil { handle.features.count == 1 }
    cable.close()
    try await call.value
    try await hidWaitUntil { handle.closeCount == 1 }
    #expect(handle.violations.isEmpty)
}

// MARK: - Receiver

private let receiverFrame = frame([0x13, 0x0A, 0x01, 0x00, 0x03, 0x00, 0x57, 0x00], sum: 0x78)

@Test func hidapiReceiverSendsOnlyTwentyByteReports() async throws {
    let handle = FakeHidHandle()
    let receiver = HidapiReceiverTransport.open(handle: handle)
    defer { receiver.close() }
    try await receiver.send(receiverFrame)
    await #expect(throws: IOKitError.badArgument) { try await receiver.send(receiverFrame + [0]) }
    await #expect(throws: IOKitError.badArgument) { try await receiver.send(Array(receiverFrame.dropFirst())) }
    var other = receiverFrame
    other[0] = 0x11
    await #expect(throws: IOKitError.badArgument) { try await receiver.send(other) }
    #expect(handle.writes == [receiverFrame])
}

@Test func hidapiReceiverYieldsOnly0x13Reports() async throws {
    let handle = FakeHidHandle()
    var keystroke = receiverFrame
    keystroke[0] = 0x04
    let padded = receiverFrame + [UInt8](repeating: 0, count: 44)  // Windows: padded to the longest input report
    handle.script([
        .report([0x01, 0x00, 0x04, 0, 0, 0, 0, 0]),   // keystroke, report 1
        .report(keystroke),                           // 20 bytes, another report ID
        .report(Array(receiverFrame.dropLast())),     // 19 bytes with the ID first: short, dropped
        .report(receiverFrame),
        .report(padded),
        .report([]),
    ])
    let receiver = HidapiReceiverTransport.open(handle: handle)
    let received = Mutex<[[UInt8]]>([])
    let consumer = Task {
        for await report in receiver.inputReports { received.withLock { $0.append(report) } }
    }
    try await hidWaitUntil { received.withLock { $0.count } == 2 && handle.state.withLock { $0.reads.isEmpty } }
    try await Task.sleep(for: .milliseconds(50))
    #expect(received.withLock { $0 } == [receiverFrame, receiverFrame])
    #expect(handle.closeCount == 0)
    consumer.cancel()
    try await hidWaitUntil { handle.closeCount == 1 }  // the consumer stopped: closed
    #expect(handle.violations.isEmpty)
}

@Test func hidapiReceiverUnplugDuringABlockedReadEndsTheStream() async throws {
    let handle = FakeHidHandle()
    handle.script([.report(receiverFrame), .fail(after: .milliseconds(150))])
    let receiver = HidapiReceiverTransport.open(handle: handle)
    var received: [[UInt8]] = []
    for await report in receiver.inputReports { received.append(report) }
    #expect(received == [receiverFrame])
    try await hidWaitUntil { handle.closeCount == 1 }
    await #expect(throws: IOKitError.notOpen) { try await receiver.send(receiverFrame) }
    receiver.close()
    try await Task.sleep(for: .milliseconds(50))
    #expect(handle.closeCount == 1)
    #expect(handle.violations.isEmpty)
    #expect(handle.writes.isEmpty)
}

@Test func hidapiReceiverCloseStopsTheReaderBeforeClosing() async throws {
    let handle = FakeHidHandle()
    let receiver = HidapiReceiverTransport.open(handle: handle)
    try await hidWaitUntil { handle.state.withLock { $0.readCalls } > 0 }  // a read is waiting
    receiver.close()
    receiver.close()
    var count = 0
    for await _ in receiver.inputReports { count += 1 }
    #expect(count == 0)
    try await hidWaitUntil { handle.closeCount == 1 }
    await #expect(throws: IOKitError.notOpen) { try await receiver.send(receiverFrame) }
    try await Task.sleep(for: .milliseconds(150))
    #expect(handle.closeCount == 1)
    #expect(handle.violations.isEmpty)
}

@Test func hidapiReceiverWritesWhileReading() async throws {
    let handle = FakeHidHandle()
    let receiver = HidapiReceiverTransport.open(handle: handle)
    try await hidWaitUntil { handle.state.withLock { $0.activeReads } == 1 }
    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<8 { group.addTask { try await receiver.send(receiverFrame) } }
        try await group.waitForAll()
    }
    #expect(handle.writes.count == 8)
    receiver.close()
    try await hidWaitUntil { handle.closeCount == 1 }
    #expect(handle.violations.isEmpty)  // writes alongside the read, never two writes at once
}
