import Foundation

/// The reference map of each model code: layer 0 as Tecla first read it, one file per code,
/// `keymap-0-<12 hex>.bin`, written once and never overwritten. It gives each physical key its
/// index (painting and the key editor do not move when a key is remapped) and the value
/// «Restaurar» writes back. Never the HUB's position tables (PTM §E.4).
public struct KeymapReference: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public static var defaultRoot: URL {
        AppDirectories.data.appendingPathComponent("Referencias", isDirectory: true)
    }

    /// What is kept for a model code.
    public enum Stored: Equatable, Sendable {
        case absent
        case usable(KeymapBlock)
        /// A file is there, but it is not 504 bytes, cannot be read, or has no Fn entry: it is
        /// not used, and never replaced (someone has to look at it).
        case unusable(URL)
    }

    public func stored(code: ModelCode) -> Stored {
        let url = url(for: code)
        guard FileManager.default.fileExists(atPath: url.path) else { return .absent }
        guard let data = try? Data(contentsOf: url), let block = KeymapBlock(Array(data)), block.hasFn
        else { return .unusable(url) }
        return .usable(block)
    }

    /// The reference for `code`, or `nil` if there is none or it is not usable.
    public func load(code: ModelCode) -> KeymapBlock? {
        if case .usable(let block) = stored(code: code) { block } else { nil }
    }

    /// Keeps `block` as the reference for `code`, unless that code already has a file (even one
    /// that is not usable): never overwrites. A block without Fn is not a plausible map and is
    /// not kept. The file appears whole or not at all.
    public func saveIfAbsent(_ block: KeymapBlock, code: ModelCode) throws {
        let fm = FileManager.default
        let destination = url(for: code)
        guard block.hasFn, !fm.fileExists(atPath: destination.path) else { return }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let temporary = root.appendingPathComponent(".\(UUID().uuidString).tmp")
        try Data(block.bytes).write(to: temporary, options: .atomic)
        defer { try? fm.removeItem(at: temporary) }
        do {
            #if os(Windows)
            // There `linkItem` makes a symbolic link (to the file removed just below). A move does
            // not replace either: it fails if the name exists, so a file that appeared meanwhile is kept.
            // If two writers race, the loser gets a generic error here (not «file exists») and
            // throws; the reference is still never overwritten.
            try fm.moveItem(at: temporary, to: destination)
            #else
            // A hard link fails if the name exists, so a file that appeared meanwhile is kept.
            try fm.linkItem(at: temporary, to: destination)
            #endif
        } catch CocoaError.fileWriteFileExists {
            return
        }
    }

    public func url(for code: ModelCode) -> URL {
        let hex = code.bytes.map { byte in
            let digits = String(byte, radix: 16, uppercase: true)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
        return root.appendingPathComponent("keymap-0-\(hex).bin")
    }
}
