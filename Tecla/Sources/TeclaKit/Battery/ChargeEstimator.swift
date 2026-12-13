import Foundation

public enum BatteryEstimate: Equatable, Sendable {
    case full
    /// Seconds until 100 %, while charging.
    case timeToFull(TimeInterval)
    /// Seconds until 0 %, while discharging, from the measured slope.
    case timeLeft(TimeInterval)
    /// Seconds until 0 %, while discharging, by the nominal battery life (`DischargeModel`):
    /// approximate, until the history measures a slope.
    case timeLeftApprox(TimeInterval)
    /// Charging for a long while and the keyboard never changed the percent it reports (by
    /// cable the firmware keeps the percent of the plug-in): charging since this date, the first
    /// sample of the charging stretch.
    case chargingNoProgress(since: Date)
    /// Charging, and full about then by the model's charge rate (`ChargeRate`): an approximate
    /// countdown from the plug-in, for a percent that does not move.
    case chargingUntil(Date)
}

/// How long the batteries take to charge, in minutes per percent.
public enum ChargeRate {
    /// Approximate starting points, not measured by Tecla: the figures given for these models
    /// (about 6 h 40 min from empty for the AULA F75, 10 h for the F99 and F99 Pro). The rate
    /// Tecla learns for a model (`BatteryHistory.learnedRates`) takes their place.
    public static func nominal(_ model: KeyboardModel) -> Double? {
        switch model {
        case .f75: 4.0
        case .f99, .f99Pro: 6.0
        case .f87, .f87Pro, .h108: nil
        }
    }
}

/// The firmware reports only the percent and the charging and full flags, so the times are
/// estimated from the history: the slope of the percent over the latest stretch.
public enum ChargeEstimator {
    /// Charging needs this rise over at least `minChargeSpan`; the slope uses the last 30 min.
    static let minChargeRise = 2
    static let minChargeSpan: TimeInterval = 3 * 60
    static let chargeWindow: TimeInterval = 30 * 60
    /// Charging with the same percent in every sample for this long: no progress is reported.
    static let noProgressSpan: TimeInterval = 20 * 60
    /// Discharging needs this drop over at least `minDischargeSpan`; the slope uses the last 7 days.
    /// Six hours and 5 %: the keyboard's level follows its voltage, which sags a few percent in the
    /// first hour after a charge and jumps back up when it wakes, so a shorter stretch measures
    /// that and not the consumption (a real F99 Pro gave «2 días» for a battery of about four).
    static let minDischargeDrop = 5
    static let minDischargeSpan: TimeInterval = 6 * 3600
    static let dischargeWindow: TimeInterval = 7 * 86_400
    /// A jump this big against the direction of the stretch means a charge or a discharge
    /// Tecla did not see (it was closed): the stretch starts again after it.
    static let missedJump = 5

    /// `.full` when the last sample says full, or 100 % while charging. Otherwise the time to
    /// full or the time left from the latest stretch of samples with the same charging state;
    /// `nil` with too little data or a slope that does not point that way. While charging
    /// without a measured slope, `minutesPerPercent` gives a countdown from the first sample of
    /// the stretch, `rate × (100 − p0)`; with no rate, after 20 min at the same percent,
    /// `.chargingNoProgress`. While discharging without a measured slope, `hoursOnFullCharge`
    /// gives the nominal time left, `hours × percent / 100` (`.timeLeftApprox`).
    public static func estimate(_ samples: [BatterySample], now: Date, minutesPerPercent: Double? = nil,
                                hoursOnFullCharge: Double? = nil) -> BatteryEstimate? {
        let samples = samples.sorted { $0.date < $1.date }
        guard let last = samples.last else { return nil }
        if last.full || (last.charging && last.percent >= 100) { return .full }
        let stretch = latestStretch(samples)
        guard let first = stretch.first else { return nil }
        let span = last.date.timeIntervalSince(first.date)
        if last.charging {
            guard last.percent - first.percent >= minChargeRise, span >= minChargeSpan,
                  let slope = slope(stretch.filter { $0.date >= now.addingTimeInterval(-chargeWindow) }), slope > 0
            else {
                if let minutesPerPercent {
                    let toFull = minutesPerPercent * 60 * Double(100 - first.percent)
                    return .chargingUntil(first.date.addingTimeInterval(toFull))
                }
                let flat = stretch.allSatisfy { $0.percent == first.percent }
                return flat && now.timeIntervalSince(first.date) >= noProgressSpan ? .chargingNoProgress(since: first.date) : nil
            }
            return .timeToFull(Double(100 - last.percent) / slope)
        } else {
            guard first.percent - last.percent >= minDischargeDrop, span >= minDischargeSpan,
                  let slope = slope(stretch.filter { $0.date >= now.addingTimeInterval(-dischargeWindow) }), slope < 0
            else {
                guard let hoursOnFullCharge else { return nil }
                return .timeLeftApprox(hoursOnFullCharge * 3600 * Double(min(max(last.percent, 0), 100)) / 100)
            }
            return .timeLeft(Double(last.percent) / -slope)
        }
    }

    /// The trailing samples with the last one's charging state, cut after a missed jump. A
    /// charging stretch is also cut at a gap of more than `BatteryHistory.maxRemeasureGap`
    /// (20 min) between two readings: while charging they are stored at least every 10 min, so
    /// a longer gap means another plug-in, and the time since the plug-in and the countdown
    /// start from the later one. Discharging stretches are not cut by time.
    static func latestStretch(_ samples: [BatterySample]) -> [BatterySample] {
        guard let last = samples.last else { return [] }
        var start = samples.count - 1
        while start > 0 {
            let previous = samples[start - 1], current = samples[start]
            guard previous.charging == last.charging else { break }
            if last.charging, current.date.timeIntervalSince(previous.date) > BatteryHistory.maxRemeasureGap { break }
            let rise = current.percent - previous.percent
            if last.charging ? rise <= -missedJump : rise >= missedJump { break }
            start -= 1
        }
        return Array(samples[start...])
    }

    /// Least-squares slope in percent per second; `nil` with fewer than two distinct times.
    static func slope(_ samples: [BatterySample]) -> Double? {
        guard samples.count >= 2, let origin = samples.first?.date else { return nil }
        let xs = samples.map { $0.date.timeIntervalSince(origin) }
        let ys = samples.map { Double($0.percent) }
        let n = Double(samples.count)
        let meanX = xs.reduce(0, +) / n
        let meanY = ys.reduce(0, +) / n
        var sxy = 0.0, sxx = 0.0
        for (x, y) in zip(xs, ys) {
            sxy += (x - meanX) * (y - meanY)
            sxx += (x - meanX) * (x - meanX)
        }
        return sxx > 0 ? sxy / sxx : nil
    }
}

/// How often the cable battery (0x87) is read: every minute while charging, so the time to
/// full stays current, and every 300 s otherwise (full included). The receiver keeps its own
/// 300 s poll plus the keyboard's 0x0A notices; nothing wakes the keyboard to estimate.
public enum BatteryPolling {
    public static let charging: Duration = .seconds(60)
    public static let normal: Duration = .seconds(300)

    public static func cableInterval(_ battery: BatteryStatus?) -> Duration {
        guard let battery, battery.isCharging, !battery.isFull, battery.percent < 100 else { return normal }
        return charging
    }
}
