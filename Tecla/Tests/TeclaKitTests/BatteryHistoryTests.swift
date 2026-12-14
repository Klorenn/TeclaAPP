import Foundation
import Testing
@testable import TeclaKit

private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func temporaryHistoryURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("tecla-test-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("bateria.json")
}

private let f99Pro = "03 00 00 00 01 58"
private let f75 = "03 00 00 00 00 CD"

private func sample(_ offset: TimeInterval, _ percent: Int, charging: Bool = false, full: Bool = false,
                    keyboard: String = f99Pro) -> BatterySample {
    BatterySample(date: start.addingTimeInterval(offset), percent: percent, charging: charging, full: full, keyboard: keyboard)
}

@Test func historyKeepsOnlyChangesAndOneSampleEveryTenMinutes() {
    let url = temporaryHistoryURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var history = BatteryHistory(url: url)
    #expect(history.samples.isEmpty)
    let offered = [
        sample(0, 88),
        sample(300, 88),                                // same reading, 5 min later
        sample(599, 88),
        sample(600, 88),                                // 10 min since the last stored one
        sample(610, 87),                                // percent changed
        sample(620, 87, charging: true),                // charging changed
        sample(630, 100, charging: true),
        sample(640, 100, charging: true, full: true),   // full changed
        sample(650, 100, charging: true, full: true),
    ]
    var stored: [Bool] = []
    for s in offered { stored.append(history.append(s)) }
    #expect(stored == [true, false, false, true, true, true, true, true, false])
    #expect(history.samples.map(\.percent) == [88, 88, 87, 87, 100, 100])
    #expect(history.samples.last == sample(640, 100, charging: true, full: true))
}

@Test func historyDropsSamplesOlderThanThirtyDays() {
    let url = temporaryHistoryURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var history = BatteryHistory(url: url)
    let day: TimeInterval = 86_400
    history.append(sample(0, 90))
    history.append(sample(10 * day, 80))
    history.append(sample(30 * day, 60))                // the first one is exactly 30 days old: kept
    #expect(history.samples.map(\.percent) == [90, 80, 60])
    history.append(sample(30 * day + 1, 59))
    #expect(history.samples.map(\.percent) == [80, 60, 59])
    history.append(sample(45 * day, 50))
    #expect(history.samples.map(\.percent) == [60, 59, 50])
}

@Test func historyKeepsAtMostFiveThousandSamples() {
    #expect(BatteryHistory.maxSamples == 5000)
    #expect(BatteryHistory(url: temporaryHistoryURL()).maxSamples == 5000)
    // The same rule with a cap of 10, so the test does not write 5000 files.
    let url = temporaryHistoryURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var history = BatteryHistory(url: url, maxSamples: 10)
    // Alternating percent, one a second: every one is stored, all within 30 days.
    for i in 0..<13 { history.append(sample(Double(i), 50 + i % 2)) }
    #expect(history.samples.count == 10)
    #expect(history.samples.first?.date == start.addingTimeInterval(3))
    #expect(history.samples.last?.date == start.addingTimeInterval(12))
    #expect(BatteryHistory(url: url).samples.count == 10)
}

@Test func historyIsWrittenAndReadBack() throws {
    let url = temporaryHistoryURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var history = BatteryHistory(url: url)
    history.append(sample(0, 88))
    history.append(sample(60, 87, charging: true))
    history.append(sample(120, 100, charging: true, full: true))
    #expect(FileManager.default.fileExists(atPath: url.path))
    let reread = BatteryHistory(url: url)
    #expect(reread.samples == history.samples)
    // Plain JSON, readable without Tecla.
    let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let samples = try #require(json["samples"] as? [[String: Any]])
    #expect(samples.count == 3)
    #expect(samples.first?["percent"] as? Int == 88)
    #expect(samples.first?["keyboard"] as? String == f99Pro)
    #expect(samples.last?["full"] as? Bool == true)
}

@Test func historyStartsEmptyFromAMissingOrBrokenFile() throws {
    let url = temporaryHistoryURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    #expect(BatteryHistory(url: url).samples.isEmpty)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("no es json".utf8).write(to: url)
    var history = BatteryHistory(url: url)
    #expect(history.samples.isEmpty)
    history.append(sample(0, 42))
    #expect(BatteryHistory(url: url).samples == [sample(0, 42)])
}

@Test func historyLivesNextToTheBackups() {
    #expect(BatteryHistory.defaultURL.path == AppDirectories.data.appendingPathComponent("bateria.json").path)
    #expect(BackupStore.defaultRoot.path == AppDirectories.data.appendingPathComponent("Backups").path)
    #if canImport(Darwin)
    #expect(BatteryHistory.defaultURL.path.hasSuffix("Library/Application Support/Tecla/bateria.json"))
    #endif
}

@Test func sampleFromABatteryReading() {
    let status = BatteryStatus(percent: 100, isCharging: true, isFull: true)
    #expect(BatterySample(status, keyboard: f75, at: start)
            == BatterySample(date: start, percent: 100, charging: true, full: true, keyboard: f75))
}

/// The key of a keyboard: its identity bytes, or its model without one; nothing without either.
@Test func batteryKeyboardKey() {
    let identity = Identity(code: ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x00, 0xCD]), firmware: [])
    #expect(BatteryHistory.keyboardKey(identity: identity, model: .f75) == f75)
    #expect(BatteryHistory.keyboardKey(identity: nil, model: .f99Pro) == "f99Pro")
    #expect(BatteryHistory.keyboardKey(identity: nil, model: nil) == nil)
}

/// The old file (a list of samples with no keyboard) and any sample without one are dropped on
/// load: the readings of two keyboards were mixed in it.
@Test func historyDropsSamplesWithoutAKeyboard() throws {
    let url = temporaryHistoryURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let old = """
    [{"charging":true,"date":"2026-12-12T22:32:46Z","full":true,"percent":100},
     {"charging":true,"date":"2026-12-12T22:34:29Z","full":false,"percent":97}]
    """
    try Data(old.utf8).write(to: url)
    var history = BatteryHistory(url: url)
    #expect(history.samples.isEmpty && history.learnedRates.isEmpty)
    history.append(sample(0, 42))
    #expect(BatteryHistory(url: url).samples == [sample(0, 42)])

    let mixed = """
    {"learnedRates":{"f75":4.5},"samples":[
     {"charging":true,"date":"2026-12-12T22:32:46Z","full":true,"percent":100},
     {"charging":true,"date":"2026-12-12T22:34:29Z","full":false,"keyboard":"03 00 00 00 00 CD","percent":97}]}
    """
    try Data(mixed.utf8).write(to: url)
    let loaded = BatteryHistory(url: url)
    #expect(loaded.samples.map(\.percent) == [97] && loaded.samples.first?.keyboard == f75)
    #expect(loaded.learnedRates == ["f75": 4.5])
}

/// Two keyboards alternating: each keeps its own samples, repeat rule and estimate; the F75's
/// 97 % after the F99 Pro's 100 % is no drop.
@Test func twoKeyboardsDoNotMix() {
    let url = temporaryHistoryURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var history = BatteryHistory(url: url)
    let stored = [
        history.record(BatteryStatus(percent: 100, isCharging: true, isFull: true), keyboard: f99Pro, model: .f99Pro,
                       at: start, remeasured: true),
        history.record(BatteryStatus(percent: 97, isCharging: true), keyboard: f75, model: .f75,
                       at: start.addingTimeInterval(100), remeasured: true),
        // The same F99 Pro reading again, 3 min later: a repeat of its own last one, not stored.
        history.record(BatteryStatus(percent: 100, isCharging: true, isFull: true), keyboard: f99Pro, model: .f99Pro,
                       at: start.addingTimeInterval(180), remeasured: false),
    ]
    #expect(stored == [true, true, false])
    #expect(history.samples(for: f99Pro).map(\.percent) == [100])
    #expect(history.samples(for: f75).map(\.percent) == [97])
    #expect(history.estimate(for: f99Pro, model: .f99Pro, now: start.addingTimeInterval(200)) == .full)
    // F75 at 97 %, 4 min per %: full 12 min after its first sample.
    #expect(history.estimate(for: f75, model: .f75, now: start.addingTimeInterval(200))
            == .chargingUntil(start.addingTimeInterval(100 + 12 * 60)))
    #expect(history.estimate(for: "otro", model: nil, now: start) == nil)
    // Nothing was learned: neither was charging before.
    #expect(history.learnedRates.isEmpty)
}

/// `status` recorded every 10 min for `minutes` from `from` (as the cable read while charging
/// stores it), the first as a re-measure (the plug-in). Returns the time of the last one.
@discardableResult
private func charge(_ history: inout BatteryHistory, _ status: BatteryStatus, keyboard: String,
                    model: KeyboardModel, from: Date, minutes: Int) -> Date {
    var last = from
    for offset in stride(from: 0, through: minutes, by: 10) {
        last = from.addingTimeInterval(Double(offset) * 60)
        history.record(status, keyboard: keyboard, model: model, at: last, remeasured: offset == 0)
    }
    return last
}

/// A re-measure after a cable reconnect that rose from a charge in progress teaches the model's
/// rate: exact when it is not full yet, only an upper bound (kept with `min`) when it is.
@Test func learnedRateFromARemeasure() {
    let url = temporaryHistoryURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var history = BatteryHistory(url: url)
    let charging80 = BatteryStatus(percent: 80, isCharging: true)
    // Exact: F75 from 80 % to 95 % in 90 min → 6.0 min per %, over the nominal 4.0.
    charge(&history, charging80, keyboard: f75, model: .f75, from: start, minutes: 85)
    history.record(BatteryStatus(percent: 95, isCharging: true), keyboard: f75, model: .f75,
                   at: start.addingTimeInterval(90 * 60), remeasured: true)
    #expect(history.learnedRates == ["f75": 6.0])
    #expect(history.rate(for: .f75) == 6.0)

    // Bound: F99 Pro from 88 % to full in 60 min → at most 5.0, under the nominal 6.0.
    let day = start.addingTimeInterval(86_400)
    let charging88 = BatteryStatus(percent: 88, isCharging: true)
    let full = BatteryStatus(percent: 100, isCharging: false, isFull: true)
    charge(&history, charging88, keyboard: f99Pro, model: .f99Pro, from: day, minutes: 55)
    history.record(full, keyboard: f99Pro, model: .f99Pro, at: day.addingTimeInterval(60 * 60), remeasured: true)
    #expect(history.learnedRates["f99Pro"] == 5.0)
    // A later bound that is larger (10.0) does not raise it.
    let next = day.addingTimeInterval(86_400)
    history.record(BatteryStatus(percent: 88, isCharging: false), keyboard: f99Pro, model: .f99Pro, at: next, remeasured: false)
    let plugged = next.addingTimeInterval(60)
    charge(&history, charging88, keyboard: f99Pro, model: .f99Pro, from: plugged, minutes: 115)
    history.record(full, keyboard: f99Pro, model: .f99Pro, at: plugged.addingTimeInterval(120 * 60), remeasured: true)
    #expect(history.learnedRates["f99Pro"] == 5.0)
    // Kept with the history.
    #expect(BatteryHistory(url: url).learnedRates == ["f75": 6.0, "f99Pro": 5.0])

    // No lesson: the same percent, a reading that is no re-measure, a drop, or a reconnect long
    // after the last reading (the keyboard may not have been charging meanwhile).
    var other = BatteryHistory(url: temporaryHistoryURL())
    other.record(charging80, keyboard: f75, model: .f75, at: start, remeasured: true)
    other.record(charging80, keyboard: f75, model: .f75, at: start.addingTimeInterval(600), remeasured: true)
    other.record(BatteryStatus(percent: 90, isCharging: true), keyboard: f75, model: .f75,
                 at: start.addingTimeInterval(1200), remeasured: false)
    other.record(BatteryStatus(percent: 85, isCharging: true), keyboard: f75, model: .f75,
                 at: start.addingTimeInterval(1500), remeasured: true)
    other.record(BatteryStatus(percent: 99, isCharging: true), keyboard: f75, model: .f75,
                 at: start.addingTimeInterval(1500 + 2 * 3600), remeasured: true)
    #expect(other.learnedRates.isEmpty)
    // The bound with no rate learned yet starts from the nominal one: 10.0 is no better than 6.0.
    var bound = BatteryHistory(url: temporaryHistoryURL())
    charge(&bound, charging88, keyboard: f99Pro, model: .f99Pro, from: start, minutes: 115)
    bound.record(full, keyboard: f99Pro, model: .f99Pro, at: start.addingTimeInterval(120 * 60), remeasured: true)
    #expect(bound.learnedRates["f99Pro"] == 6.0)
}

/// The rate used: the learned one first, then the nominal one.
@Test func learnedRateWinsOverTheNominalOne() {
    var history = BatteryHistory(url: temporaryHistoryURL())
    #expect(history.rate(for: .f75) == 4.0 && history.rate(for: .h108) == nil)
    charge(&history, BatteryStatus(percent: 50, isCharging: true), keyboard: f75, model: .f75, from: start, minutes: 25)
    history.record(BatteryStatus(percent: 60, isCharging: true), keyboard: f75, model: .f75,
                   at: start.addingTimeInterval(30 * 60), remeasured: true)
    #expect(history.rate(for: .f75) == 3.0)
    // A frozen percent counts down from the plug-in.
    var frozen = BatteryHistory(url: temporaryHistoryURL())
    frozen.record(BatteryStatus(percent: 50, isCharging: true), keyboard: f75, model: .f75, at: start, remeasured: true)
    #expect(frozen.estimate(for: f75, model: .f75, now: start) == .chargingUntil(start.addingTimeInterval(200 * 60)))
}

/// Round 2, IMPORTANT 1: an F75 charged at 70 % for 2 h, then plugged in again at 67 % 30 h
/// later. The countdown starts from the new plug-in (not «ya debería estar lleno»), and a
/// replug 20 min later at 74 % learns a sensible rate, not 485 min per %.
@Test func anOldChargeDoesNotCarryIntoANewPlugIn() throws {
    var history = BatteryHistory(url: temporaryHistoryURL())
    charge(&history, BatteryStatus(percent: 70, isCharging: true), keyboard: f75, model: .f75, from: start, minutes: 120)
    let plug = start.addingTimeInterval(2 * 3600 + 30 * 3600)
    let charging67 = BatteryStatus(percent: 67, isCharging: true)
    history.record(charging67, keyboard: f75, model: .f75, at: plug, remeasured: true)
    let estimate = history.estimate(for: f75, model: .f75, now: plug)
    #expect(estimate == .chargingUntil(plug.addingTimeInterval(4 * 33 * 60)))
    #expect(StatusFormatter.batteryLine(charging67, estimate: estimate, now: plug)
            == "Cargando · lleno en unos 2 h 12 min (aprox.)")
    history.record(charging67, keyboard: f75, model: .f75, at: plug.addingTimeInterval(10 * 60), remeasured: false)
    history.record(BatteryStatus(percent: 74, isCharging: true), keyboard: f75, model: .f75,
                   at: plug.addingTimeInterval(20 * 60), remeasured: true)
    let learned = try #require(history.learnedRates["f75"])
    #expect(abs(learned - 20.0 / 7) < 0.0001)
}

/// Round 2, MINOR 4: a rate is learned only from at least 15 min and a rise of at least 3 %, and
/// it stays within 0.5× and 3× of the model's nominal rate (1 to 30 min per % without one).
@Test func learnedRateNeedsTimeAndARiseAndStaysPlausible() {
    // 2 min after the plug-in, +3 %: ignored.
    var short = BatteryHistory(url: temporaryHistoryURL())
    short.record(BatteryStatus(percent: 80, isCharging: true), keyboard: f75, model: .f75, at: start, remeasured: true)
    short.record(BatteryStatus(percent: 83, isCharging: true), keyboard: f75, model: .f75,
                 at: start.addingTimeInterval(2 * 60), remeasured: true)
    #expect(short.learnedRates.isEmpty)
    // 30 min, +2 %: too small a rise to tell.
    var small = BatteryHistory(url: temporaryHistoryURL())
    charge(&small, BatteryStatus(percent: 80, isCharging: true), keyboard: f75, model: .f75, from: start, minutes: 20)
    small.record(BatteryStatus(percent: 82, isCharging: true), keyboard: f75, model: .f75,
                 at: start.addingTimeInterval(30 * 60), remeasured: true)
    #expect(small.learnedRates.isEmpty)
    // Slow outlier: F75 +3 % in 60 min would be 20 min per %; kept at 12 (3 × 4.0).
    var slow = BatteryHistory(url: temporaryHistoryURL())
    charge(&slow, BatteryStatus(percent: 80, isCharging: true), keyboard: f75, model: .f75, from: start, minutes: 50)
    slow.record(BatteryStatus(percent: 83, isCharging: true), keyboard: f75, model: .f75,
                at: start.addingTimeInterval(60 * 60), remeasured: true)
    #expect(slow.learnedRates["f75"] == 12.0)
    // Fast outlier: F99 Pro +30 % in 15 min would be 0.5; kept at 3.0 (0.5 × 6.0).
    var fast = BatteryHistory(url: temporaryHistoryURL())
    charge(&fast, BatteryStatus(percent: 50, isCharging: true), keyboard: f99Pro, model: .f99Pro, from: start, minutes: 10)
    fast.record(BatteryStatus(percent: 80, isCharging: true), keyboard: f99Pro, model: .f99Pro,
                at: start.addingTimeInterval(15 * 60), remeasured: true)
    #expect(fast.learnedRates["f99Pro"] == 3.0)
    // No nominal rate (AULA H108): within 1 and 30 min per %.
    let h108 = "03 00 00 00 03 7C"
    var unlisted = BatteryHistory(url: temporaryHistoryURL())
    charge(&unlisted, BatteryStatus(percent: 50, isCharging: true), keyboard: h108, model: .h108, from: start, minutes: 110)
    unlisted.record(BatteryStatus(percent: 53, isCharging: true), keyboard: h108, model: .h108,
                    at: start.addingTimeInterval(120 * 60), remeasured: true)
    #expect(unlisted.learnedRates["h108"] == 30.0)
    var quick = BatteryHistory(url: temporaryHistoryURL())
    charge(&quick, BatteryStatus(percent: 20, isCharging: true), keyboard: h108, model: .h108, from: start, minutes: 10)
    quick.record(BatteryStatus(percent: 60, isCharging: true), keyboard: h108, model: .h108,
                 at: start.addingTimeInterval(15 * 60), remeasured: true)
    #expect(quick.learnedRates["h108"] == 1.0)
}

/// Tecla 1.0 stored the keyboard's «connected / not connected» notices as readings of 1 % and 0 %.
/// A history that has them is cleaned when it is read; a battery that really runs out stays.
@Test func historyDropsConnectionNoticesMistakenForBattery() {
    let url = temporaryHistoryURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var written = BatteryHistory(url: url)
    let stored: [(TimeInterval, Int)] = [
        (0, 100), (220, 0), (285, 1), (292, 100), (366, 0), (385, 1), (480, 0), (489, 1), (540, 97), (835, 95),
    ]
    for (offset, percent) in stored { written.append(sample(offset, percent)) }
    // Another keyboard whose battery really runs out, one percent at a time.
    for (index, percent) in [3, 2, 1, 0].enumerated() {
        written.append(sample(Double(index) * 3600, percent, keyboard: f75))
    }
    // And one whose only readings are low: nothing says they are wrong.
    written.append(sample(0, 1, keyboard: "otro"))

    let read = BatteryHistory(url: url)
    #expect(read.samples(for: f99Pro).map(\.percent) == [100, 100, 97, 95])
    #expect(read.samples(for: f75).map(\.percent) == [3, 2, 1, 0])
    #expect(read.samples(for: "otro").map(\.percent) == [1])
}

/// A low reading while charging, or far in time from any higher one, is not a connection notice.
@Test func historyKeepsLowReadingsThatAreNotConnectionNotices() {
    let url = temporaryHistoryURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var written = BatteryHistory(url: url)
    written.append(sample(0, 50))
    written.append(sample(2 * 3600, 1))                  // two hours after the 50 %
    written.append(sample(2 * 3600 + 60, 1, charging: true))
    written.append(sample(5 * 3600, 60, charging: true))
    #expect(BatteryHistory(url: url).samples(for: f99Pro).map(\.percent) == [50, 1, 1, 60])
}
