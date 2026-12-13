import Foundation

/// One battery reading of one keyboard and when it arrived.
public struct BatterySample: Codable, Equatable, Sendable {
    public var date: Date
    public var percent: Int
    public var charging: Bool
    public var full: Bool
    /// Whose reading it is (`BatteryHistory.keyboardKey`).
    public var keyboard: String

    public init(date: Date, percent: Int, charging: Bool, full: Bool, keyboard: String) {
        self.date = date
        self.percent = percent
        self.charging = charging
        self.full = full
        self.keyboard = keyboard
    }

    public init(_ status: BatteryStatus, keyboard: String, at date: Date) {
        self.init(date: date, percent: status.percent, charging: status.isCharging, full: status.isFull,
                  keyboard: keyboard)
    }
}

/// The battery readings of the last 30 days, per keyboard, and the charge rate learned per
/// model, kept on disk so the estimates survive a restart. Every reading may be offered; only
/// changes, and one sample every 10 min, are stored for each keyboard.
public struct BatteryHistory: Sendable {
    public static let maxAge: TimeInterval = 30 * 86_400
    public static let maxSamples = 5000
    /// A repeat of the keyboard's last reading is stored once this much time has passed since it.
    public static let repeatInterval: TimeInterval = 10 * 60
    /// A re-measure teaches a rate only this soon after the keyboard's previous stored reading
    /// (stored at least every 10 min while it is read): after a longer gap the keyboard may have
    /// been unplugged, and not charging, meanwhile.
    public static let maxRemeasureGap: TimeInterval = 20 * 60
    /// A re-measure teaches a rate only from this long since the plug-in…
    public static let minLearnSpan: TimeInterval = 15 * 60
    /// …and a rise of at least this many percent.
    public static let minLearnRise = 3

    /// `~/Library/Application Support/Tecla/bateria.json`.
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Tecla/bateria.json")
    }

    /// The key of a keyboard's readings: its identity bytes («03 00 00 00 01 58», the same by
    /// cable and by the receiver), or its model when there is no identity; `nil` without either.
    public static func keyboardKey(identity: Identity?, model: KeyboardModel?) -> String? {
        identity?.code.hex ?? model?.rawValue
    }

    public let url: URL
    public let maxSamples: Int
    /// Every keyboard's, oldest first.
    public private(set) var samples: [BatterySample]
    /// Minutes per percent, by model (`KeyboardModel.rawValue`), learned from re-measures.
    public private(set) var learnedRates: [String: Double]

    /// Reads `url`; a missing or unreadable file starts an empty history. Samples with no
    /// keyboard (the first format, a plain list, mixed the keyboards) are dropped.
    public init(url: URL, maxSamples: Int = BatteryHistory.maxSamples) {
        self.url = url
        self.maxSamples = maxSamples
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file = try? decoder.decode(LoadedFile.self, from: Data(contentsOf: url))
        samples = Self.withoutConnectionNotices(file?.samples.compactMap { loaded in
            loaded.keyboard.map {
                BatterySample(date: loaded.date, percent: loaded.percent, charging: loaded.charging, full: loaded.full,
                              keyboard: $0)
            }
        } ?? [])
        learnedRates = file?.learnedRates ?? [:]
    }

    /// How close in time a higher reading must be for a 0 % or 1 % to count as a connection notice.
    static let connectionNoticeWindow: TimeInterval = 30 * 60

    /// Tecla 1.0 took the keyboard's «connected / not connected» notices (`0A 01 00 04 02 01` and
    /// `… 02 00`) for readings of 1 % and 0 %, and stored them. This drops them: a reading of 0 % or
    /// 1 %, not charging, whose nearest other reading of the same keyboard, before or after and at
    /// most 30 min away, is 10 % or more. A battery that really runs out has low readings around it.
    static func withoutConnectionNotices(_ samples: [BatterySample]) -> [BatterySample] {
        func suspect(_ sample: BatterySample) -> Bool { sample.percent <= 1 && !sample.charging && !sample.full }
        var drop = Set<Int>()
        for keyboard in Set(samples.map(\.keyboard)) {
            let own = samples.indices.filter { samples[$0].keyboard == keyboard }
            for (position, index) in own.enumerated() where suspect(samples[index]) {
                let before = own[..<position].last { !suspect(samples[$0]) }
                let after = own[(position + 1)...].first { !suspect(samples[$0]) }
                let contradicted = [before, after].compactMap { $0 }.contains { other in
                    samples[other].percent >= 10
                        && abs(samples[other].date.timeIntervalSince(samples[index].date)) <= connectionNoticeWindow
                }
                if contradicted { drop.insert(index) }
            }
        }
        return samples.indices.filter { !drop.contains($0) }.map { samples[$0] }
    }

    /// `keyboard`'s samples, oldest first.
    public func samples(for keyboard: String) -> [BatterySample] {
        samples.filter { $0.keyboard == keyboard }
    }

    /// The rate for `model`: the learned one, else the nominal one (`ChargeRate`).
    public func rate(for model: KeyboardModel?) -> Double? {
        guard let model else { return nil }
        return learnedRates[model.rawValue] ?? ChargeRate.nominal(model)
    }

    /// The estimate for `keyboard` from its own samples only, with its model's charge rate and,
    /// while discharging with no measured slope, its nominal battery life with `lighting` and,
    /// in «Personalizado», `litKeys` (`DischargeModel`); `nil` lighting counts as lights on.
    public func estimate(for keyboard: String, model: KeyboardModel?, now: Date,
                         lighting: LightingSummary? = nil, litKeys: Int? = nil) -> BatteryEstimate? {
        ChargeEstimator.estimate(samples(for: keyboard), now: now, minutesPerPercent: rate(for: model),
                                 hoursOnFullCharge: DischargeModel.hoursOnFullCharge(model, lighting: lighting,
                                                                                     litKeys: litKeys))
    }

    /// Learns from `status` (see `learn`) and offers it to the history. `remeasured`: the first
    /// cable reading after a (re)connect, when the firmware measures the battery again.
    @discardableResult
    public mutating func record(_ status: BatteryStatus, keyboard: String, model: KeyboardModel?, at date: Date,
                                remeasured: Bool) -> Bool {
        let sample = BatterySample(status, keyboard: keyboard, at: date)
        if remeasured, let model { learn(from: sample, model: model) }
        return append(sample)
    }

    /// Stores `sample` if its keyboard's percent, charging or full state changed, or if that
    /// keyboard's last stored sample is at least 10 min old; then drops what is over 30 days
    /// older than it, keeps the newest `maxSamples` and writes the file atomically. Returns
    /// whether it was stored.
    @discardableResult
    public mutating func append(_ sample: BatterySample) -> Bool {
        if let last = samples.last(where: { $0.keyboard == sample.keyboard }), last.percent == sample.percent,
           last.charging == sample.charging, last.full == sample.full,
           sample.date.timeIntervalSince(last.date) < Self.repeatInterval {
            return false
        }
        samples.append(sample)
        let oldest = sample.date.addingTimeInterval(-Self.maxAge)
        samples.removeAll { $0.date < oldest }
        if samples.count > maxSamples { samples.removeFirst(samples.count - maxSamples) }
        save()
        return true
    }

    /// A re-measure that rose above the keyboard's previous reading, taken while it charged and
    /// was not full, at most 20 min before, at least 15 min after the plug-in (the start of the
    /// charging stretch) and at least 3 % above it: the charge took `elapsed / rise` minutes per
    /// percent, kept within `plausibleRates`. Exact when the new reading is not full; when it is
    /// full the keyboard may have got there earlier, so it only bounds the rate:
    /// `min(learned or nominal, value)`.
    private mutating func learn(from sample: BatterySample, model: KeyboardModel) {
        let own = samples(for: sample.keyboard)
        guard let previous = own.last, previous.charging, !previous.full, sample.percent > previous.percent,
              sample.date.timeIntervalSince(previous.date) <= Self.maxRemeasureGap,
              let start = ChargeEstimator.latestStretch(own).first
        else { return }
        let elapsed = sample.date.timeIntervalSince(start.date)
        let rise = sample.percent - start.percent
        guard elapsed >= Self.minLearnSpan, rise >= Self.minLearnRise else { return }
        let bounds = Self.plausibleRates(model)
        let value = min(max(elapsed / 60 / Double(rise), bounds.lowerBound), bounds.upperBound)
        let full = sample.full || sample.percent >= 100
        learnedRates[model.rawValue] = full ? min(rate(for: model) ?? value, value) : value
    }

    /// The rates a model may learn: from half to three times its nominal rate, or 1 to 30
    /// minutes per percent without one.
    static func plausibleRates(_ model: KeyboardModel) -> ClosedRange<Double> {
        guard let nominal = ChargeRate.nominal(model) else { return 1...30 }
        return (nominal * 0.5)...(nominal * 3)
    }

    /// Best effort: a history that cannot be written still works in memory.
    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(SavedFile(learnedRates: learnedRates, samples: samples)) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    private struct SavedFile: Encodable {
        let learnedRates: [String: Double]
        let samples: [BatterySample]
    }

    private struct LoadedFile: Decodable {
        let learnedRates: [String: Double]?
        let samples: [LoadedSample]
    }

    private struct LoadedSample: Decodable {
        let date: Date
        let percent: Int
        let charging: Bool
        let full: Bool
        let keyboard: String?
    }
}
