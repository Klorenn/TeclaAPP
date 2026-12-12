/// The per-key colours of «Personalizado» (mode 277) as the keyboard stores them (0x86 / 0x06,
/// PCH §8, CPT §1.1): 126 colours in 378 bytes of planes, R[126] then G[126] then B[126]. Index
/// `i` is the key at index `i` of the keyboard's own keymap (`KeyIndexMap`).
public struct PerKeyColors: Equatable, Sendable {
    public static let count = 126
    public static let byteCount = 3 * count

    /// Always `count` colours.
    public let colors: [KeyColor]

    private init(colors: [KeyColor]) {
        self.colors = colors
    }

    /// Every key off.
    public static let black = PerKeyColors(colors: Array(repeating: .black, count: count))

    /// The colours of a 378-byte block; `nil` for any other length.
    public static func parse(_ bytes: [UInt8]) -> PerKeyColors? {
        guard bytes.count == byteCount else { return nil }
        return PerKeyColors(colors: (0..<count).map {
            KeyColor(r: bytes[$0], g: bytes[count + $0], b: bytes[2 * count + $0])
        })
    }

    /// The 378 bytes, planes R G B.
    public var bytes: [UInt8] { colors.map(\.r) + colors.map(\.g) + colors.map(\.b) }

    /// The colour at `index`; black outside 0…125.
    public subscript(index: Int) -> KeyColor {
        colors.indices.contains(index) ? colors[index] : .black
    }

    /// The same colours with `color` at `index`; unchanged for an index outside 0…125.
    public func with(index: Int, color: KeyColor) -> PerKeyColors {
        guard colors.indices.contains(index) else { return self }
        var changed = colors
        changed[index] = color
        return PerKeyColors(colors: changed)
    }

    /// Indices whose colour is not black, in order.
    public var litIndices: [Int] { colors.indices.filter { colors[$0] != .black } }
}
