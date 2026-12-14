/// Which key each per-key colour index lights, from the keyboard's own keymap (0x83, layer 0;
/// CPT §2.4): 126 big-endian 32-bit values, and value `i` is the key at colour index `i`. Never a
/// fixed table per model: the keyboard's reference map (`KeymapReference`) when there is one, so a
/// remapped key keeps its index. Index `i` lies on row `i % 6` of the keyboard (column by column,
/// top to bottom).
///
/// A value maps to a key only in one of these shapes (CPT §2.5):
/// - `0x000000UU`: HID usage `UU` alone (`HIDUsageMap`);
/// - `0x00MM0000`: exactly one modifier bit `MM`, left or right;
/// - `0x0D000000`: Fn.
///
/// Anything else maps to nothing: 0 (no key), consumer keys (`0x02…`), macros and layers
/// (`0x07…`, `0x03…`), combinations of a modifier and a key, unknown usages.
///
/// The bottom-row modifiers go by their place, not their function: the keymap is in PC order
/// (Ctrl, GUI, Alt … Alt, Fn, Ctrl) and the drawing in Mac order (⌃ ⌥ ⌘ … ⌘ Fn ⌃), and each
/// index lights the key in its place (`bottomRowSlots`). When two indices give the same key, the
/// backslash keeps the index on the row its drawn key is on (`preferredRow`), and any other key
/// the lowest index; the others are listed in `duplicates`.
public struct KeyIndexMap: Equatable, Sendable {
    public static let byteCount = 4 * PerKeyColors.count

    /// A key given by more than one index: `kept` lights it in the drawing, `dropped` do not.
    public struct Duplicate: Equatable, Sendable {
        public let keyCode: UInt16
        public let kept: Int
        public let dropped: [Int]

        public init(keyCode: UInt16, kept: Int, dropped: [Int]) {
            self.keyCode = keyCode
            self.kept = kept
            self.dropped = dropped
        }
    }

    /// Colour index → macOS key code (`kVK_*`, as `KeyCap.keyCode`). One index per key.
    public let keyCodes: [Int: UInt16]
    /// Sorted by the index kept. They depend on the physical layout only through the backslash.
    public let duplicates: [Duplicate]
    private let indices: [UInt16: Int]

    /// One side of the space bar: the indices whose value is one of `values`, sorted, light the
    /// drawing's `keyCodes` in that order, only when there are exactly as many.
    struct Slots {
        let values: Set<UInt32>
        let keyCodes: [UInt16]
    }

    /// Left of the space bar: LCtrl, LAlt, LGUI → ⌃ ⌥ ⌘. Right: Fn, RCtrl, RAlt, RGUI (any three)
    /// → right ⌘, Fn, right ⌃.
    static let bottomRowSlots = [
        Slots(values: [0x0001_0000, 0x0004_0000, 0x0008_0000], keyCodes: [0x3B, 0x3A, 0x37]),
        Slots(values: [0x0D00_0000, 0x0010_0000, 0x0040_0000, 0x0080_0000], keyCodes: [0x36, 0x3F, 0x3E]),
    ]

    /// `kVK_ANSI_Backslash`: ANSI draws it on row 2 (beside «]»), ISO on row 3 (beside Intro).
    static let backslashKeyCode: UInt16 = 0x2A

    static func preferredRow(of keyCode: UInt16, physical: PhysicalLayout) -> Int? {
        guard keyCode == backslashKeyCode else { return nil }
        return physical == .ansi ? 2 : 3
    }

    /// The map for a drawing of `physical` keys; `nil` unless `data` is 504 bytes.
    public static func parse(_ data: [UInt8], physical: PhysicalLayout) -> KeyIndexMap? {
        guard data.count == byteCount else { return nil }
        let values = (0..<PerKeyColors.count).map { index in
            data[4 * index ..< 4 * index + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        }
        var codes: [Int: UInt16] = [:]
        for (index, value) in values.enumerated() {
            if let code = keyCode(for: value, physical: physical) { codes[index] = code }
        }
        for slots in bottomRowSlots {
            let found = values.indices.filter { slots.values.contains(values[$0]) }
            guard found.count == slots.keyCodes.count else { continue }  // by function, as above
            for (index, code) in zip(found, slots.keyCodes) { codes[index] = code }
        }

        var byCode: [UInt16: [Int]] = [:]
        for index in codes.keys.sorted() { byCode[codes[index]!, default: []].append(index) }
        var indices: [UInt16: Int] = [:]
        var duplicates: [Duplicate] = []
        for (code, list) in byCode {
            let row = preferredRow(of: code, physical: physical)
            let kept = list.first { row != nil && $0 % 6 == row } ?? list[0]
            indices[code] = kept
            if list.count > 1 { duplicates.append(Duplicate(keyCode: code, kept: kept, dropped: list.filter { $0 != kept })) }
        }
        return KeyIndexMap(keyCodes: Dictionary(uniqueKeysWithValues: indices.map { ($0.value, $0.key) }),
                           duplicates: duplicates.sorted { $0.kept < $1.kept }, indices: indices)
    }

    /// The colour index of the key with `keyCode`, if the keyboard has it.
    public func index(of keyCode: UInt16) -> Int? { indices[keyCode] }

    /// The key code of one keymap value by its function, or `nil` (see the type's rules). The
    /// bottom-row modifiers may then move by place (`parse`).
    public static func keyCode(for value: UInt32, physical: PhysicalLayout) -> UInt16? {
        if value == 0x0D00_0000 { return HIDUsageMap.fnKeyCode }
        let type = value >> 24
        let modifiers = UInt8((value >> 16) & 0xFF)
        let high = (value >> 8) & 0xFF
        let usage = UInt8(value & 0xFF)
        guard type == 0, high == 0 else { return nil }
        switch (modifiers, usage) {
        case (0, 0): return nil
        case (0, _): return HIDUsageMap.keyCode(forUsage: usage, physical: physical)
        case (_, 0): return HIDUsageMap.keyCode(forModifier: modifiers)
        default: return nil
        }
    }

    /// For `estado.txt`, once per connection: «leído», then each key more than one index gives,
    /// with the index painted in each physical layout. `nil` unless `keymap` is 504 bytes.
    public static func note(for keymap: [UInt8]) -> String? {
        let maps = PhysicalLayout.allCases.compactMap { physical in
            parse(keymap, physical: physical).map { (physical, $0) }
        }
        guard maps.count == PhysicalLayout.allCases.count else { return nil }
        // The same indices, whatever code each layout gives them, in order of the lowest index.
        var groups: [[Int]: [(PhysicalLayout, Duplicate)]] = [:]
        for (physical, map) in maps {
            for duplicate in map.duplicates {
                groups[([duplicate.kept] + duplicate.dropped).sorted(), default: []].append((physical, duplicate))
            }
        }
        let notes = groups.keys.sorted { $0.lexicographicallyPrecedes($1) }.map { all -> String in
            let entries = groups[all]!
            let listed = Localization.list(all.map(String.init))
            let code = TextFormat.format("0x%02X", [entries[0].1.keyCode])
            let kept = Set(entries.map(\.1.kept))
            // One entry per physical layout, so one or two.
            let painted = if kept.count == 1 && entries.count == maps.count {
                tr("se pinta el %ld", entries[0].1.kept)
            } else if entries.count == 1 {
                tr("se pinta el %ld en %@", entries[0].1.kept, entries[0].0.rawValue.uppercased())
            } else {
                tr("se pinta el %1$ld en %2$@ y el %3$ld en %4$@", entries[0].1.kept, entries[0].0.rawValue.uppercased(),
                   entries[1].1.kept, entries[1].0.rawValue.uppercased())
            }
            return tr("los índices %1$@ son la misma tecla (código %2$@); %3$@", listed, code, painted)
        }
        return ([tr("leído")] + notes).joined(separator: "; ")
    }
}
