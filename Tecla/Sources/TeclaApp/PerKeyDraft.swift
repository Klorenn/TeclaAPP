import TeclaKit

/// «Personalizado»: the per-key colours being painted, by the keyboard's own indices (0…125).
/// A drawn key finds its index through its key code and the keyboard's keymap (`KeyIndexMap`);
/// a key the keymap lacks cannot be painted.
struct PerKeyDraft: Equatable {
    /// «Pintar» puts the chosen colour; «Borrar» puts black.
    enum Tool: Hashable {
        case paint, erase
    }

    var colors: PerKeyColors

    /// The colour index of `key`, if the keyboard's keymap has it.
    static func index(of key: KeyCap, in map: KeyIndexMap?) -> Int? {
        key.keyCode.flatMap { map?.index(of: $0) }
    }

    /// A click on `key`, or a drag across it: always sets the colour (no toggling).
    mutating func apply(_ tool: Tool, color: KeyColor, to key: KeyCap, map: KeyIndexMap?) {
        guard let index = Self.index(of: key, in: map) else { return }
        colors = colors.with(index: index, color: tool == .paint ? color : .black)
    }

    /// «Pintar todas»: every drawn key the keymap has, so the keyboard looks like the drawing.
    mutating func paintAll(_ keys: [KeyCap], color: KeyColor, map: KeyIndexMap?) {
        for key in keys { apply(.paint, color: color, to: key, map: map) }
    }

    /// «Apagar todas»: the 126 indices black, drawn or not, like the HUB's reset (CPT §3).
    mutating func turnOffAll() {
        colors = .black
    }

    /// The colour of each drawn key that has an index, by its position in `keys`.
    func drawnColors(_ keys: [KeyCap], map: KeyIndexMap?) -> [Int: KeyColor] {
        var drawn: [Int: KeyColor] = [:]
        for (position, key) in keys.enumerated() {
            if let index = Self.index(of: key, in: map) { drawn[position] = colors[index] }
        }
        return drawn
    }
}
