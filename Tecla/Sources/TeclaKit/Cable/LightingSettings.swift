public enum LightingSettingsError: Error, Equatable, Sendable {
    case wrongBlockLength(Int)
    /// No `FF FF` or `FF F0` from byte 25 on (the HUB stops with «Configuration table is incorrect»).
    case noMarker
    /// Brightness outside 0…9, speed outside 0…4, or a mode that is not 16 bits.
    case outOfRange
    /// The mode's two bytes would fall past the end of the block or on its `5A A5` tail.
    case entryOutsideBlock(mode: Int)
}

/// Effect, brightness, speed and multicolour of the 128-byte lighting block, as the official HUB
/// reads and writes them (PCH §5.4–5.5, §6.2–6.3). The same block comes over the receiver (0x44)
/// and the cable (0x84).
///
/// The effect table has no fixed offset: it starts two bytes after the first `FF FF` or `FF F0`
/// from byte 25 on (`c`), and effect `m` uses `[c+2m−2]` = brightness and `[c+2m−1]` = speed << 4 |
/// colour nibble.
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
    /// Bytes 126–127 hold `5A A5`: never a mode's levels.
    static let tailStart = 126
    /// Highest brightness Tecla writes (factory entries top out at 9).
    public static let maxBrightness = 9
    /// Highest speed Tecla writes (factory entries sit in 0…4).
    public static let maxSpeed = 4
    /// Modes with no brightness or speed of their own (off, 19, the two «Custom»): the HUB only
    /// writes bytes 9–10 for them and reads their levels as 0.
    public static let modesWithoutLevels: Set<Int> = [0, 19, 275, 277]
    /// «Personalizado»: each key shows its own colour (`PerKeyColors`).
    public static let customMode = 277
    static let multicolorNibble = 7

    /// Where the marker search starts: byte 23 is always 0xFF and byte 24 is the sleep time, so
    /// a sleep time of 0xFF or 0xF0 would make 23–24 look like the marker.
    static let markerSearchStart = 25

    /// `c`: two bytes after the first `FF FF` or `FF F0` starting at byte 25 or later (PCH §5.4),
    /// or `nil` if there is none.
    public static func marker(in block: [UInt8]) -> Int? {
        guard block.count >= markerSearchStart + 2 else { return nil }
        for i in markerSearchStart ..< block.count - 1
        where block[i] == 0xFF && (block[i + 1] == 0xFF || block[i + 1] == 0xF0) {
            return i + 2
        }
        return nil
    }

    /// Byte offsets of `mode`'s brightness and speed/colour, if both lie before the `5A A5` tail
    /// (so an entry is never read from, or written over, bytes 126–127).
    static func entry(of mode: Int, in block: [UInt8]) -> (brightness: Int, speed: Int)? {
        guard block.count == blockLength, let c = marker(in: block), mode >= 1 else { return nil }
        let brightness = c + 2 * mode - 2
        guard brightness + 1 < tailStart else { return nil }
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

    /// `block` with these settings, every other byte as it was (PCH §6.2–6.3): bytes 9–10 = mode
    /// (big-endian) and, except for `modesWithoutLevels`, `[c+2m−2]` = brightness and `[c+2m−1]` =
    /// speed << 4 | (7 if multicolour, else 0). Brightness above 9 or speed above 4 is refused.
    public func applied(to block: [UInt8]) throws(LightingSettingsError) -> [UInt8] {
        try LightingChange(self).applied(to: block)
    }

    /// `p` with `rgb` in slot 0 of `mode`'s group, `p[21·mode …21·mode+2]`, only while
    /// `21·mode + 2 < 483` (PCH §7.9.4; never into a receiver palette's trailer); otherwise `p`
    /// unchanged.
    public static func palette(_ p: [UInt8], settingColor rgb: (UInt8, UInt8, UInt8), mode: Int) -> [UInt8] {
        let offset = 21 * mode
        guard mode >= 0, offset + 2 < min(p.count, CableRequest.paletteLength) else { return p }
        var palette = p
        palette[offset] = rgb.0
        palette[offset + 1] = rgb.1
        palette[offset + 2] = rgb.2
        return palette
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

/// What a lighting save asks for: the mode, multicolour, and the levels the user set. A level
/// left `nil` keeps the byte the keyboard stores for the mode as it is, even outside 0…9 or
/// 0…4 (`LightingDraft` leaves a level `nil` while its slider shows the stored value).
public struct LightingChange: Equatable, Sendable {
    public var mode: Int
    public var brightness: Int?
    public var speed: Int?
    public var multicolor: Bool

    public init(mode: Int, brightness: Int?, speed: Int?, multicolor: Bool) {
        self.mode = mode
        self.brightness = brightness
        self.speed = speed
        self.multicolor = multicolor
    }

    /// Every level given.
    public init(_ settings: LightingSettings) {
        self.init(mode: settings.mode, brightness: settings.brightness, speed: settings.speed,
                  multicolor: settings.multicolor)
    }

    /// The levels given are in 0…9 and 0…4.
    public var levelsInRange: Bool {
        brightness.map { (0...LightingSettings.maxBrightness).contains($0) } ?? true
            && speed.map { (0...LightingSettings.maxSpeed).contains($0) } ?? true
    }

    /// `block` with this change, every other byte as it was (PCH §6.2–6.3): bytes 9–10 = mode
    /// (big-endian) and, except for `modesWithoutLevels`, `[c+2m−2]` = brightness and `[c+2m−1]` =
    /// speed << 4 | (7 if multicolour, else 0), a `nil` level keeping its stored value. A level
    /// given above 9 or 4 is refused.
    public func applied(to block: [UInt8]) throws(LightingSettingsError) -> [UInt8] {
        guard block.count == LightingSettings.blockLength else { throw .wrongBlockLength(block.count) }
        guard LightingSettings.marker(in: block) != nil else { throw .noMarker }
        guard (0...0xFFFF).contains(mode), levelsInRange else { throw .outOfRange }
        var written = block
        written[9] = UInt8(mode >> 8)
        written[10] = UInt8(mode & 0xFF)
        guard !LightingSettings.modesWithoutLevels.contains(mode) else { return written }
        guard let entry = LightingSettings.entry(of: mode, in: block) else { throw .entryOutsideBlock(mode: mode) }
        if let brightness { written[entry.brightness] = UInt8(brightness) }
        let speedNibble = speed.map(UInt8.init) ?? block[entry.speed] >> 4
        written[entry.speed] = speedNibble << 4 | UInt8(multicolor ? LightingSettings.multicolorNibble : 0)
        return written
    }
}
