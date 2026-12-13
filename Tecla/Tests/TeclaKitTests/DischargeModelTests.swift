import Foundation
import Testing
@testable import TeclaKit

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let minute: TimeInterval = 60
private let hour: TimeInterval = 3600

private let off = LightingSummary(effect: 0, effectName: "Apagado", brightness: 0, speed: 0)
private func effect(_ number: Int, brightness: Int) -> LightingSummary {
    LightingSummary(effect: number, effectName: LightingSummary.name(for: number), brightness: brightness, speed: 2)
}
private let custom = LightingSummary(effect: 277, effectName: "Personalizado", brightness: 0, speed: 0)

private func sample(_ offset: TimeInterval, _ percent: Int, charging: Bool = false, full: Bool = false) -> BatterySample {
    BatterySample(date: start.addingTimeInterval(offset), percent: percent, charging: charging, full: full, keyboard: "k")
}

private func temporaryHistoryURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("tecla-test-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("bateria.json")
}

/// The nominal time left of `model` at `percent`, not charging, with no measured slope.
private func nominal(_ model: KeyboardModel?, _ percent: Int, lighting: LightingSummary?,
                     litKeys: Int? = nil) -> BatteryEstimate? {
    let url = temporaryHistoryURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var history = BatteryHistory(url: url)
    history.append(sample(0, percent))
    return history.estimate(for: "k", model: model, now: start, lighting: lighting, litKeys: litKeys)
}

private func approxHours(_ estimate: BatteryEstimate?) -> Double? {
    if case .timeLeftApprox(let t)? = estimate { t / hour } else { nil }
}

@Test func batteryLifeTable() {
    #expect(DischargeModel.fullChargeHours(.f75) == .init(lightsOn: 17.5, lightsOff: 266.5))
    #expect(DischargeModel.fullChargeHours(.f99) == .init(lightsOn: 53, lightsOff: 400))
    #expect(DischargeModel.fullChargeHours(.f99Pro) == .init(lightsOn: 53, lightsOff: 400))
    // The rest, and an unknown model: the F75's figures, a generic conservative assumption.
    for model: KeyboardModel? in [.f87, .f87Pro, .h108, nil] {
        #expect(DischargeModel.fullChargeHours(model) == .init(lightsOn: 17.5, lightsOff: 266.5))
    }
}

@Test func lightingFraction() {
    #expect(DischargeModel.lightingFraction(off, litKeys: nil) == 0)
    #expect(DischargeModel.lightingFraction(effect(1, brightness: 0), litKeys: nil) == 0)
    #expect(DischargeModel.lightingFraction(effect(1, brightness: 9), litKeys: nil) == 1)
    #expect(abs(DischargeModel.lightingFraction(effect(2, brightness: 3), litKeys: nil) - 3.0 / 9) < 1e-9)
    #expect(abs(DischargeModel.lightingFraction(custom, litKeys: 12) - 12.0 / 126) < 1e-9)
    #expect(DischargeModel.lightingFraction(custom, litKeys: nil) == 0.5)
    #expect(DischargeModel.lightingFraction(nil, litKeys: nil) == 1)
}

@Test func hoursInterpolateTheCurrentDraw() {
    let life = DischargeModel.fullChargeHours(.f99Pro)
    #expect(life.hours(lightingFraction: 0) == 400)
    #expect(abs(life.hours(lightingFraction: 1) - 53) < 1e-9)
    let half = 1 / (1.0 / 400 + 0.5 * (1.0 / 53 - 1.0 / 400))
    #expect(abs(life.hours(lightingFraction: 0.5) - half) < 1e-9)
}

@Test func f99ProAtFullWithLightsOffHas400Hours() throws {
    #expect(try #require(approxHours(nominal(.f99Pro, 100, lighting: off))) == 400)
}

@Test func f99ProAtFullWithBrightnessNineHas53Hours() throws {
    #expect(abs(try #require(approxHours(nominal(.f99Pro, 100, lighting: effect(1, brightness: 9)))) - 53) < 1e-9)
}

@Test func f75AtHalfWithBrightnessNineHasEightHoursAndThreeQuarters() throws {
    #expect(abs(try #require(approxHours(nominal(.f75, 50, lighting: effect(1, brightness: 9)))) - 8.75) < 1e-9)
}

@Test func customModeUsesTheLitKeys() throws {
    let life = DischargeModel.fullChargeHours(.f99Pro)
    let twelve = try #require(approxHours(nominal(.f99Pro, 100, lighting: custom, litKeys: 12)))
    #expect(abs(twelve - life.hours(lightingFraction: 12.0 / 126)) < 1e-9)
    let unknown = try #require(approxHours(nominal(.f99Pro, 100, lighting: custom)))
    #expect(abs(unknown - life.hours(lightingFraction: 0.5)) < 1e-9)
}

@Test func unknownLightingUsesTheLightsOnFigure() throws {
    #expect(abs(try #require(approxHours(nominal(.f99Pro, 100, lighting: nil))) - 53) < 1e-9)
}

@Test func aModelWithoutAnEntryUsesTheGenericF75Figures() throws {
    #expect(abs(try #require(approxHours(nominal(.f87Pro, 100, lighting: nil))) - 17.5) < 1e-9)
    #expect(try #require(approxHours(nominal(nil, 100, lighting: off))) == 266.5)
}

@Test func atZeroPercentTheNominalTimeLeftIsZero() {
    #expect(nominal(.f99Pro, 0, lighting: off) == .timeLeftApprox(0))
}

@Test func aMeasuredSlopeWinsOverTheNominalTimeLeft() {
    // 100 % to 92 % in 8 h: 1 % every hour, 92 h left.
    let drain = (0...8).map { i in sample(Double(i) * hour, 100 - i) }
    let estimate = ChargeEstimator.estimate(drain, now: drain.last!.date, hoursOnFullCharge: 400)
    guard case .timeLeft(let t)? = estimate else {
        Issue.record("expected a measured time left, got \(String(describing: estimate))"); return
    }
    #expect(abs(t - 92 * hour) < 1)
    // Too little drop yet: the nominal one.
    let short = (0...4).map { i in sample(Double(i) * hour, 100 - i) }
    #expect(ChargeEstimator.estimate(short, now: short.last!.date, hoursOnFullCharge: 400) == .timeLeftApprox(384 * hour))
}

/// The readings of a real F99 Pro on the receiver, just charged: 100 % for an hour, then 97 and
/// 95 within minutes (the voltage settling). That is not the consumption: the nominal time stays.
@Test func theHourAfterAChargeIsNotAMeasuredSlope() {
    let readings: [(Double, Int)] = [(0, 100), (5, 100), (15, 100), (20, 100), (40, 100), (50, 100), (55, 100),
                                     (60, 97), (65, 95)]
    let samples = readings.map { sample($0.0 * minute, $0.1) }
    #expect(ChargeEstimator.estimate(samples, now: samples.last!.date, hoursOnFullCharge: 93.6)
            == .timeLeftApprox(93.6 * hour * 0.95))
}

@Test func chargingGetsNoNominalTimeLeft() {
    let charging = [sample(0, 50, charging: true)]
    #expect(ChargeEstimator.estimate(charging, now: start, minutesPerPercent: 6.0, hoursOnFullCharge: 400)
            == .chargingUntil(start.addingTimeInterval(300 * minute)))
    #expect(ChargeEstimator.estimate(charging, now: start, hoursOnFullCharge: 400) == nil)
    #expect(ChargeEstimator.estimate([sample(0, 100, full: true)], now: start, hoursOnFullCharge: 400) == .full)
    // Through the history too: the F99 Pro's charge countdown, unchanged.
    let url = temporaryHistoryURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var history = BatteryHistory(url: url)
    history.append(sample(0, 50, charging: true))
    #expect(history.estimate(for: "k", model: .f99Pro, now: start, lighting: off)
            == .chargingUntil(start.addingTimeInterval(300 * minute)))
}

/// A percent above 100 from a misread frame never promises more than a full charge.
@Test func aPercentAboveHundredCountsAsAFullCharge() {
    #expect(ChargeEstimator.estimate([sample(0, 150)], now: start, hoursOnFullCharge: 400)
            == .timeLeftApprox(400 * hour))
}
