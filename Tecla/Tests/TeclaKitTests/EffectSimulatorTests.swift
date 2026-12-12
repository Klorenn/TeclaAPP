import Testing
@testable import TeclaKit

private let keyA = KeyCap(label: "A", x: 1.75, row: 3, width: 1, tall: false, keyCode: 0x00)
private let everyEffect = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 32, 99, 277]
private let times = [0.0, 0.37, 1.5, 12.25, 977.125, 800_000_000.5]

private func sample(_ effect: Int, key: KeyCap = keyA, index: Int = 40, time: Double, brightness: Int = 9,
                    speed: Int = 2, base: KeyColor = KeyColor(r: 10, g: 132, b: 255),
                    multicolor: Bool = false) -> KeyColor {
    EffectSimulator.color(effect: effect, keyIndex: index, key: key, time: time, brightness: brightness,
                          speed: speed, base: base, multicolor: multicolor)
}

@Test func staticFullBrightnessIsBase() {
    let base = KeyColor(r: 10, g: 132, b: 255)
    for time in times {
        #expect(sample(1, time: time, brightness: 9, base: base, multicolor: false) == base)
    }
}

@Test func zeroBrightnessIsBlack() {
    let black = KeyColor(r: 0, g: 0, b: 0)
    for effect in everyEffect {
        for time in times {
            #expect(sample(effect, time: time, brightness: 0) == black)
            #expect(sample(effect, time: time, brightness: 0, multicolor: true) == black)
        }
    }
}

@Test func brightnessIsClamped() {
    for effect in everyEffect {
        for time in times {
            for multicolor in [false, true] {
                #expect(sample(effect, time: time, brightness: 15, multicolor: multicolor)
                        == sample(effect, time: time, brightness: 9, multicolor: multicolor))
                #expect(sample(effect, time: time, brightness: -3, multicolor: multicolor)
                        == sample(effect, time: time, brightness: 0, multicolor: multicolor))
            }
        }
    }
}

@Test func speedIsClamped() {
    for effect in everyEffect {
        for time in times {
            #expect(sample(effect, time: time, speed: 9, multicolor: true) == sample(effect, time: time, speed: 4, multicolor: true))
            #expect(sample(effect, time: time, speed: -2, multicolor: true) == sample(effect, time: time, speed: 0, multicolor: true))
        }
    }
}

@Test func simulatorIsPure() {
    let keys = KeyboardLayout.keys(for: .f99Pro, physical: .iso)
    for effect in everyEffect {
        for (index, key) in keys.enumerated() where index % 7 == 0 {
            for time in times {
                #expect(sample(effect, key: key, index: index, time: time, multicolor: true)
                        == sample(effect, key: key, index: index, time: time, multicolor: true))
                #expect(sample(effect, key: key, index: index, time: time)
                        == sample(effect, key: key, index: index, time: time))
            }
        }
    }
}

/// Every effect with its own simulation, except the still ones, changes somewhere over time.
@Test func animatedEffectsMove() {
    let keys = KeyboardLayout.keys(for: .f99Pro, physical: .ansi)
    for effect in EffectSimulator.simulatedEffects where EffectSimulator.isAnimated(effect) {
        let frames = stride(from: 0.0, to: 4.0, by: 0.25).map { time in
            keys.enumerated().map { sample(effect, key: $1, index: $0, time: time, multicolor: true) }
        }
        #expect(Set(frames.map { $0.map { "\($0.r),\($0.g),\($0.b)" }.joined(separator: ";") }).count > 1,
                "efecto \(effect)")
    }
    #expect(!EffectSimulator.isAnimated(0))
    #expect(!EffectSimulator.isAnimated(1))
    #expect(!EffectSimulator.isAnimated(EffectSimulator.reactiveEffect))
    #expect(!EffectSimulator.isAnimated(277))
}

/// The simulator follows the F99 Pro table: every effect but «Personalizado» has its own drawing.
@Test func simulatorUsesTheF99ProTable() {
    #expect(EffectSimulator.simulatedEffects == Set(LightingSummary.knownEffects).subtracting([277]))
    #expect(EffectSimulator.reactiveEffect == 12)
    #expect(LightingSummary.name(for: EffectSimulator.reactiveEffect) == "Sombra que sigue")
}

/// «Apagado» (0) is dark whatever the brightness.
@Test func offIsDark() {
    for time in times {
        #expect(sample(0, time: time) == KeyColor(r: 0, g: 0, b: 0))
        #expect(sample(0, time: time, multicolor: true) == KeyColor(r: 0, g: 0, b: 0))
    }
}

/// Effects without their own simulation are drawn like «Estático» (fixed colour).
@Test func unsimulatedEffectsAreFixedColour() {
    #expect(!EffectSimulator.simulatedEffects.contains(277))
    for effect in [6, 9, 14, 32, 99, 277] {
        for time in times {
            #expect(sample(effect, time: time) == sample(1, time: 0))
            #expect(sample(effect, time: time, multicolor: true) == sample(1, time: 0, multicolor: true))
        }
    }
}

@Test func reactiveKeyLightsAndFades() {
    let base = KeyColor(r: 200, g: 40, b: 10)
    #expect(EffectSimulator.reactiveEffect == 12)
    #expect(sample(EffectSimulator.reactiveEffect, time: 3, base: base) == KeyColor(r: 0, g: 0, b: 0))
    let lit = EffectSimulator.pressedColor(keyIndex: 3, key: keyA, elapsed: 0, brightness: 9, speed: 2,
                                           base: base, multicolor: false)
    #expect(lit == base)
    let duration = EffectSimulator.reactiveDuration(speed: 2)
    let half = EffectSimulator.pressedColor(keyIndex: 3, key: keyA, elapsed: duration / 2, brightness: 9,
                                            speed: 2, base: base, multicolor: false)
    #expect(half.r < base.r && half.r > 0)
    let gone = EffectSimulator.pressedColor(keyIndex: 3, key: keyA, elapsed: duration, brightness: 9,
                                            speed: 2, base: base, multicolor: false)
    #expect(gone == KeyColor(r: 0, g: 0, b: 0))
    #expect(EffectSimulator.reactiveDuration(speed: 4) < EffectSimulator.reactiveDuration(speed: 0))
}

@Test func layoutRowsDoNotOverlap() {
    for physical in PhysicalLayout.allCases {
        let keys = KeyboardLayout.keys(for: .f99Pro, physical: physical)
        #expect(Set(keys.map(\.row)) == Set(0...5), "\(physical)")
        for row in 0...5 {
            var end = 0.0
            for key in keys where key.row == row {
                #expect(key.x >= end - 1e-9, "\(physical) fila \(row): \(key.label)")
                #expect(key.width > 0)
                end = key.x + key.width
            }
            #expect(end <= 23, "\(physical) fila \(row)")
        }
        // A tall key's part in the row below must stay on the board and not overlap that row.
        for tall in keys where tall.tall {
            #expect(tall.height == 2 && tall.row + 1 <= 5, "\(tall.label)")
            guard let lower = tall.lowerPart else {
                Issue.record("\(tall.label) alta sin parte inferior")
                continue
            }
            #expect(lower.width > 0 && lower.x >= tall.x && lower.x + lower.width <= tall.x + tall.width + 1e-9)
            for key in keys where key.row == tall.row + 1 {
                #expect(key.x + key.width <= lower.x + 1e-9 || key.x >= lower.x + lower.width - 1e-9,
                        "\(key.label) bajo \(tall.label)")
            }
        }
    }
}

@Test func isoHasOneMoreKey() {
    let iso = KeyboardLayout.keys(for: .f99Pro, physical: .iso)
    let ansi = KeyboardLayout.keys(for: .f99Pro, physical: .ansi)
    #expect(ansi.count == 98)
    #expect(iso.count == 99)
    #expect(iso.count == ansi.count + 1)
    // Tall keys: numpad «+» and «Intro» in both, plus the ISO Intro (the only L-shaped one).
    #expect(iso.filter(\.tall).count == 3)
    #expect(ansi.filter(\.tall).count == 2)
    let isoL = iso.filter { key in key.lowerPart.map { $0.width < key.width } ?? false }
    #expect(isoL.map(\.label) == ["Intro"])
    #expect(isoL.first?.row == 2)
    #expect(ansi.allSatisfy { key in key.lowerPart.map { $0.width == key.width } ?? true })
    #expect(iso.filter { $0.keyCode == 0x0A }.count == 1)
    #expect(ansi.filter { $0.keyCode == 0x0A }.isEmpty)
}

/// Ruling O: the F99 Pro has the standard 1800 numpad, with «+» (rows 2–3) and «Intro» (rows 4–5)
/// two rows tall and a straight 1 u wide.
@Test func numpadPlusAndIntroSpanTwoRows() {
    for physical in PhysicalLayout.allCases {
        let keys = KeyboardLayout.keys(for: .f99Pro, physical: physical)
        let plus = keys.first { $0.keyCode == 0x45 }
        let enter = keys.first { $0.label == "Intro" && $0.row == 4 }
        #expect(plus?.row == 2 && plus?.x == 18.25 && plus?.width == 1, "\(physical)")
        #expect(plus?.tall == true && plus?.height == 2, "\(physical)")
        #expect(plus?.lowerPart?.x == 18.25 && plus?.lowerPart?.width == 1, "\(physical)")
        #expect(enter?.x == 18.25 && enter?.width == 1 && enter?.keyCode == 0x4C, "\(physical)")  // kVK_ANSI_KeypadEnter
        #expect(enter?.tall == true && enter?.height == 2, "\(physical)")
        #expect(enter?.lowerPart?.x == 18.25 && enter?.lowerPart?.width == 1, "\(physical)")
        #expect(keys.filter { !$0.tall }.allSatisfy { $0.height == 1 && $0.lowerPart == nil })
    }
}

/// macOS gives ISO keyboards `kVK_ISO_Section` (0x0A) on the key left of 1 (º in Spanish) and
/// `kVK_ANSI_Grave` (0x32) on the extra key beside the left ⇧ (`<`): checked with
/// `UCKeyTranslate` on the «Spanish - ISO» and «German» layouts.
@Test func isoSectionKeyIsLeftOfOne() {
    let iso = KeyboardLayout.keys(for: .f99Pro, physical: .iso)
    #expect(iso.first { $0.keyCode == 0x0A }.map { ($0.label, $0.row, $0.x) } ?? ("", -1, -1) == ("º", 1, 0))
    #expect(iso.first { $0.keyCode == 0x32 }.map { ($0.label, $0.row) } ?? ("", -1) == ("<", 4))
    let ansi = KeyboardLayout.keys(for: .f99Pro, physical: .ansi)
    #expect(ansi.first { $0.keyCode == 0x32 }.map { ($0.label, $0.row, $0.x) } ?? ("", -1, -1) == ("`", 1, 0))
}

@Test func noDuplicateKeyCodes() {
    for physical in PhysicalLayout.allCases {
        let codes = KeyboardLayout.keys(for: .f99Pro, physical: physical).compactMap(\.keyCode)
        #expect(Set(codes).count == codes.count, "\(physical)")
    }
}

@Test func onlyF99IsExact() {
    #expect(KeyboardLayout.isApproximate(for: .f99Pro) == false)
    #expect(KeyboardLayout.isApproximate(for: .f99) == false)
    #expect(KeyboardLayout.isApproximate(for: .f75) == true)
    #expect(KeyboardLayout.isApproximate(for: nil) == true)
}
