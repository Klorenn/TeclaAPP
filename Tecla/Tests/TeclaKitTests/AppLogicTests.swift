import Foundation
import Testing
@testable import TeclaKit

@Test func backupIsDueWhenNeverDoneOrOlderThan24h() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(BackupSchedule.isDue(latest: nil, now: now))
    #expect(BackupSchedule.isDue(latest: now.addingTimeInterval(-86_400), now: now))
    #expect(BackupSchedule.isDue(latest: now.addingTimeInterval(-90_000), now: now))
    #expect(!BackupSchedule.isDue(latest: now.addingTimeInterval(-86_399), now: now))
    #expect(!BackupSchedule.isDue(latest: now.addingTimeInterval(60), now: now))
}

@Test func asleepRetryOnlyOnFrameOrAfterTenMinutes() {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(AsleepRetry.shouldRetry(frameSeen: true, lastAttempt: t0, now: t0.addingTimeInterval(5)))
    #expect(!AsleepRetry.shouldRetry(frameSeen: true, lastAttempt: t0, now: t0.addingTimeInterval(1)))
    #expect(!AsleepRetry.shouldRetry(frameSeen: false, lastAttempt: t0, now: t0.addingTimeInterval(599)))
    #expect(AsleepRetry.shouldRetry(frameSeen: false, lastAttempt: t0, now: t0.addingTimeInterval(600)))
    #expect(!AsleepRetry.shouldRetry(frameSeen: false, lastAttempt: t0, now: t0.addingTimeInterval(-5)))
}

@Test func diagnosticsLineFormat() {
    let frame: [UInt8] = [0x13, 0x05, 0x0A, 0x00]
    #expect(DiagnosticsLog.line(for: .sent(frame)) == "→ 13 05 0A 00")
    #expect(DiagnosticsLog.line(for: .frame(frame)) == "← 13 05 0A 00")
    #expect(DiagnosticsLog.line(for: .battery(.init(percent: 5, isCharging: false))) == nil)
    #expect(DiagnosticsLog.cableBatteryLine([0x58, 0x10]) == "← 87 58 10")
}

@Test func diagnosticsKeepsLast50() {
    var log = DiagnosticsLog()
    for i in 0..<60 { log.append(.frame([0x13, UInt8(i)])) }
    #expect(log.lines.count == 50)
    #expect(log.lines.first == "← 13 0A")
    #expect(log.lines.last == "← 13 3B")
    log.append(.battery(.init(percent: 5, isCharging: false)))
    #expect(log.lines.count == 50)
}

@Test func probeOnlyWhenNoResponseAndNoFrame() {
    #expect(KeyboardProbe.shouldProbe(pollNoResponse: true, frameSinceLastPoll: false))
    #expect(!KeyboardProbe.shouldProbe(pollNoResponse: true, frameSinceLastPoll: true))
    #expect(!KeyboardProbe.shouldProbe(pollNoResponse: false, frameSinceLastPoll: false))
    #expect(!KeyboardProbe.shouldProbe(pollNoResponse: false, frameSinceLastPoll: true))
    #expect(KeyboardProbe.isAsleep(probeNoResponse: true))
    #expect(!KeyboardProbe.isAsleep(probeNoResponse: false))
}

@Test func appErrorTexts() {
    #expect(ErrorText.message(for: AppError.notIdentified) == "Todavía no se ha identificado el teclado.")
    #expect(ErrorText.message(for: AppError.unknownModel) == "Modelo desconocido: no se hacen copias.")
}
