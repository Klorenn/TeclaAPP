import Foundation
import Testing
@testable import TeclaKit

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let minute: TimeInterval = 60
private let hour: TimeInterval = 3600
private let day: TimeInterval = 86_400

private func sample(_ offset: TimeInterval, _ percent: Int, charging: Bool, full: Bool = false) -> BatterySample {
    BatterySample(date: start.addingTimeInterval(offset), percent: percent, charging: charging, full: full, keyboard: "k")
}

/// One reading a minute from `from` to `to` percent, `minutes` long, starting at `offset`.
private func ramp(from: Int, to: Int, minutes: Int, at offset: TimeInterval = 0, charging: Bool) -> [BatterySample] {
    (0...minutes).map { i in
        let percent = from + Int((Double(to - from) * Double(i) / Double(minutes)).rounded())
        return sample(offset + Double(i) * minute, percent, charging: charging)
    }
}

private func minutes(_ estimate: BatteryEstimate?) -> Double? {
    switch estimate {
    case .timeToFull(let t)?, .timeLeft(let t)?: t / minute
    default: nil
    }
}

@Test func linearChargeGivesTheTimeToFull() throws {
    let samples = ramp(from: 50, to: 60, minutes: 10, charging: true)
    let estimate = ChargeEstimator.estimate(samples, now: samples.last!.date)
    guard case .timeToFull(let t)? = estimate else {
        Issue.record("expected a time to full, got \(String(describing: estimate))")
        return
    }
    #expect(abs(t - 40 * minute) < 1)
    #expect(StatusFormatter.duration(t) == "unos 40 min")
}

@Test func noiseOfOnePercentDoesNotBreakTheEstimate() throws {
    let samples = ramp(from: 50, to: 60, minutes: 10, charging: true).enumerated().map { i, s in
        BatterySample(date: s.date, percent: s.percent + (i.isMultiple(of: 2) ? 1 : -1), charging: true, full: false,
                      keyboard: "k")
    }
    let estimate = ChargeEstimator.estimate(samples, now: samples.last!.date)
    let t = try #require(minutes(estimate))
    guard case .timeToFull = estimate else { Issue.record("expected a time to full"); return }
    #expect(t > 35 && t < 45)
    #expect(StatusFormatter.duration(t * minute) == "unos 40 min")
}

@Test func onlyTheLatestChargingStateCounts() throws {
    // A day of discharge, then 10 min of charging: the charge alone decides.
    let discharge = (0...24).map { h in sample(Double(h) * hour, 70 - h / 2, charging: false) }
    let charge = ramp(from: 50, to: 60, minutes: 10, at: 25 * hour, charging: true)
    let both = discharge + charge
    #expect(abs((minutes(ChargeEstimator.estimate(both, now: both.last!.date)) ?? 0) - 40) < 0.1)
    // And a fresh discharge after a charge starts over: too short to say anything yet.
    let after = charge + [sample(25 * hour + 11 * minute, 60, charging: false),
                          sample(25 * hour + 30 * minute, 59, charging: false)]
    #expect(ChargeEstimator.estimate(after, now: after.last!.date) == nil)
}

@Test func dischargeOverADayGivesDaysLeft() throws {
    // 90 → 84 % in 24 h, one reading every 10 min.
    let samples = (0...144).map { i in sample(Double(i) * 10 * minute, 90 - Int((6 * Double(i) / 144).rounded()), charging: false) }
    let estimate = ChargeEstimator.estimate(samples, now: samples.last!.date)
    guard case .timeLeft(let t)? = estimate else {
        Issue.record("expected a time left, got \(String(describing: estimate))")
        return
    }
    #expect(abs(t / day - 14) < 0.5)
    #expect(StatusFormatter.duration(t) == "unos 14 días")
}

@Test func dischargeUsesOnlyTheLastSevenDays() throws {
    // Fast drain a fortnight ago, then 7 days of slow drain: the old part is left out.
    let old = (0...48).map { h in sample(Double(h) * hour, 100 - h / 2, charging: false) }  // 100 → 76
    let recent = (0...168).map { h in sample(8 * day + Double(h) * hour, 76 - h / 12, charging: false) }  // 76 → 62
    let samples = old + recent
    let t = try #require(minutes(ChargeEstimator.estimate(samples, now: samples.last!.date)))
    #expect(abs(t * minute / day - 31) < 3)  // 62 % at 2 %/day
}

@Test func missedChargeStartsANewStretch() throws {
    // Discharging 60 → 55, Tecla closed, the keyboard charged meanwhile: back at 95, then
    // 95 → 85 in 8 h. Only the part after the jump counts: 85 % at 1.25 %/h.
    let before = (0...10).map { h in sample(Double(h) * hour, 60 - h / 2, charging: false) }
    let after = (0...48).map { i in
        sample(40 * hour + Double(i) * 10 * minute, 95 - Int((10 * Double(i) / 48).rounded()), charging: false)
    }
    let samples = before + after
    let estimate = ChargeEstimator.estimate(samples, now: samples.last!.date)
    guard case .timeLeft(let t)? = estimate else {
        Issue.record("expected a time left, got \(String(describing: estimate))")
        return
    }
    #expect(abs(t / hour - 68) < 5)
}

@Test func notEnoughDataGivesNothing() {
    #expect(ChargeEstimator.estimate([], now: start) == nil)
    #expect(ChargeEstimator.estimate([sample(0, 50, charging: true)], now: start) == nil)
    // Charging: 1 % in 10 min is under the 2 %; 5 % in 2 min is under the 3 min.
    let slowCharge = ramp(from: 50, to: 51, minutes: 10, charging: true)
    #expect(ChargeEstimator.estimate(slowCharge, now: slowCharge.last!.date) == nil)
    let shortCharge = [sample(0, 50, charging: true), sample(minute, 52, charging: true), sample(2 * minute, 55, charging: true)]
    #expect(ChargeEstimator.estimate(shortCharge, now: shortCharge.last!.date) == nil)
    // Discharging: 2 % in 2 h is under the 3 %; 10 % in 30 min is under the hour.
    let slowDrain = [sample(0, 90, charging: false), sample(hour, 89, charging: false), sample(2 * hour, 88, charging: false)]
    #expect(ChargeEstimator.estimate(slowDrain, now: slowDrain.last!.date) == nil)
    let shortDrain = ramp(from: 90, to: 80, minutes: 30, charging: false)
    #expect(ChargeEstimator.estimate(shortDrain, now: shortDrain.last!.date) == nil)
    // Charging with no reading in the last 30 min: no slope.
    let stale = ramp(from: 50, to: 60, minutes: 10, charging: true)
    #expect(ChargeEstimator.estimate(stale, now: stale.last!.date.addingTimeInterval(2 * hour)) == nil)
}

@Test func slopeThatDoesNotPointToFullOrEmptyGivesNothing() {
    // Charging, up 2 % overall, but going down over the last 30 min.
    let charging = [sample(0, 50, charging: true), sample(40 * minute, 56, charging: true),
                    sample(50 * minute, 54, charging: true), sample(60 * minute, 52, charging: true)]
    #expect(ChargeEstimator.estimate(charging, now: charging.last!.date) == nil)
}

@Test func fullBatteryIsFull() {
    let full = [sample(0, 99, charging: true), sample(minute, 100, charging: true, full: true)]
    #expect(ChargeEstimator.estimate(full, now: full.last!.date) == .full)
    // 100 % while charging counts too, even without the flag.
    let hundred = [sample(0, 100, charging: true)]
    #expect(ChargeEstimator.estimate(hundred, now: start) == .full)
    // The flag alone is enough.
    #expect(ChargeEstimator.estimate([sample(0, 100, charging: false, full: true)], now: start) == .full)
    // 100 % unplugged is not «full» in the charging sense: nothing to estimate yet.
    #expect(ChargeEstimator.estimate([sample(0, 100, charging: false)], now: start) == nil)
}

@Test func cableBatteryIsPolledEveryMinuteWhileCharging() {
    #expect(BatteryPolling.cableInterval(BatteryStatus(percent: 60, isCharging: true)) == .seconds(60))
    #expect(BatteryPolling.cableInterval(BatteryStatus(percent: 60, isCharging: false)) == .seconds(300))
    #expect(BatteryPolling.cableInterval(BatteryStatus(percent: 100, isCharging: true, isFull: true)) == .seconds(300))
    #expect(BatteryPolling.cableInterval(BatteryStatus(percent: 100, isCharging: true)) == .seconds(300))
    #expect(BatteryPolling.cableInterval(nil) == .seconds(300))
}

@Test func flatChargeForTwentyMinutesSaysNoProgress() {
    let flat = [sample(0, 88, charging: true), sample(10 * minute, 88, charging: true), sample(20 * minute, 88, charging: true)]
    #expect(ChargeEstimator.estimate(flat, now: start.addingTimeInterval(25 * minute)) == .chargingNoProgress(since: start))
    // Not yet 20 min.
    #expect(ChargeEstimator.estimate(flat, now: start.addingTimeInterval(15 * minute)) == nil)
    let short = [sample(0, 88, charging: true), sample(10 * minute, 88, charging: true)]
    #expect(ChargeEstimator.estimate(short, now: start.addingTimeInterval(15 * minute)) == nil)
}

@Test func chargeThatRisesStillGivesTheTimeToFull() {
    let rising = [sample(0, 88, charging: true), sample(10 * minute, 90, charging: true)]
    guard case .timeToFull? = ChargeEstimator.estimate(rising, now: start.addingTimeInterval(10 * minute)) else {
        Issue.record("expected a time to full"); return
    }
    // Flat for 30 min, then a rise of 2 %: the normal estimate applies.
    let later = [sample(0, 88, charging: true), sample(30 * minute, 88, charging: true), sample(40 * minute, 90, charging: true)]
    guard case .timeToFull? = ChargeEstimator.estimate(later, now: start.addingTimeInterval(40 * minute)) else {
        Issue.record("expected a time to full"); return
    }
    // Flat for 30 min, then 1 %: not every sample is equal, so nothing is claimed.
    let one = [sample(0, 88, charging: true), sample(30 * minute, 88, charging: true), sample(40 * minute, 89, charging: true)]
    #expect(ChargeEstimator.estimate(one, now: start.addingTimeInterval(40 * minute)) == nil)
}

@Test func flatDischargeGivesNothing() {
    let flat = [sample(0, 88, charging: false), sample(hour, 88, charging: false), sample(2 * hour, 88, charging: false)]
    #expect(ChargeEstimator.estimate(flat, now: start.addingTimeInterval(2 * hour)) == nil)
}

/// With a charge rate (minutes per percent), the countdown is there from the first sample:
/// `rate × (100 − p0)` from the start of the charging stretch.
@Test func chargeRateGivesACountdownFromTheFirstSample() {
    // AULA F75 at 97 %, 4 min per %: 12 min.
    let f75 = [sample(0, 97, charging: true)]
    let at = start.addingTimeInterval(12 * minute)
    #expect(ChargeEstimator.estimate(f75, now: start, minutesPerPercent: 4.0) == .chargingUntil(at))
    #expect(StatusFormatter.batteryLine(BatteryStatus(percent: 97, isCharging: true),
                                        estimate: .chargingUntil(at), now: start) == "Cargando · lleno en unos 12 min (aprox.)")
    // Counting down: the same end, later readings of the frozen percent included.
    let later = f75 + [sample(5 * minute, 97, charging: true)]
    #expect(ChargeEstimator.estimate(later, now: start.addingTimeInterval(5 * minute), minutesPerPercent: 4.0) == .chargingUntil(at))
    #expect(StatusFormatter.batteryLine(BatteryStatus(percent: 97, isCharging: true), estimate: .chargingUntil(at),
                                        now: start.addingTimeInterval(5 * minute)) == "Cargando · lleno en unos 7 min (aprox.)")
    // AULA F99 Pro at 88 %, 6 min per %: 1 h 12 min.
    let f99 = [sample(0, 88, charging: true)]
    let end = start.addingTimeInterval(72 * minute)
    #expect(ChargeEstimator.estimate(f99, now: start, minutesPerPercent: 6.0) == .chargingUntil(end))
    #expect(StatusFormatter.batteryLine(BatteryStatus(percent: 88, isCharging: true), estimate: .chargingUntil(end),
                                        now: start) == "Cargando · lleno en unos 1 h 12 min (aprox.)")
    // p0 is the start of the charging stretch, not the last reading.
    let stretch = [sample(0, 50, charging: false), sample(hour, 80, charging: true), sample(hour + 5 * minute, 81, charging: true)]
    #expect(ChargeEstimator.estimate(stretch, now: start.addingTimeInterval(hour + 5 * minute), minutesPerPercent: 6.0)
            == .chargingUntil(start.addingTimeInterval(hour + 120 * minute)))
    // Without a rate, as before: nothing until 20 min flat, then the time since the plug-in.
    #expect(ChargeEstimator.estimate(f99, now: start) == nil)
    // Full is full, rate or not.
    #expect(ChargeEstimator.estimate([sample(0, 100, charging: false, full: true)], now: start, minutesPerPercent: 6.0) == .full)
}

/// Real progress (the percent moving) wins over the rate.
@Test func measuredSlopeWinsOverTheRate() {
    let samples = ramp(from: 50, to: 60, minutes: 10, charging: true)
    guard case .timeToFull(let t)? = ChargeEstimator.estimate(samples, now: samples.last!.date, minutesPerPercent: 6.0) else {
        Issue.record("expected the measured time to full"); return
    }
    #expect(abs(t - 40 * minute) < 1)
}

/// Approximate charge rates in minutes per percent: AULA F75 4.0, F99 and F99 Pro 6.0, none for
/// the others.
@Test func nominalChargeRates() {
    #expect(ChargeRate.nominal(.f75) == 4.0)
    #expect(ChargeRate.nominal(.f99) == 6.0)
    #expect(ChargeRate.nominal(.f99Pro) == 6.0)
    for model: KeyboardModel in [.f87, .f87Pro, .h108] { #expect(ChargeRate.nominal(model) == nil) }
}

/// Round 2, IMPORTANT 1: charging readings more than 20 min apart belong to different plug-ins,
/// so the countdown and «cargando desde hace» start from the later one. Discharging stretches
/// are not cut: they are read every 300 s at most and span days.
@Test func chargeStretchEndsAtAGapOfMoreThanTwentyMinutes() {
    let nineteen = [sample(0, 80, charging: true), sample(19 * minute, 80, charging: true)]
    #expect(ChargeEstimator.estimate(nineteen, now: start.addingTimeInterval(19 * minute), minutesPerPercent: 6.0)
            == .chargingUntil(start.addingTimeInterval(120 * minute)))
    let twenty = [sample(0, 80, charging: true), sample(20 * minute, 80, charging: true)]
    #expect(ChargeEstimator.estimate(twenty, now: start.addingTimeInterval(20 * minute), minutesPerPercent: 6.0)
            == .chargingUntil(start.addingTimeInterval(120 * minute)))
    let twentyOne = [sample(0, 80, charging: true), sample(21 * minute, 80, charging: true)]
    #expect(ChargeEstimator.estimate(twentyOne, now: start.addingTimeInterval(21 * minute), minutesPerPercent: 6.0)
            == .chargingUntil(start.addingTimeInterval(21 * minute + 120 * minute)))
    // Without a rate, the time since the plug-in counts from the later one too.
    let earlier = [sample(0, 88, charging: true), sample(10 * minute, 88, charging: true)]
    let later = [sample(40 * minute, 88, charging: true), sample(50 * minute, 88, charging: true),
                 sample(60 * minute, 88, charging: true)]
    #expect(ChargeEstimator.estimate(earlier + later, now: start.addingTimeInterval(65 * minute))
            == .chargingNoProgress(since: start.addingTimeInterval(40 * minute)))
    // Discharging, a reading every 4 h for a day: one stretch.
    let drain = (0...6).map { i in sample(Double(i) * 4 * hour, 90 - i, charging: false) }
    #expect(ChargeEstimator.latestStretch(drain).count == 7)
    guard case .timeLeft? = ChargeEstimator.estimate(drain, now: drain.last!.date) else {
        Issue.record("expected a time left"); return
    }
}
