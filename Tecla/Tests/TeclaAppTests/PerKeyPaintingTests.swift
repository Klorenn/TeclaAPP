import Foundation
import Testing
@testable import TeclaApp
import TeclaKit

/// A file of `docs/datos-reales/` (empty if missing, so the tests fail visibly).
func realData(_ name: String) -> [UInt8] {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    return (try? Data(contentsOf: root.appendingPathComponent("docs/datos-reales/\(name)"))).map { Array($0) } ?? []
}

private let blue = KeyColor(r: 0, g: 0, b: 255)
private let red = KeyColor(r: 255, g: 0, b: 0)

private func realColors() throws -> PerKeyColors {
    try #require(PerKeyColors.parse(realData("f99pro-receptor-perkey.bin")))
}

private func realMap(_ physical: PhysicalLayout) throws -> KeyIndexMap {
    try #require(KeyIndexMap.parse(realData("f99pro-receptor-keymap0.bin"), physical: physical))
}

private func key(_ label: String, row: Int, in keys: [KeyCap]) throws -> KeyCap {
    try #require(keys.first { $0.label == label && $0.row == row })
}

/// The drawing shows the real vector: WASD and the arrows blue, every other key black, and no
/// key dimmed (every drawn key has an index, the bottom-row modifiers by their place).
@Test func drawnColoursFollowTheKeymap() throws {
    for physical in PhysicalLayout.allCases {
        let keys = KeyboardLayout.keys(for: .f99Pro, physical: physical)
        let drawn = PerKeyDraft(colors: try realColors()).drawnColors(keys, map: try realMap(physical))
        #expect(drawn.count == keys.count, "\(physical)")
        let lit = Set(drawn.filter { $0.value == blue }.map { keys[$0.key].label })
        #expect(lit == ["A", "W", "S", "D", "←", "↑", "↓", "→"], "\(physical)")
        #expect(drawn.values.allSatisfy { $0 == blue || $0 == .black })
        let missing = keys.indices.filter { drawn[$0] == nil }.map { keys[$0].label }
        #expect(missing.isEmpty, "\(missing) \(physical)")
    }
    // No keymap yet: nothing to show and nothing to paint.
    #expect(PerKeyDraft(colors: try realColors()).drawnColors(KeyboardLayout.keys(for: .f99Pro, physical: .ansi),
                                                             map: nil).isEmpty)
}

/// «Pintar» puts the chosen colour on the key's own index, «Borrar» puts black; a key without
/// an index, or no keymap at all, changes nothing.
@Test func paintAndEraseOneKey() throws {
    let keys = KeyboardLayout.keys(for: .f99Pro, physical: .iso)
    let map = try realMap(.iso)
    var draft = PerKeyDraft(colors: try realColors())
    draft.apply(.paint, color: red, to: try key("Esc", row: 0, in: keys), map: map)
    #expect(draft.colors[0] == red)
    draft.apply(.erase, color: red, to: try key("A", row: 3, in: keys), map: map)
    #expect(draft.colors[9] == .black)
    draft.apply(.paint, color: red, to: try key("<", row: 4, in: keys), map: map)
    #expect(draft.colors[76] == red)
    var expected = try realColors().with(index: 0, color: red).with(index: 9, color: .black).with(index: 76, color: red)
    #expect(draft.colors == expected)

    // A key the keymap lacks (Help, kVK 0x72), one with no code, or no keymap: nothing changes.
    draft.apply(.paint, color: red, to: KeyCap(label: "Help", x: 0, row: 0, keyCode: 0x72), map: map)
    draft.apply(.paint, color: red, to: KeyCap(label: "?", x: 0, row: 0), map: map)
    draft.apply(.paint, color: red, to: try key("F1", row: 0, in: keys), map: nil)
    #expect(draft.colors == expected)

    // Painting a key the colour it already has is not a toggle (unlike the HUB).
    draft.apply(.paint, color: red, to: try key("Esc", row: 0, in: keys), map: map)
    #expect(draft.colors[0] == red)
    #expect(PerKeyDraft.index(of: try key("Fn", row: 5, in: keys), in: map) == 59)
    // The right ⌘ lights the right Alt's index, in that place.
    let rightCommand = try #require(keys.first { $0.keyCode == 0x36 })
    draft.apply(.paint, color: red, to: rightCommand, map: map)
    expected = expected.with(index: 53, color: red)
    #expect(draft.colors == expected)
}

/// «Pintar todas» paints every drawn key and nothing else (98 keys on ANSI, 99 on ISO);
/// «Apagar todas» turns off the 126 indices, drawn or not.
@Test func paintAllAndTurnOffAll() throws {
    for (physical, count) in [(PhysicalLayout.ansi, 98), (.iso, 99)] {
        let keys = KeyboardLayout.keys(for: .f99Pro, physical: physical)
        let map = try realMap(physical)
        // 70 (JIS «ろ») and 120 (no key) are never drawn.
        var draft = PerKeyDraft(colors: try realColors().with(index: 70, color: blue).with(index: 120, color: blue))
        draft.paintAll(keys, color: red, map: map)
        let painted = Set(keys.compactMap { PerKeyDraft.index(of: $0, in: map) })
        #expect(painted.count == count, "\(physical)")
        for index in 0..<126 {
            let expected = painted.contains(index) ? red : index == 70 || index == 120 ? blue : .black
            #expect(draft.colors[index] == expected, "índice \(index) \(physical)")
        }
        draft.turnOffAll()
        #expect(draft.colors == .black)
    }
}

/// «Aplicar» on «Personalizado» saves when the effect or a key colour differs from the keyboard,
/// not when only the colour picker, brightness, speed or «Multicolor» moved.
@Test func customHasChangesOnlyForModeOrColours() throws {
    let saved = LightingSummary(effect: 277, effectName: "Personalizado", brightness: 0, speed: 0)
    let colors = try realColors()
    var draft = LightingDraft(saved: saved)
    draft.color = red
    draft.multicolor.toggle()
    draft.brightness = 3
    #expect(!LightingDraft.hasChanges(draft, saved: saved, perKey: colors, savedPerKey: colors))
    #expect(LightingDraft.hasChanges(draft, saved: saved, perKey: colors.with(index: 0, color: red), savedPerKey: colors))

    let wave = LightingSummary(effect: 13, effectName: "Onda brillante", brightness: 9, speed: 3, multicolor: true)
    var custom = LightingDraft(saved: wave)
    #expect(!LightingDraft.hasChanges(custom, saved: wave, perKey: colors, savedPerKey: colors))
    custom.select(277, saved: wave)
    #expect(LightingDraft.hasChanges(custom, saved: wave, perKey: colors, savedPerKey: colors))
    // Other effects: any control counts, and per-key colours do not.
    var still = LightingDraft(saved: wave)
    #expect(!LightingDraft.hasChanges(still, saved: wave, perKey: .black, savedPerKey: colors))
    still.brightness = 2
    #expect(LightingDraft.hasChanges(still, saved: wave, perKey: colors, savedPerKey: colors))
    #expect(LightingDraft(saved: saved).isCustom && !LightingDraft(saved: wave).isCustom)
}

// The drawing of the keyboard is the Mac's window (`KeyboardCanvas`).
#if canImport(SwiftUI)
/// A drag paints every key it crosses, even when the pointer jumps several keys between two
/// samples; outside the keys it paints nothing.
@Test func dragCrossesEveryKeyOnItsWay() throws {
    let keys = KeyboardLayout.keys(for: .f99Pro, physical: .ansi)
    let geometry = KeyboardGeometry(size: CGSize(width: 900, height: 400))
    func centre(_ label: String, row: Int) throws -> CGPoint {
        let index = try #require(keys.firstIndex { $0.label == label && $0.row == row })
        let rect = geometry.parts(of: keys[index])[0]
        return CGPoint(x: rect.midX, y: rect.midY)
    }
    let crossed = geometry.keyIndices(from: try centre("A", row: 3), to: try centre("G", row: 3), in: keys)
    #expect(crossed.map { keys[$0].label } == ["A", "S", "D", "F", "G"])
    let diagonal = geometry.keyIndices(from: try centre("Q", row: 2), to: try centre("X", row: 4), in: keys)
    #expect(diagonal.first.map { keys[$0].label } == "Q" && diagonal.last.map { keys[$0].label } == "X")
    #expect(Set(diagonal).count == diagonal.count)
    let single = geometry.keyIndices(from: try centre("Esc", row: 0), to: try centre("Esc", row: 0), in: keys)
    #expect(single.map { keys[$0].label } == ["Esc"])
    #expect(geometry.keyIndices(from: .zero, to: CGPoint(x: 1, y: 1), in: keys).isEmpty)
}
#endif
