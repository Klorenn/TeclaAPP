/// Which key each per-key colour index lights, from the keyboard's own keymap (0x83, layer 0;
/// CPT §2.4): 126 big-endian 32-bit values, and value `i` is the key at colour index `i`. Never a
/// fixed table per model. Read only: Tecla never writes the keymap.
///
/// A value maps to a key only in one of these shapes (CPT §2.5):
/// - `0x000000UU`: HID usage `UU` alone (`HIDUsageMap`);
/// - `0x00MM0000`: exactly one modifier bit `MM`, left or right;
/// - `0x0D000000`: Fn.
///
/// Anything else maps to nothing: 0 (no key), consumer keys (`0x02…`), macros and layers
/// (`0x07…`, `0x03…`), combinations of a modifier and a key, unknown usages. When two indices
/// give the same key, the lowest one keeps it and the others are listed in `duplicates`.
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
    /// Sorted by the index kept. The same for both physical layouts, which only swap the codes
    /// of two different usages (`HIDUsageMap`).
    public let duplicates: [Duplicate]
    private let indices: [UInt16: Int]

    /// The map for a drawing of `physical` keys; `nil` unless `data` is 504 bytes.
    public static func parse(_ data: [UInt8], physical: PhysicalLayout) -> KeyIndexMap? {
        guard data.count == byteCount else { return nil }
        var indices: [UInt16: Int] = [:]
        var dropped: [UInt16: [Int]] = [:]
        for index in 0..<PerKeyColors.count {
            let value = data[4 * index ..< 4 * index + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            guard let code = keyCode(for: value, physical: physical) else { continue }
            if indices[code] == nil { indices[code] = index } else { dropped[code, default: []].append(index) }
        }
        let duplicates = dropped
            .map { Duplicate(keyCode: $0.key, kept: indices[$0.key]!, dropped: $0.value) }
            .sorted { $0.kept < $1.kept }
        return KeyIndexMap(keyCodes: Dictionary(uniqueKeysWithValues: indices.map { ($0.value, $0.key) }),
                           duplicates: duplicates, indices: indices)
    }

    /// The colour index of the key with `keyCode`, if the keyboard has it.
    public func index(of keyCode: UInt16) -> Int? { indices[keyCode] }

    /// The key code of one keymap value, or `nil` (see the type's rules).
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
}
