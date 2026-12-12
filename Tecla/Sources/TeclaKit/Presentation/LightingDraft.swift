/// What the «Iluminación» controls hold. The drawing and the preview use it; only «Aplicar»
/// saves it on the keyboard, by cable, and only what it writes counts as a change.
public struct LightingDraft: Equatable, Sendable {
    public var effect: Int
    /// As the slider shows it, 0…9.
    public var brightness: Int
    /// As the slider shows it, 0…4.
    public var speed: Int
    public var color: KeyColor
    public var multicolor: Bool

    public static let defaultColor = KeyColor(r: 255, g: 0, b: 0)

    public init(effect: Int, brightness: Int, speed: Int, color: KeyColor, multicolor: Bool) {
        self.effect = effect
        self.brightness = brightness
        self.speed = speed
        self.color = color
        self.multicolor = multicolor
    }

    /// The saved values (levels shown clamped to 0…9 and 0…4); red when the colour is not known
    /// (multicolour, or no palette read). With no summary yet, an example (a still rainbow).
    public init(saved: LightingSummary?) {
        self.init(effect: saved?.effect ?? 1,
                  brightness: Self.clampBrightness(saved?.brightness ?? EffectSimulator.maxBrightness),
                  speed: Self.clampSpeed(saved?.speed ?? 2),
                  color: saved?.color ?? Self.defaultColor,
                  multicolor: saved?.multicolor ?? true)
    }

    /// Picks `effect` with the brightness, speed and colour the keyboard keeps for it, so that
    /// choosing an effect alone changes nothing else; values carry over when they are not known.
    public mutating func select(_ effect: Int, saved: LightingSummary?) {
        self.effect = effect
        guard let levels = saved?.levels[effect] else { return }
        brightness = Self.clampBrightness(levels.brightness)
        speed = Self.clampSpeed(levels.speed)
        multicolor = levels.multicolor
        if let stored = levels.color { color = stored }
    }

    /// Brightness and speed mean nothing for «Apagado» and «Personalizado»; speed neither for «Estático».
    public var usesBrightness: Bool { !LightingSettings.modesWithoutLevels.contains(effect) }
    public var usesSpeed: Bool { usesBrightness && effect != 1 }
    /// The HUB hides the colour of these effects (PCH §7.4c).
    public var showsColor: Bool { !LightingSummary.colorHiddenEffects.contains(effect) }
    /// «Apagado» and «Personalizado» keep no colour of their own: only bytes 9–10 are written.
    public var savesColor: Bool { showsColor && usesBrightness }

    /// Every value as the controls show it.
    public var settings: LightingSettings {
        LightingSettings(mode: effect, brightness: brightness, speed: speed, multicolor: multicolor)
    }

    /// The colour «Aplicar» writes to the palette: only a single colour the effect keeps.
    public var colorToSave: KeyColor? { savesColor && !multicolor ? color : nil }

    /// «Personalizado»: each key keeps its own colour, painted on the drawing.
    public var isCustom: Bool { effect == LightingSettings.customMode }

    /// What «Aplicar» writes to the lighting block. A level whose slider still shows what the
    /// keyboard stores for the effect is `nil`, so the keyboard keeps its byte as it is (even out
    /// of range); a level the user moved is given. Modes without levels write only the mode.
    public func change(saved: LightingSummary?) -> LightingChange {
        guard usesBrightness else { return LightingChange(mode: effect, brightness: nil, speed: nil, multicolor: false) }
        let stored = Self.stored(effect, in: saved)
        return LightingChange(mode: effect,
                              brightness: stored?.brightness == brightness ? nil : brightness,
                              speed: stored?.speed == speed ? nil : speed,
                              multicolor: multicolor)
    }

    /// Whether «Aplicar» has something to save, judged by what it would write. On
    /// «Personalizado» only the effect and the key colours count (the firmware ignores brightness
    /// and speed there, and the colour chosen is only for painting). On «Apagado» only the effect.
    /// On any other effect, the effect, a level moved, multicolour, and the single colour that
    /// would be written; never the key colours.
    public static func hasChanges(_ draft: LightingDraft, saved: LightingSummary?, perKey: PerKeyColors,
                                  savedPerKey: PerKeyColors?) -> Bool {
        if draft.isCustom { return draft.effect != saved?.effect || perKey != (savedPerKey ?? .black) }
        guard let saved else { return draft != LightingDraft(saved: nil) }
        guard draft.effect == saved.effect else { return true }
        guard draft.usesBrightness else { return false }
        let change = draft.change(saved: saved)
        guard change.brightness == nil, change.speed == nil else { return true }
        let stored = stored(draft.effect, in: saved)
        guard draft.multicolor == stored?.multicolor else { return true }
        return draft.colorToSave.map { $0 != stored?.color } ?? false
    }

    /// The levels the keyboard keeps for `effect`: its entry in `levels`, or, for the saved
    /// effect of a summary without them, the summary's own values.
    private static func stored(_ effect: Int, in saved: LightingSummary?) -> EffectLevels? {
        guard let saved else { return nil }
        if let levels = saved.levels[effect] { return levels }
        guard saved.effect == effect else { return nil }
        return EffectLevels(brightness: saved.brightness, speed: saved.speed, multicolor: saved.multicolor,
                            color: saved.color)
    }

    private static func clampBrightness(_ value: Int) -> Int { min(max(value, 0), EffectSimulator.maxBrightness) }
    private static func clampSpeed(_ value: Int) -> Int { min(max(value, 0), EffectSimulator.maxSpeed) }
}
