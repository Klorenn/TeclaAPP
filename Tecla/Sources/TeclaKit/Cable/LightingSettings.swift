/// Effect, brightness, speed and multicolour of the 128-byte lighting block, as the official HUB
/// reads and writes them (PCH §5.4–5.5, §6.2–6.3). The same block comes over the receiver (0x44)
/// and the cable (0x84).
///
/// The effect table has no fixed offset: it starts two bytes after the first `FF FF` or `FF F0`
/// (`c`), and effect `m` uses `[c+2m−2]` = brightness and `[c+2m−1]` = speed << 4 | colour nibble.
/// On the F99 Pro `c` is 58 (docs/datos-reales). Nibble 7 is multicolour; 0…6 pick one of the 7
/// RGB slots of the mode's palette group.
public struct LightingSettings: Equatable, Sendable {
    /// Bytes 9–10, big-endian.
    public var mode: Int
    /// As stored. The F99 Pro's firmware uses 0…9 (Ruling R).
    public var brightness: Int
    /// As stored in the high nibble. The F99 Pro's firmware uses 0…4 (Ruling R).
    public var speed: Int
    /// Colour nibble 7.
    public var multicolor: Bool

    public init(mode: Int, brightness: Int, speed: Int, multicolor: Bool) {
        self.mode = mode
        self.brightness = brightness
        self.speed = speed
        self.multicolor = multicolor
    }

    public static let blockLength = 128
    /// Highest brightness Tecla writes (factory entries top out at 9).
    public static let maxBrightness = 9
    /// Highest speed Tecla writes (factory entries sit in 0…4).
    public static let maxSpeed = 4
    /// Modes with no brightness or speed of their own (off, 19, the two «Custom»): the HUB only
    /// writes bytes 9–10 for them and reads their levels as 0.
    public static let modesWithoutLevels: Set<Int> = [0, 19, 275, 277]
    static let multicolorNibble = 7

    /// `c`: two bytes after the first `FF FF` or `FF F0` (PCH §5.4), or `nil` if there is none.
    public static func marker(in block: [UInt8]) -> Int? {
        guard block.count >= 2 else { return nil }
        for i in 0 ..< block.count - 1 where block[i] == 0xFF && (block[i + 1] == 0xFF || block[i + 1] == 0xF0) {
            return i + 2
        }
        return nil
    }

    /// Byte offsets of `mode`'s brightness and speed/colour, if both are inside the block.
    static func entry(of mode: Int, in block: [UInt8]) -> (brightness: Int, speed: Int)? {
        guard block.count == blockLength, let c = marker(in: block), mode >= 1 else { return nil }
        let brightness = c + 2 * mode - 2
        guard brightness + 1 < block.count else { return nil }
        return (brightness, brightness + 1)
    }

    static func mode(of block: [UInt8]) -> Int { Int(block[9]) << 8 | Int(block[10]) }

    /// The settings in a 128-byte block (PCH §5.5), values as stored. `nil` without the marker
    /// or when the current mode's entry falls outside the block. `5A A5` is not required.
    ///
    /// The HUB indexes the table by byte 10 alone; here the whole 16-bit mode is used, which is
    /// the same for every mode below 256 and refuses the rest instead of reading a wrong entry.
    public static func parse(_ block: [UInt8]) -> LightingSettings? {
        guard block.count == blockLength, marker(in: block) != nil else { return nil }
        let mode = mode(of: block)
        if modesWithoutLevels.contains(mode) {
            return LightingSettings(mode: mode, brightness: 0, speed: 0, multicolor: false)
        }
        guard let entry = entry(of: mode, in: block) else { return nil }
        let levels = block[entry.speed]
        return LightingSettings(mode: mode, brightness: Int(block[entry.brightness]), speed: Int(levels >> 4),
                                multicolor: Int(levels & 0x0F) == multicolorNibble)
    }

    /// The current mode's colour nibble (0…6 a palette slot, 7 multicolour); `nil` for modes
    /// without levels or a block `parse` refuses.
    public static func colorSlot(in block: [UInt8]) -> Int? {
        guard parse(block) != nil else { return nil }
        let mode = mode(of: block)
        guard !modesWithoutLevels.contains(mode), let entry = entry(of: mode, in: block) else { return nil }
        return Int(block[entry.speed] & 0x0F)
    }

    /// RGB of slot `slot` (0…6) in `mode`'s 21-byte group, `palette[21·mode + 3·slot …]`, if it
    /// lies in the first 483 bytes (the cable palette; the receiver's has a 7-byte trailer).
    public static func storedColor(in palette: [UInt8], mode: Int, slot: Int) -> KeyColor? {
        guard mode >= 0, (0...6).contains(slot) else { return nil }
        let offset = 21 * mode + 3 * slot
        guard offset + 2 < min(palette.count, CableRequest.paletteLength) else { return nil }
        return KeyColor(r: palette[offset], g: palette[offset + 1], b: palette[offset + 2])
    }
}
