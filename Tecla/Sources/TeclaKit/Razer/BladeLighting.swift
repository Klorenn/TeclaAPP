/// What the window asks of a Blade's keyboard. The keyboard cannot be read back for its effect or
/// colours, so this is only what Tecla last chose.
public struct BladeLighting: Equatable, Sendable {
    public static let rows = 6
    public static let columns = 16
    public static let maxBrightness = 100
    public static let maxSpeed = 2

    public var effect: BladeEffect
    /// 0…100 %.
    public var brightness: Int
    /// 0…2 (reactive only): 0 is the slowest.
    public var speed: Int
    public var color: KeyColor
    /// Breathing in random colours instead of `color`.
    public var random: Bool
    /// 96 colours, `row * 16 + column`; column 0 has no light.
    public var perKey: [KeyColor]

    public init(effect: BladeEffect = .staticColor, brightness: Int = 100, speed: Int = 0,
                color: KeyColor = KeyColor(r: 0xFF, g: 0xFF, b: 0xFF), random: Bool = false,
                perKey: [KeyColor] = [KeyColor](repeating: .black, count: BladeLighting.rows * BladeLighting.columns)) {
        self.effect = effect
        self.brightness = brightness
        self.speed = speed
        self.color = color
        self.random = random
        self.perKey = perKey
    }

    public var usesSpeed: Bool { effect == .reactive }
    public var showsColor: Bool {
        switch effect {
        case .staticColor, .reactive: true
        case .breathing: !random
        default: false
        }
    }
    public var showsRandom: Bool { effect == .breathing }

    /// 0…100 % as the byte the keyboard takes: `(p * 255 + 50) / 100`.
    public static func byte(forPercent percent: Int) -> UInt8 {
        UInt8((min(max(percent, 0), maxBrightness) * 255 + 50) / 100)
    }

    /// The percent of a brightness byte: `(b * 100 + 127) / 255`.
    public static func percent(forByte byte: UInt8) -> Int { (Int(byte) * 100 + 127) / 255 }
}
