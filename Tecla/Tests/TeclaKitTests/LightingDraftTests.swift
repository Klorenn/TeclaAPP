import Testing
@testable import TeclaKit

private let red = KeyColor(r: 255, g: 0, b: 0)
private let blue = KeyColor(r: 0, g: 0, b: 255)
private let realPalette = Array(realF99ProReceiverPalettes.prefix(483))

/// The real keyboard: «Onda brillante» (13), brightness 9, speed 3, multicolour; every listed
/// effect with levels stores 9, 3 and multicolour.
private func realSaved() throws -> LightingSummary {
    try #require(LightingSummary.parse(realF99ProBlock, palette: realPalette))
}

/// The real block switched to `mode` with `brightness` and `speedByte` stored for it as they are
/// (even out of range), and `rgb` in slot 0 of its palette group.
private func saved(mode: Int, brightness: UInt8, speedByte: UInt8, rgb: KeyColor = red) throws -> LightingSummary {
    var block = realF99ProBlock
    block[9] = UInt8(mode >> 8)
    block[10] = UInt8(mode & 0xFF)
    if !LightingSettings.modesWithoutLevels.contains(mode) {
        block[58 + 2 * mode - 2] = brightness
        block[58 + 2 * mode - 1] = speedByte
    }
    let palette = LightingSettings.palette(realPalette, settingColor: (rgb.r, rgb.g, rgb.b), mode: mode)
    return try #require(LightingSummary.parse(block, palette: palette))
}

@Test func draftStartsFromTheSavedValues() throws {
    let draft = LightingDraft(saved: try realSaved())
    #expect(draft == LightingDraft(effect: 13, brightness: 9, speed: 3, color: LightingDraft.defaultColor, multicolor: true))
    // No summary yet: an example, a still rainbow.
    let example = LightingDraft(saved: nil)
    #expect(example.effect == 1 && example.brightness == 9 && example.speed == 2 && example.multicolor)
    // Stored levels out of range are shown clamped.
    let high = LightingDraft(saved: try saved(mode: 1, brightness: 12, speedByte: 0x60))
    #expect(high.brightness == 9 && high.speed == 4 && !high.multicolor && high.color == red)
}

/// Choosing an effect loads what the keyboard keeps for it; an effect without levels keeps the
/// values as they were.
@Test func draftSelectLoadsTheEffectsStoredLevels() throws {
    let keyboard = try saved(mode: 1, brightness: 5, speedByte: 0x20, rgb: blue)
    var draft = LightingDraft(saved: keyboard)
    #expect(draft.effect == 1 && draft.brightness == 5 && draft.speed == 2 && !draft.multicolor && draft.color == blue)
    draft.select(13, saved: keyboard)
    #expect(draft.effect == 13 && draft.brightness == 9 && draft.speed == 3 && draft.multicolor && draft.color == blue)
    draft.brightness = 4
    draft.select(0, saved: keyboard)
    #expect(draft.effect == 0 && draft.brightness == 4 && draft.speed == 3 && draft.multicolor)
    draft.select(277, saved: nil)
    #expect(draft.effect == 277 && draft.brightness == 4)
}

@Test func draftWhatEachEffectKeeps() {
    var draft = LightingDraft(effect: 1, brightness: 5, speed: 2, color: blue, multicolor: false)
    #expect(draft.usesBrightness && !draft.usesSpeed && draft.showsColor && draft.savesColor)
    #expect(draft.colorToSave == blue)
    draft.multicolor = true
    #expect(draft.colorToSave == nil)
    draft.multicolor = false
    draft.effect = 2
    #expect(draft.usesSpeed && draft.colorToSave == blue)
    draft.effect = 3  // colour hidden by the HUB
    #expect(!draft.showsColor && !draft.savesColor && draft.colorToSave == nil)
    for effect in [0, 277] {
        draft.effect = effect
        #expect(!draft.usesBrightness && !draft.usesSpeed && !draft.savesColor && draft.colorToSave == nil)
    }
    #expect(draft.isCustom && draft.settings == LightingSettings(mode: 277, brightness: 5, speed: 2, multicolor: false))
}

/// «Apagado» and «Personalizado» write only the mode: levels and colour carried over from another
/// effect are no change, so «Aplicar» is off once the keyboard is on that mode.
@Test func draftChangesOnlyForWhatIsWritten() throws {
    let colors = PerKeyColors.black
    for mode in [0, 277] {
        let keyboard = try saved(mode: mode, brightness: 0, speedByte: 0)
        var draft = LightingDraft(saved: keyboard)
        draft.select(13, saved: keyboard)
        draft.color = blue
        draft.select(mode, saved: keyboard)
        #expect(draft.brightness == 9 && draft.multicolor, "modo \(mode)")
        #expect(!LightingDraft.hasChanges(draft, saved: keyboard, perKey: colors, savedPerKey: colors), "modo \(mode)")
        draft.select(1, saved: keyboard)
        #expect(LightingDraft.hasChanges(draft, saved: keyboard, perKey: colors, savedPerKey: colors), "modo \(mode)")
    }

    // Multicolour: the colour is not written, so picking one alone is no change.
    let wave = try realSaved()
    var draft = LightingDraft(saved: wave)
    draft.color = blue
    #expect(!LightingDraft.hasChanges(draft, saved: wave, perKey: colors, savedPerKey: colors))
    draft.multicolor = false
    #expect(LightingDraft.hasChanges(draft, saved: wave, perKey: colors, savedPerKey: colors))
    draft = LightingDraft(saved: wave)
    draft.brightness = 8
    #expect(LightingDraft.hasChanges(draft, saved: wave, perKey: colors, savedPerKey: colors))
    draft = LightingDraft(saved: wave)
    draft.speed = 1
    #expect(LightingDraft.hasChanges(draft, saved: wave, perKey: colors, savedPerKey: colors))

    // A single colour: another colour is a change, the same one is not.
    let blueStatic = try saved(mode: 1, brightness: 5, speedByte: 0x00, rgb: blue)
    var single = LightingDraft(saved: blueStatic)
    #expect(!LightingDraft.hasChanges(single, saved: blueStatic, perKey: colors, savedPerKey: colors))
    single.color = red
    #expect(LightingDraft.hasChanges(single, saved: blueStatic, perKey: colors, savedPerKey: colors))
    single.color = blue
    #expect(!LightingDraft.hasChanges(single, saved: blueStatic, perKey: colors, savedPerKey: colors))

    // Stored levels out of range, sliders untouched: no change.
    let high = try saved(mode: 1, brightness: 12, speedByte: 0x60)
    #expect(!LightingDraft.hasChanges(LightingDraft(saved: high), saved: high, perKey: colors, savedPerKey: colors))
}

/// What «Aplicar» asks the writer for: a level the user did not move is `nil`, so the keyboard
/// keeps the byte it stores, even out of range; a level moved is written.
@Test func draftChangeKeepsUntouchedLevels() throws {
    let high = try saved(mode: 1, brightness: 12, speedByte: 0x60)
    var draft = LightingDraft(saved: high)
    #expect(draft.change(saved: high) == LightingChange(mode: 1, brightness: nil, speed: nil, multicolor: false))
    draft.color = blue
    #expect(draft.change(saved: high) == LightingChange(mode: 1, brightness: nil, speed: nil, multicolor: false))
    draft.brightness = 3
    #expect(draft.change(saved: high) == LightingChange(mode: 1, brightness: 3, speed: nil, multicolor: false))
    draft.speed = 1
    #expect(draft.change(saved: high) == LightingChange(mode: 1, brightness: 3, speed: 1, multicolor: false))

    // Another effect: compared with that effect's stored levels.
    let wave = try realSaved()
    var other = LightingDraft(saved: wave)
    other.select(2, saved: wave)
    #expect(other.change(saved: wave) == LightingChange(mode: 2, brightness: nil, speed: nil, multicolor: true))
    // No summary: every level is given.
    #expect(other.change(saved: nil) == LightingChange(mode: 2, brightness: 9, speed: 3, multicolor: true))
    // Modes without levels: only the mode.
    other.select(0, saved: wave)
    #expect(other.change(saved: wave) == LightingChange(mode: 0, brightness: nil, speed: nil, multicolor: false))
}
