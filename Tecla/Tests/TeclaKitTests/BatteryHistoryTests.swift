import Foundation
import Testing
@testable import TeclaKit

private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func temporaryHistoryURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("tecla-test-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("bateria.json")
}

private func sample(_ offset: TimeInterval, _ percent: Int, charging: Bool = false, full: Bool = false) -> BatterySample {
    BatterySample(date: start.addingTimeInterval(offset), percent: percent, charging: charging, full: full)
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
    let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
    #expect(json.count == 3)
    #expect(json.first?["percent"] as? Int == 88)
    #expect(json.last?["full"] as? Bool == true)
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
    #expect(BatteryHistory.defaultURL.path.hasSuffix("Library/Application Support/Tecla/bateria.json"))
}

@Test func sampleFromABatteryReading() {
    let status = BatteryStatus(percent: 100, isCharging: true, isFull: true)
    #expect(BatterySample(status, at: start) == BatterySample(date: start, percent: 100, charging: true, full: true))
}
