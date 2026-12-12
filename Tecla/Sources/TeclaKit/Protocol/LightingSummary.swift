/// Summary of the 128-byte lighting block (F75 firmware layout) shown in the menu bar.
public struct LightingSummary: Equatable, Sendable {
    public let effect: Int
    public let effectName: String
    public let brightness: Int
    public let speed: Int

    public init(effect: Int, effectName: String, brightness: Int, speed: Int) {
        self.effect = effect
        self.effectName = effectName
        self.brightness = brightness
        self.speed = speed
    }

    public static func parse(_ block: [UInt8]) -> LightingSummary? {
        guard block.count == 128, block[126] == 0x5A, block[127] == 0xA5 else { return nil }
        let effect = Int(block[10])
        var brightness = 0, speed = 0
        if (1...32).contains(effect) {
            brightness = Int(block[58 + 2 * (effect - 1)])
            speed = Int(block[59 + 2 * (effect - 1)] >> 4)
        }
        return LightingSummary(effect: effect, effectName: name(for: effect), brightness: brightness, speed: speed)
    }

    // F75 firmware names; to be verified against hardware.
    private static let names: [Int: String] = [
        1: "Estático", 2: "Respiración", 3: "Espectro", 4: "Onda por filas", 5: "Gotas",
        6: "Onda lenta", 7: "Ondas", 8: "Destellos", 10: "Serpiente", 11: "Corriente",
        12: "Reactivo", 13: "Onda central", 15: "Rueda arcoíris", 16: "Cascada",
        17: "Parpadeo", 32: "Personalizado",
    ]

    /// Effect numbers that have a name, in order (for the effect picker).
    public static let knownEffects: [Int] = names.keys.sorted()

    public static func name(for effect: Int) -> String { names[effect] ?? "Efecto \(effect)" }
}
