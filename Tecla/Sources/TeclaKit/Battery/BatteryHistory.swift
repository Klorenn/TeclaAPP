import Foundation

/// One battery reading and when it arrived.
public struct BatterySample: Codable, Equatable, Sendable {
    public var date: Date
    public var percent: Int
    public var charging: Bool
    public var full: Bool

    public init(date: Date, percent: Int, charging: Bool, full: Bool) {
        self.date = date
        self.percent = percent
        self.charging = charging
        self.full = full
    }

    public init(_ status: BatteryStatus, at date: Date) {
        self.init(date: date, percent: status.percent, charging: status.isCharging, full: status.isFull)
    }
}

/// The battery readings of the last 30 days, kept on disk so the estimates survive a restart.
/// Every reading may be offered; only changes, and one sample every 10 min, are stored.
public struct BatteryHistory: Sendable {
    public static let maxAge: TimeInterval = 30 * 86_400
    public static let maxSamples = 5000
    /// A repeat of the last reading is stored once this much time has passed since it.
    public static let repeatInterval: TimeInterval = 10 * 60

    /// `~/Library/Application Support/Tecla/bateria.json`.
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Tecla/bateria.json")
    }

    public let url: URL
    public let maxSamples: Int
    /// Oldest first.
    public private(set) var samples: [BatterySample]

    /// Reads `url`; a missing or unreadable file starts an empty history.
    public init(url: URL, maxSamples: Int = BatteryHistory.maxSamples) {
        self.url = url
        self.maxSamples = maxSamples
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        samples = (try? decoder.decode([BatterySample].self, from: Data(contentsOf: url))) ?? []
    }

    /// Stores `sample` if the percent or the charging state changed, or if the last stored
    /// sample is at least 10 min old; then drops what is over 30 days older than it, keeps the
    /// newest `maxSamples` and writes the file atomically. Returns whether it was stored.
    @discardableResult
    public mutating func append(_ sample: BatterySample) -> Bool {
        if let last = samples.last, last.percent == sample.percent, last.charging == sample.charging,
           last.full == sample.full, sample.date.timeIntervalSince(last.date) < Self.repeatInterval {
            return false
        }
        samples.append(sample)
        let oldest = sample.date.addingTimeInterval(-Self.maxAge)
        samples.removeAll { $0.date < oldest }
        if samples.count > maxSamples { samples.removeFirst(samples.count - maxSamples) }
        save()
        return true
    }

    /// Best effort: a history that cannot be written still works in memory.
    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(samples) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
