import Foundation

public struct BackupManifest: Codable, Equatable, Sendable {
    public let date: Date
    public let model: String?
    public let code: String
    public let firmware: String
    public let channel: String
    public let blocks: [String]
    /// The backup's folder. Not in `manifest.json`: `BackupStore.list()` fills it in.
    public let folder: URL

    public init(date: Date, model: String?, code: String, firmware: String, channel: String, blocks: [String],
                folder: URL) {
        self.date = date
        self.model = model
        self.code = code
        self.firmware = firmware
        self.channel = channel
        self.blocks = blocks
        self.folder = folder
    }

    private enum CodingKeys: String, CodingKey {
        case date, model, code, firmware, channel, blocks
    }

    /// Where the folder comes from when decoding: a `URL` under this key of the decoder's `userInfo`.
    static let folderKey = CodingUserInfoKey(rawValue: "folder")!

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let folder = decoder.userInfo[Self.folderKey] as? URL else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "no folder"))
        }
        self.init(date: try container.decode(Date.self, forKey: .date),
                  model: try container.decodeIfPresent(String.self, forKey: .model),
                  code: try container.decode(String.self, forKey: .code),
                  firmware: try container.decode(String.self, forKey: .firmware),
                  channel: try container.decode(String.self, forKey: .channel),
                  blocks: try container.decode([String].self, forKey: .blocks),
                  folder: folder)
    }
}

/// Which link a backup's blocks were read over; also the end of its folder name.
public enum BackupChannel: String, Sendable {
    case receiver = "receptor"
    case cable
}

extension BackupStore {
    /// The blocks of a backup made by cable before a save, each as `<name>.bin`: the lighting
    /// block (0x84) and the palette (0x8A); a save of per-key colours adds their 378 bytes (0x86),
    /// and a keymap or macro save layer 0 of the keymap (0x83, 504 bytes) and the macro page
    /// (0x85, 512 bytes), named as in the receiver's backup.
    public enum CableBlock: String, CaseIterable, Sendable {
        case lighting, palette, perKey
        case keymap = "keymap-0"
        case macros
    }
}

extension BackupStore {
    /// The blocks of a backup made over the receiver, each as `<name>.bin`, with the names of
    /// the full backup: the LED block (0x44), the palettes (0x49) and the per-key colours (0x42).
    /// A backup made before a save holds only what that save writes.
    public enum ReceiverBlock: String, CaseIterable, Sendable {
        case lighting, palettes, perKeyRGB
    }
}

/// On-disk backups of the blocks read from the keyboard. Backups are only ever added, never
/// deleted, and a new one never reuses an existing folder.
public struct BackupStore: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Tecla/Backups", isDirectory: true)
    }

    private struct Settings: Codable {
        let effect: Int
        let effectName: String
        let brightness: Int
        let speed: Int
    }

    private static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    private static func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public func save(identity: Identity, model: KeyboardModel?, blocks: [String: [UInt8]],
                     lighting: LightingSummary?, date: Date, channel: BackupChannel = .receiver) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        let base = "\(formatter.string(from: date))-\(model?.rawValue ?? "desconocido")-\(channel.rawValue)"

        var dir = root.appendingPathComponent(base, isDirectory: true)
        var n = 2
        while true {
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: false)
                break
            } catch CocoaError.fileWriteFileExists {
                dir = root.appendingPathComponent("\(base)-\(n)", isDirectory: true)
                n += 1
            }
        }

        let keys = blocks.keys.sorted()
        for key in keys {
            try Data(blocks[key]!).write(to: dir.appendingPathComponent("\(key).bin"), options: .atomic)
        }
        let encoder = Self.makeEncoder()
        if let l = lighting {
            let settings = Settings(effect: l.effect, effectName: l.effectName, brightness: l.brightness, speed: l.speed)
            try encoder.encode(settings).write(to: dir.appendingPathComponent("settings.json"), options: .atomic)
        }
        let manifest = BackupManifest(
            date: date, model: model?.displayName, code: identity.code.hex,
            firmware: ModelCode(bytes: identity.firmware).hex, channel: channel.rawValue, blocks: keys, folder: dir)
        try encoder.encode(manifest).write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)
        return dir
    }

    /// Newest first. Folders without a readable manifest are skipped.
    public func list() throws -> [BackupManifest] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        let dirs = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        return dirs.compactMap { dir -> BackupManifest? in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")) else { return nil }
            let decoder = Self.makeDecoder()
            decoder.userInfo[BackupManifest.folderKey] = dir
            return try? decoder.decode(BackupManifest.self, from: data)
        }.sorted { $0.date > $1.date }
    }

    /// Every block the manifest names, read from `<name>.bin` in its folder. A missing or
    /// unreadable file is an error.
    public func blocks(of manifest: BackupManifest) throws -> [String: [UInt8]] {
        var blocks: [String: [UInt8]] = [:]
        for name in manifest.blocks {
            blocks[name] = [UInt8](try Data(contentsOf: manifest.folder.appendingPathComponent("\(name).bin")))
        }
        return blocks
    }

    public func latestDate() -> Date? {
        (try? list())?.first?.date
    }

    /// The newest backup made over `channel`: the automatic receiver backup goes by its own,
    /// so the backups made before each save by cable do not put it off.
    public func latestDate(channel: BackupChannel) -> Date? {
        (try? list())?.first { $0.channel == channel.rawValue }?.date
    }

    /// The newest backup made over `channel` that holds every block in `blocks`: the automatic
    /// receiver backup (keymap, macros…) goes by the full ones, so the backups made before each
    /// save over the receiver (lighting only) do not put it off.
    public func latestDate(channel: BackupChannel, holding blocks: Set<String>) -> Date? {
        (try? list())?.first { $0.channel == channel.rawValue && blocks.isSubset(of: $0.blocks) }?.date
    }
}
