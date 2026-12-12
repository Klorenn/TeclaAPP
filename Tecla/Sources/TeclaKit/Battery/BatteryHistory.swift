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
        samples = file?.samples.compactMap { loaded in
            loaded.keyboard.map {
                BatterySample(date: loaded.date, percent: loaded.percent, charging: loaded.charging, full: loaded.full,
                              keyboard: $0)
            }
        } ?? []
        learnedRates = file?.learnedRates ?? [:]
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

    /// The estimate for `keyboard` from its own samples only, with its model's rate.
    public func estimate(for keyboard: String, model: KeyboardModel?, now: Date) -> BatteryEstimate? {
        ChargeEstimator.estimate(samples(for: keyboard), now: now, minutesPerPercent: rate(for: model))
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
    /// was not full, at most 20 min before: the charge took `elapsed since the charging stretch
    /// started / rise` minutes per percent. Exact when the new reading is not full; when it is
    /// full the keyboard may have got there earlier, so it only bounds the rate:
    /// `min(learned or nominal, value)`.
    private mutating func learn(from sample: BatterySample, model: KeyboardModel) {
        let own = samples(for: sample.keyboard)
        guard let previous = own.last, previous.charging, !previous.full, sample.percent > previous.percent,
              sample.date.timeIntervalSince(previous.date) <= Self.maxRemeasureGap,
              let start = ChargeEstimator.latestStretch(own).first, sample.percent > start.percent
        else { return }
        let minutes = sample.date.timeIntervalSince(start.date) / 60
        guard minutes > 0 else { return }
        let value = minutes / Double(sample.percent - start.percent)
        let full = sample.full || sample.percent >= 100
        learnedRates[model.rawValue] = full ? min(rate(for: model) ?? value, value) : value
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
