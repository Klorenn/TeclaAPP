/// The keyboard's macro page (0x85 / 0x05, PTM §D): 512 bytes. A directory of one
/// `[offset u16 LE][size u16 LE]` per macro, then the macros one after the other from the end of
/// the directory, each `[L][name][events]`, then zeros. Tecla writes the offsets right (4·n plus
/// the sizes before, PTM §D.11), so the bytes match the HUB's whenever the HUB's are right.
public struct MacroPage: Equatable, Sendable {
    public static let byteCount = 512
    /// The firmware may overwrite page bytes 126–127 with `5A A5` (PTM §D.14): until a real
    /// keyboard shows otherwise, a page uses at most 126 bytes.
    public static let safeCapacity = 126
    /// The HUB offers four macros (PTM §D.10).
    public static let maxMacros = 4

    public let macros: [Macro]

    /// Up to `maxMacros` macros with different names, in at most `safeCapacity` bytes.
    public init(macros: [Macro]) throws(MacroError) {
        guard macros.count <= Self.maxMacros else { throw .tooManyMacros }
        guard Set(macros.map(\.name)).count == macros.count else { throw .badName }
        let used = Self.usedBytes(macros)
        guard used <= Self.safeCapacity else { throw .tooLong(used: used) }
        self.macros = macros
    }

    /// The 512 bytes to write. No macros: 512 zeros.
    public var bytes: [UInt8] {
        var page = [UInt8]()
        var offset = 4 * macros.count
        let bodies = macros.map(\.bytes)
        for body in bodies {
            page += [UInt8(offset & 0xFF), UInt8(offset >> 8), UInt8(body.count & 0xFF), UInt8(body.count >> 8)]
            offset += body.count
        }
        page += bodies.flatMap { $0 }
        return page + [UInt8](repeating: 0, count: Self.byteCount - page.count)
    }

    /// Bytes used by the directory and the macros.
    public var usedBytes: Int { Self.usedBytes(macros) }

    private static func usedBytes(_ macros: [Macro]) -> Int {
        macros.reduce(4 * macros.count) { $0 + $1.bytes.count }
    }

    /// 512 zeros, as read (`withoutMarker`): no macros (the HUB reads it so, PTM §D.2; the real
    /// F99 Pro's, PTM §G.4).
    public static func isEmpty(_ data: [UInt8]) -> Bool {
        data.count == byteCount && withoutMarker(data).allSatisfy { $0 == 0 }
    }

    /// Page bytes 126–127, where the firmware may stamp `5A A5` (PTM §D.14).
    static let markerRange = 126..<128

    /// `data` with page bytes 126–127 set to zero when they are exactly `5A A5`, the marker some
    /// firmware stamps there (PTM §D.14); otherwise `data` as is. The one place that forgives the
    /// marker: every page read from the keyboard or a backup goes through it (`read`, `isEmpty`,
    /// the reread after a write); what Tecla writes, and the gate, never do.
    public static func withoutMarker(_ data: [UInt8]) -> [UInt8] {
        guard data.count == byteCount, Array(data[markerRange]) == [0x5A, 0xA5] else { return data }
        var copy = data
        copy.replaceSubrange(markerRange, with: [0, 0])
        return copy
    }

    /// A page read from the keyboard or a backup: `parse` after `withoutMarker`. Its `bytes` are
    /// what Tecla would write, with zeros at 126–127.
    public static func read(_ data: [UInt8]) -> MacroPage? {
        parse(withoutMarker(data))
    }

    /// The page in `data` only if Tecla itself would write exactly those bytes
    /// (`MacroPage(macros:).bytes == data`); an empty page for 512 zeros; `nil` for anything
    /// else, including a valid page the HUB laid out differently (Tecla then leaves it alone) and
    /// one with the firmware's marker (what may be written; for what is read, `read`).
    public static func parse(_ data: [UInt8]) -> MacroPage? {
        guard data.count == byteCount else { return nil }
        if data.allSatisfy({ $0 == 0 }) { return try? MacroPage(macros: []) }
        let directory = Int(data[0]) | Int(data[1]) << 8
        guard directory >= 4, directory % 4 == 0, directory / 4 <= maxMacros else { return nil }
        var macros: [Macro] = []
        var start = directory
        for entry in 0 ..< directory / 4 {
            let offset = Int(data[4 * entry]) | Int(data[4 * entry + 1]) << 8
            let size = Int(data[4 * entry + 2]) | Int(data[4 * entry + 3]) << 8
            guard offset == start, size >= 1, start + size <= byteCount else { return nil }
            let nameLength = Int(data[start])
            let eventBytes = size - 1 - nameLength
            guard eventBytes >= 0, eventBytes % 4 == 0 else { return nil }
            let nameStart = start + 1
            guard let name = String(bytes: data[nameStart ..< nameStart + nameLength], encoding: .ascii) else { return nil }
            var events: [MacroEvent] = []
            for at in stride(from: nameStart + nameLength, to: start + size, by: 4) {
                guard let event = MacroEvent(bytes: data[at ..< at + 4]) else { return nil }
                events.append(event)
            }
            guard let macro = try? Macro(name: name, events: events) else { return nil }
            macros.append(macro)
            start += size
        }
        guard let page = try? MacroPage(macros: macros), page.bytes == data else { return nil }
        return page
    }
}

/// What a macro save may change, worked out from the page and layer 0 read in the same save.
/// Pure, so every rule can be tested without a keyboard.
public enum MacroPlan {
    /// Every key of `keymap` that points at a macro (`03 MM NN II`, any mode), by key entry.
    public static func references(in keymap: KeymapBlock) -> [(key: Int, macro: Int)] {
        (0..<KeymapBlock.entryCount).compactMap { key in
            let raw = keymap[key].raw
            return raw >> 24 == 0x03 ? (key, Int(raw & 0xFF)) : nil
        }
    }

    /// Whether `new` may replace `old` (both as on the keyboard) while `keymap` is layer 0:
    ///
    /// 1. every macro a key points at still exists, keeps its position (a macro of `old` found by
    ///    name at another index of `new` has moved) and existed before (a key pointing at a
    ///    missing macro would start running a new one): `inUse` with the lowest such index;
    /// 2. a macro is deleted only from the end: with fewer macros, no macro of `old` may be found
    ///    by name at another index of `new` (`notLast`).
    ///
    /// Editing, renaming or adding at the end is free.
    public static func check(_ new: MacroPage, replacing old: MacroPage, keymap: KeymapBlock) throws(MacroError) {
        try checkKeys(new, replacing: old, keymap: keymap, restored: [])
        if new.macros.count < old.macros.count, moved(old, new) { throw .notLast }
    }

    /// For a restore: as `check`, but keys in `restored` take their macro index from the same
    /// backup as `new`, so they only need it to exist; and any macro may go.
    static func checkRestore(_ new: MacroPage, replacing old: MacroPage, keymap: KeymapBlock,
                             restored: Set<Int>) throws(MacroError) {
        try checkKeys(new, replacing: old, keymap: keymap, restored: restored)
    }

    private static func checkKeys(_ new: MacroPage, replacing old: MacroPage, keymap: KeymapBlock,
                                  restored: Set<Int>) throws(MacroError) {
        let newNames = new.macros.map(\.name)
        let inUse = references(in: keymap).compactMap { key, index -> Int? in
            guard index < newNames.count else { return index }
            if restored.contains(key) { return nil }
            guard index < old.macros.count else { return index }
            let name = old.macros[index].name
            return newNames[index] != name && newNames.contains(name) ? index : nil
        }
        if let index = inUse.min() { throw .inUse(index: index) }
    }

    /// Some macro of `old` is at another index in `new`.
    private static func moved(_ old: MacroPage, _ new: MacroPage) -> Bool {
        let newNames = new.macros.map(\.name)
        return old.macros.enumerated().contains { index, macro in
            newNames.firstIndex(of: macro.name).map { $0 != index } ?? false
        }
    }
}
