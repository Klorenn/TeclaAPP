import Foundation

/// An LED colour, 0…255 per channel.
public struct KeyColor: Hashable, Sendable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    public static let black = KeyColor(r: 0, g: 0, b: 0)
}

/// Imitates on screen the keyboard's lighting effects (numbers and names of `LightingSummary`),
/// so the drawing can show an effect without sending anything. A pure function of its inputs.
///
/// Brightness 0…9 and speed 0…4 come from the official software; they are checked against the
/// keyboard in Task 8. Effects without a simulation of their own are drawn as a fixed colour.
public enum EffectSimulator {
    public static let maxBrightness = 9
    public static let maxSpeed = 4

    /// «Reactivo»: keys stay dark until pressed (clicked, in the drawing).
    public static let reactiveEffect = 12

    /// Effects with a simulation of their own. Any other number is drawn like «Estático».
    public static let simulatedEffects: Set<Int> = [1, 2, 3, 4, 5, 6, 7, 8, 10, 11, reactiveEffect, 13, 15, 16, 17]

    /// Whether the drawing changes over time. «Reactivo» only moves after a click
    /// (`pressedColor`), so it does not count.
    public static func isAnimated(_ effect: Int) -> Bool {
        simulatedEffects.contains(effect) && effect != 1 && effect != reactiveEffect
    }

    public static func color(effect: Int, keyIndex: Int, key: KeyCap, time: Double, brightness: Int,
                             speed: Int, base: KeyColor, multicolor: Bool) -> KeyColor {
        let level = Double(clamp(brightness, maxBrightness)) / Double(maxBrightness)
        guard level > 0 else { return .black }
        // Kept finite and bounded so the slot arithmetic below can never trap.
        let t = time.isFinite ? time.truncatingRemainder(dividingBy: 1_000_000_000) : 0
        let light = simulate(effect, keyIndex, center(of: key), t, rate(speed), base, multicolor)
        return light.color.scaled(by: light.intensity * level)
    }

    /// How long a clicked key stays lit with «Reactivo», in seconds (shorter when faster).
    public static func reactiveDuration(speed: Int) -> Double {
        1.6 - 0.25 * Double(clamp(speed, maxSpeed))
    }

    /// «Reactivo»: the colour of a key clicked `elapsed` seconds ago, fading to black.
    public static func pressedColor(keyIndex: Int, key: KeyCap, elapsed: Double, brightness: Int, speed: Int,
                                    base: KeyColor, multicolor: Bool) -> KeyColor {
        let duration = reactiveDuration(speed: speed)
        guard elapsed >= 0, elapsed < duration else { return .black }
        let still = color(effect: 1, keyIndex: keyIndex, key: key, time: 0, brightness: brightness,
                          speed: speed, base: base, multicolor: multicolor)
        return still.scaled(by: 1 - elapsed / duration)
    }

    // MARK: - Effects

    private struct Light {
        var color: KeyColor
        var intensity: Double
    }

    /// Size of the drawing, in key units, and its centre.
    private static let boardWidth = 19.25
    private static let boardHeight = 6.0
    private static let centre = (x: 9.625, y: 3.0)

    private static func simulate(_ effect: Int, _ index: Int, _ p: (x: Double, y: Double), _ t: Double,
                                 _ rate: Double, _ base: KeyColor, _ multicolor: Bool) -> Light {
        func tint(_ hue: Double) -> KeyColor { multicolor ? rainbow(hue) : base }
        switch effect {
        case 2:  // Respiración: the whole board fades in and out; a new hue each breath.
            let phase = t * rate * 0.5
            return Light(color: tint(fraction(floor(phase) * 0.15)), intensity: 0.5 - 0.5 * cos(2 * .pi * phase))
        case 3:  // Espectro: the whole board cycles through the rainbow.
            return Light(color: rainbow(fraction(t * rate * 0.15)), intensity: 1)
        case 4:  // Onda por filas: a wave sweeps left to right, each row a little behind.
            let phase = fraction(p.x / boardWidth + p.y * 0.06 - t * rate * 0.35)
            return Light(color: tint(phase), intensity: multicolor ? 1 : band(phase))
        case 5:  // Gotas: random keys light up and fade.
            let cycle = t * rate * 0.8 + noise(index, 1)
            let slot = Int(floor(cycle))
            let lit = noise(index, slot, 2) < 0.22
            let fade = 1 - fraction(cycle)
            return Light(color: tint(noise(index, slot, 3)), intensity: lit ? fade * fade : 0)
        case 6:  // Onda lenta: a slow, soft gradient drifting across the board.
            let phase = fraction(p.x / boardWidth * 0.8 + p.y / boardHeight * 0.2 - t * rate * 0.08)
            return Light(color: tint(phase), intensity: multicolor ? 1 : 0.35 + 0.65 * wave(phase))
        case 7:  // Ondas: rings spreading from the centre.
            let distance = hypot(p.x - centre.x, p.y - centre.y)
            let ring = pow(wave(distance / 5 - t * rate * 0.6), 4)
            return Light(color: tint(fraction(distance / 14 - t * rate * 0.1)), intensity: 0.1 + 0.9 * ring)
        case 8:  // Destellos: keys twinkle over a dim background.
            let cycle = t * rate * 1.2 + noise(index, 4)
            let slot = Int(floor(cycle))
            let lit = noise(index, slot, 5) < 0.28
            let glow = sin(.pi * fraction(cycle))
            return Light(color: tint(noise(index, slot, 6)), intensity: lit ? max(0.12, glow) : 0.12)
        case 10:  // Serpiente: a short trail running row by row, back and forth.
            let rowLength = 20.0
            let track = rowLength * boardHeight
            let row = floor(p.y)
            let along = row * rowLength + (Int(row) % 2 == 1 ? boardWidth - p.x : p.x)
            let head = fraction(t * rate * 0.08) * track
            let behind = (head - along).truncatingRemainder(dividingBy: track)
            let distance = behind < 0 ? behind + track : behind
            return Light(color: tint(along / track), intensity: distance < 5 ? 1 - distance / 5 : 0)
        case 11:  // Corriente: diagonal streams flowing to the right.
            let phase = fraction((p.x + p.y * 1.5) / 8 - t * rate * 0.5)
            return Light(color: tint(fraction(p.x / boardWidth + t * rate * 0.1)),
                         intensity: 0.15 + 0.85 * pow(wave(phase), 3))
        case reactiveEffect:  // Dark until a key is pressed (see `pressedColor`).
            return Light(color: base, intensity: 0)
        case 13:  // Onda central: waves leaving the middle column towards both sides.
            let phase = fraction(abs(p.x - centre.x) / 10 - t * rate * 0.4)
            return Light(color: tint(phase), intensity: multicolor ? 1 : band(phase))
        case 15:  // Rueda arcoíris: a wheel turning around the centre.
            let angle = atan2((p.y - centre.y) * 2.5, p.x - centre.x) / (2 * .pi)
            let blades = band(fraction(angle * 3 - t * rate * 0.3))
            return Light(color: tint(fraction(angle + t * rate * 0.2)), intensity: multicolor ? 1 : blades)
        case 16:  // Cascada: colour falling from the top row to the bottom one.
            let phase = fraction(p.y / boardHeight * 0.9 + p.x / boardWidth * 0.3 - t * rate * 0.35)
            return Light(color: tint(phase), intensity: multicolor ? 1 : band(phase))
        case 17:  // Parpadeo: the whole board blinks; a new hue each time.
            let cycle = t * rate * 0.8
            return Light(color: tint(fraction(floor(cycle) * 0.13)), intensity: fraction(cycle) < 0.5 ? 1 : 0)
        default:  // Estático, and every effect without its own simulation.
            return Light(color: tint(p.x / boardWidth), intensity: 1)
        }
    }

    // MARK: - Helpers

    private static func clamp(_ value: Int, _ max: Int) -> Int { Swift.min(Swift.max(value, 0), max) }

    /// Cycles per second-ish factor for speed 0…4 (0,3…1,5).
    private static func rate(_ speed: Int) -> Double { 0.3 + 0.3 * Double(clamp(speed, maxSpeed)) }

    private static func center(of key: KeyCap) -> (x: Double, y: Double) {
        (key.x + key.width / 2, Double(key.row) + (key.tall ? 1 : 0.5))
    }

    private static func fraction(_ value: Double) -> Double { value - floor(value) }

    /// 1 at whole phases, 0 half-way.
    private static func wave(_ phase: Double) -> Double { 0.5 + 0.5 * cos(2 * .pi * phase) }

    /// A bright band with a dim floor, for single-colour waves.
    private static func band(_ phase: Double) -> Double { 0.12 + 0.88 * pow(wave(phase), 2) }

    /// Fully saturated hue 0…1.
    private static func rainbow(_ hue: Double) -> KeyColor {
        let h = fraction(hue) * 6
        let x = 1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)
        let (r, g, b): (Double, Double, Double) = switch Int(h) {
        case 0: (1, x, 0)
        case 1: (x, 1, 0)
        case 2: (0, 1, x)
        case 3: (0, x, 1)
        case 4: (x, 0, 1)
        default: (1, 0, x)
        }
        return KeyColor(r: UInt8((r * 255).rounded()), g: UInt8((g * 255).rounded()), b: UInt8((b * 255).rounded()))
    }

    /// Deterministic pseudo-random number in 0..<1.
    private static func noise(_ a: Int, _ b: Int = 0, _ c: Int = 0) -> Double {
        var h = UInt64(bitPattern: Int64(a)) &* 0x9E37_79B9_7F4A_7C15
        h ^= UInt64(bitPattern: Int64(b)) &* 0xC2B2_AE3D_27D4_EB4F
        h ^= UInt64(bitPattern: Int64(c)) &* 0x1656_67B1_9E37_79F9
        h ^= h >> 33
        h &*= 0xFF51_AFD7_ED55_8CCD
        h ^= h >> 33
        h &*= 0xC4CE_B9FE_1A85_EC53
        h ^= h >> 33
        return Double(h >> 11) / Double(UInt64(1) << 53)
    }
}

extension KeyColor {
    /// Each channel times `factor` (clamped to 0…1), rounded.
    func scaled(by factor: Double) -> KeyColor {
        let f = Swift.min(Swift.max(factor, 0), 1)
        func channel(_ c: UInt8) -> UInt8 { UInt8((Double(c) * f).rounded()) }
        return KeyColor(r: channel(r), g: channel(g), b: channel(b))
    }
}
