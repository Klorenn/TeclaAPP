import Foundation
import Testing
@testable import TeclaKit

private func header(_ bytes: [UInt8]) -> [UInt8] { Array(bytes.prefix(8)) }
private func allZero(_ bytes: [UInt8], _ range: Range<Int>) -> Bool { bytes[range].allSatisfy { $0 == 0 } }

/// PCH §4.1, §10 (battery), §5.1, §7.9.2 and §8.1, CPT §2.4: the six reads, 520 bytes with the
/// ID, zeros after the header.
@Test func cableReadRequestsAreExact() {
    let cases: [(CableRequest, [UInt8], UInt8)] = [
        (.identity, [0x06, 0x82, 0x01, 0x00, 0x01, 0x00, 0x06, 0x00], 0x82),
        (.battery, [0x06, 0x87, 0x00, 0x00, 0x01, 0x00, 0x02, 0x00], 0x87),
        (.readLighting, [0x06, 0x84, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00], 0x84),
        (.readPalette, [0x06, 0x8A, 0x00, 0x00, 0x01, 0x00, 0xE3, 0x01], 0x8A),
        // 378 per-key bytes (0x017A) and the 504-byte keymap of layer 0 (0x01F8).
        (.readPerKey, [0x06, 0x86, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01], 0x86),
        (.readKeymap, [0x06, 0x83, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01], 0x83),
    ]
    for (request, head, command) in cases {
        let bytes = request.bytes
        #expect(bytes.count == 520)
        #expect(header(bytes) == head)
        #expect(allZero(bytes, 8..<520))
        #expect(request.command == command)
    }
}

/// PCH §6.4: header, the 128-byte block at 8…135, zeros after.
@Test func cableWriteLightingFrame() {
    let block = (0..<128).map { UInt8(255 - $0) }
    let bytes = CableRequest.writeLighting(block).bytes
    #expect(bytes.count == 520)
    #expect(header(bytes) == [0x06, 0x04, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00])
    #expect(Array(bytes[8..<136]) == block)
    #expect(allZero(bytes, 136..<520))
    #expect(CableRequest.writeLighting(block).command == 0x04)
}

/// PCH §7.9.3: total 0, len 0x0200, palette at 8…490, `5A A5` at 514–515 of the frame with the ID.
@Test func cableWritePaletteFrame() {
    let palette = (0..<483).map { UInt8(truncatingIfNeeded: $0 * 7 + 1) }
    let bytes = CableRequest.writePalette(palette).bytes
    #expect(bytes.count == 520)
    #expect(header(bytes) == [0x06, 0x0A, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02])
    #expect(Array(bytes[8...490]) == palette)
    #expect(allZero(bytes, 491..<514))
    #expect(bytes[514] == 0x5A)
    #expect(bytes[515] == 0xA5)
    #expect(allZero(bytes, 516..<520))
    #expect(CableRequest.writePalette(palette).command == 0x0A)
}

/// PCH §8.2, CPT §1.4: header `06 00 00 01 00 7A 01`, the 378 bytes at 8…385, zeros after (no
/// `5A A5`). The command byte is 0x06, like the report ID.
@Test func cableWritePerKeyFrame() {
    let colors = (0..<378).map { UInt8(truncatingIfNeeded: $0 * 11 + 3) }
    let bytes = CableRequest.writePerKey(colors).bytes
    #expect(bytes.count == 520)
    #expect(header(bytes) == [0x06, 0x06, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01])
    #expect(Array(bytes[8...385]) == colors)
    #expect(allZero(bytes, 386..<520))
    #expect(CableRequest.writePerKey(colors).command == 0x06)
}

/// A payload of the wrong length (a 490-byte receiver palette, a short block) never becomes a
/// sendable frame: it is all zeros, which the gate refuses as malformed.
@Test func wrongPayloadLengthIsNeverSendable() {
    let receiverPalette = [UInt8](repeating: 0xFF, count: 490)
    for request in [CableRequest.writePalette(receiverPalette), .writePalette([]), .writePalette(Array(receiverPalette.prefix(482))),
                    .writeLighting([UInt8](repeating: 1, count: 127)), .writeLighting([UInt8](repeating: 1, count: 129)),
                    .writePerKey([]), .writePerKey([UInt8](repeating: 1, count: 377)),
                    .writePerKey([UInt8](repeating: 1, count: 379)), .writePerKey([UInt8](repeating: 1, count: 512))] {
        #expect(!request.hasValidPayload)
        #expect(request.bytes == [UInt8](repeating: 0, count: 520))
        #expect(throws: CableSafetyError.malformedFrame) {
            try CableSafetyGate.check(request.bytes, identity: ModelCode(bytes: [3, 0, 0, 0, 1, 0x58]))
        }
    }
    #expect(CableRequest.writePalette([UInt8](repeating: 0, count: 483)).hasValidPayload)
    #expect(CableRequest.writeLighting([UInt8](repeating: 0, count: 128)).hasValidPayload)
    #expect(CableRequest.writePerKey([UInt8](repeating: 0, count: 378)).hasValidPayload)
    #expect(CableRequest.identity.hasValidPayload)
}

@Test func cableReplyData() throws {
    var short = [UInt8](repeating: 0, count: 14)
    short[0] = 0x06
    short[1] = 0x82
    short.replaceSubrange(8..<14, with: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])
    #expect(try CableReply.data(short, for: .identity, length: 6) == [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])
    let long = short + [UInt8](repeating: 0xEE, count: 506)  // 520 bytes, as IOKit may return
    #expect(try CableReply.data(long, for: .identity, length: 6) == [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])

    var wrongCommand = short
    wrongCommand[1] = 0x84
    var wrongID = short
    wrongID[0] = 0x05
    for bad in [wrongCommand, wrongID, Array(short.prefix(13)), [], [0x06]] {
        #expect(throws: CableError.unexpectedReply(command: 0x82)) { try CableReply.data(bad, for: .identity, length: 6) }
    }
}

/// PCH §10: battery data `[level, flags]`, charging = 0x10, full = 0x01; above 100 is not a level.
@Test func cableBatteryParsing() {
    #expect(BatteryStatus.fromCable([88, 0x10]) == BatteryStatus(percent: 88, isCharging: true))
    #expect(BatteryStatus.fromCable([100, 0x11]) == BatteryStatus(percent: 100, isCharging: true, isFull: true))
    #expect(BatteryStatus.fromCable([42, 0x00]) == BatteryStatus(percent: 42, isCharging: false))
    #expect(BatteryStatus.fromCable([100, 0x01]) == BatteryStatus(percent: 100, isCharging: false, isFull: true))
    #expect(BatteryStatus.fromCable([101, 0x10]) == nil)
    #expect(BatteryStatus.fromCable([0xFF, 0x00]) == nil)
    #expect(BatteryStatus.fromCable([50]) == nil)
}

@Test func cableIdentityParsing() {
    let identity = Identity.fromCable([0x03, 0x00, 0x00, 0x00, 0x01, 0x58])
    #expect(identity == Identity(code: ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58]), firmware: []))
    #expect(identity.flatMap { ModelCatalog.model(for: $0.code) } == .f99Pro)
    #expect(Identity.fromCable([0x03, 0x00]) == nil)
}

/// IOKit returns numbered feature reports with the ID first; if the ID is missing it is put back.
@Test func featureReplyGetsReportIDFirst() {
    func normalized(_ bytes: [UInt8]) -> [UInt8]? { bytes.withUnsafeBufferPointer { FeatureReport.normalized($0) } }
    let withID: [UInt8] = [0x06, 0x84, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00, 0x11]
    #expect(normalized(withID) == withID)
    #expect(normalized(Array(withID.dropFirst())) == withID)
    #expect(normalized([]) == nil)
    let full = [UInt8](repeating: 0x06, count: 520)
    #expect(normalized(full) == full)
    #expect(normalized([UInt8](repeating: 0x84, count: 521)) == nil)  // longer than the report
}

/// The 3 s limit on a blocking IOKit call: the caller gets `.noResponse` and the call is left behind.
@Test func blockingCallTimesOut() async throws {
    let queue = DispatchQueue(label: "test.blocking")
    // The timeout must return while the work is still blocked. The five-second
    // fallback releases the queue even if the timeout mechanism breaks.
    let release = DispatchSemaphore(value: 0)
    await #expect(throws: CableError.noResponse) {
        try await BlockingCall.run(on: queue, timeout: .milliseconds(100)) {
            if release.wait(timeout: .now() + 5) == .timedOut { Issue.record("timeout did not release caller") }
            return 1
        }
    }
    release.signal()
    await withCheckedContinuation { done in queue.async { done.resume() } }
    let value = try await BlockingCall.run(on: DispatchQueue(label: "test.blocking.2"), timeout: .seconds(2)) { 7 }
    #expect(value == 7)
    await #expect(throws: CableError.disconnected) {
        try await BlockingCall.run(on: DispatchQueue(label: "test.blocking.3"), timeout: .seconds(2)) { () throws -> Int in
            throw CableError.disconnected
        }
    }
}
