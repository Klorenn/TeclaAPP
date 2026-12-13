/// One effect's stored values, ready for display (clamped to 0…9 and 0…4).
public struct EffectLevels: Equatable, Sendable {
    public let brightness: Int
    public let speed: Int
    public let multicolor: Bool
    /// The single colour (slot `nibble` of the effect's palette group), when the palette was read.
    public let color: KeyColor?

    public init(brightness: Int, speed: Int, multicolor: Bool, color: KeyColor?) {
        self.brightness = brightness
        self.speed = speed
        self.multicolor = multicolor
        self.color = color
    }
}

/// The lighting block as shown in the menu bar and the «Iluminación» pane. Parsing goes through
/// `LightingSettings.parse` (the table is found by its marker); brightness and speed are clamped
/// for display to 0…9 and 0…4.
public struct LightingSummary: Equatable, Sendable {
    public let effect: Int
    /// The name in Spanish, the same in every language: it goes into a backup's `settings.json`.
    /// For display, `name(for: effect)`.
    public let effectName: String
    public let brightness: Int
    public let speed: Int
    public let multicolor: Bool
    /// The current single colour, if known (the palette was read and the effect is not multicolour).
    public let color: KeyColor?
    /// Stored values of every listed effect with levels, by effect number.
    public let levels: [Int: EffectLevels]

    public init(effect: Int, effectName: String, brightness: Int, speed: Int, multicolor: Bool = false,
                color: KeyColor? = nil, levels: [Int: EffectLevels] = [:]) {
        self.effect = effect
        self.effectName = effectName
        self.brightness = brightness
        self.speed = speed
        self.multicolor = multicolor
        self.color = color
        self.levels = levels
    }

    /// `palette`: the palettes block (receiver, 490 bytes) or the cable palette (483), for the
    /// single colour of each effect.
    public static func parse(_ block: [UInt8], palette: [UInt8]? = nil) -> LightingSummary? {
        guard let settings = LightingSettings.parse(block) else { return nil }
        var levels: [Int: EffectLevels] = [:]
        for effect in knownEffects where !LightingSettings.modesWithoutLevels.contains(effect) {
            guard let entry = LightingSettings.entry(of: effect, in: block) else { continue }
            let stored = block[entry.speed]
            let slot = Int(stored & 0x0F)
            let multicolor = slot == LightingSettings.multicolorNibble
            levels[effect] = EffectLevels(
                brightness: displayBrightness(Int(block[entry.brightness])), speed: displaySpeed(Int(stored >> 4)),
                multicolor: multicolor,
                color: multicolor ? nil : palette.flatMap { LightingSettings.storedColor(in: $0, mode: effect, slot: slot) })
        }
        return LightingSummary(
            effect: settings.mode, effectName: Localization.withLanguage(.es) { name(for: settings.mode) },
            brightness: displayBrightness(settings.brightness), speed: displaySpeed(settings.speed),
            multicolor: settings.multicolor, color: settings.multicolor ? nil : levels[settings.mode]?.color,
            levels: levels)
    }

    static func displayBrightness(_ value: Int) -> Int { min(max(value, 0), LightingSettings.maxBrightness) }
    static func displaySpeed(_ value: Int) -> Int { min(max(value, 0), LightingSettings.maxSpeed) }

    // MARK: - Effects

    /// The F99 Pro's effects in the HUB's menu order (PCH §7.2; also the F75, F87, F87 Pro and
    /// F99), then «Apagado» (mode 0, PCH §7.3). The one table for the view and the simulator.
    public static let knownEffects: [Int] = [277, 1, 2, 3, 4, 5, 7, 8, 10, 11, 12, 13, 15, 16, 17, 0]

    /// Effects whose colour the HUB hides (PCH §7.4c, without 275, which the F99 Pro lacks).
    public static let colorHiddenEffects: Set<Int> = [3, 15, 16, 17]

    /// The name in `Localization.current`, or «Efecto N» for a number outside the table.
    public static func name(for effect: Int) -> String {
        switch effect {
        case 277: tr("Personalizado")
        case 1: tr("Estático")
        case 2: tr("Respiración")
        case 3: tr("Arcoíris de ensueño")
        case 4: tr("Disparo instantáneo")
        case 5: tr("Lluvia")
        case 7: tr("Ondas al pulsar")
        case 8: tr("Cielo estrellado")
        case 10: tr("Corriente")
        case 11: tr("A la deriva")
        case 12: tr("Sombra que sigue")
        case 13: tr("Onda brillante")
        case 15: tr("Molino giratorio")
        case 16: tr("Cascada de colores")
        case 17: tr("Flor que se abre")
        case 0: tr("Apagado")
        default: tr("Efecto %ld", effect)
        }
    }
}
