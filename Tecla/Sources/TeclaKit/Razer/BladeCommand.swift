/// Which of the two brightness commands the keyboard answers (design «Protocolo»): `blade` is
/// class `0E` (OpenRazer's choice for laptops), `led` is class `03` with the backlight LED `05`.
public enum BrightnessVariant: Sendable {
    case blade, led
}

/// Every command Tecla may send a Blade: one case per row of the design's table, and nothing else.
/// This is the only place the bytes are built; `RazerSafetyGate` checks them again from the bytes,
/// without calling this.
public enum BladeCommand: Equatable, Sendable {
    case readFirmware
    case readLayout
    case readBrightness(BrightnessVariant)
    case setBrightness(BrightnessVariant, UInt8)
    case off
    case staticColor(KeyColor)
    case spectrum
    case breathing(KeyColor)
    case breathingRandom
    /// 1 or 2. Which way each one runs on screen is not confirmed.
    case wave(direction: UInt8)
    /// `speed` is the keyboard's byte, 1 (fast) to 3 (slow).
    case reactive(speed: UInt8, color: KeyColor)
    /// One full row (columns 0…15). Column 0 has no light, so it is always sent black.
    case row(Int, [KeyColor])
    /// Shows the rows sent (`05 00`: never stored in the flash memory).
    case show

    public var report: RazerReport {
        switch self {
        case .readFirmware:
            RazerReport(commandClass: 0x00, commandID: 0x81, dataSize: 0x02, arguments: [])
        case .readLayout:
            RazerReport(commandClass: 0x00, commandID: 0x86, dataSize: 0x02, arguments: [])
        case .readBrightness(.blade):
            RazerReport(commandClass: 0x0E, commandID: 0x84, dataSize: 0x02, arguments: [0x01])
        case .setBrightness(.blade, let value):
            RazerReport(commandClass: 0x0E, commandID: 0x04, dataSize: 0x02, arguments: [0x01, value])
        case .readBrightness(.led):
            RazerReport(commandClass: 0x03, commandID: 0x83, dataSize: 0x03, arguments: [0x00, 0x05])
        case .setBrightness(.led, let value):
            RazerReport(commandClass: 0x03, commandID: 0x03, dataSize: 0x03, arguments: [0x00, 0x05, value])
        case .off:
            effect(size: 0x01, [0x00])
        case .staticColor(let color):
            effect(size: 0x04, [0x06, color.r, color.g, color.b])
        case .spectrum:
            effect(size: 0x01, [0x04])
        case .breathing(let color):
            effect(size: 0x08, [0x03, 0x01, color.r, color.g, color.b])
        case .breathingRandom:
            effect(size: 0x08, [0x03, 0x03])
        case .wave(let direction):
            effect(size: 0x02, [0x01, direction])
        case .reactive(let speed, let color):
            effect(size: 0x05, [0x02, speed, color.r, color.g, color.b])
        case .row(let index, let colors):
            RazerReport(commandClass: 0x03, commandID: 0x0B, dataSize: 0x34, arguments: rowArguments(index, colors))
        case .show:
            effect(size: 0x02, [0x05, 0x00])
        }
    }

    private func effect(size: UInt8, _ data: [UInt8]) -> RazerReport {
        RazerReport(commandClass: 0x03, commandID: 0x0A, dataSize: size, arguments: data)
    }

    /// `FF row 00 0F`, then 16 colours: column 0 black, the others as given (missing ones black).
    private func rowArguments(_ index: Int, _ colors: [KeyColor]) -> [UInt8] {
        var data: [UInt8] = [0xFF, UInt8(truncatingIfNeeded: index), 0x00, 0x0F, 0, 0, 0]
        for column in 1..<BladeLighting.columns {
            let color = column < colors.count ? colors[column] : .black
            data += [color.r, color.g, color.b]
        }
        return data
    }

    // MARK: - From a lighting value

    /// The commands that show `lighting` (not its brightness: the writer sends that on its own,
    /// after these). An effect the model does not have throws instead of being replaced.
    public static func effectCommands(for lighting: BladeLighting, model: BladeModel) throws(RazerSafetyError) -> [BladeCommand] {
        guard model.effects.contains(lighting.effect) else { throw .effectNotAvailable(lighting.effect) }
        switch lighting.effect {
        case .off:
            return [.off]
        case .staticColor:
            return [.staticColor(lighting.color)]
        case .breathing:
            return [lighting.random ? .breathingRandom : .breathing(lighting.color)]
        case .spectrum:
            return [.spectrum]
        case .waveRight:
            return [.wave(direction: 1)]
        case .waveLeft:
            return [.wave(direction: 2)]
        case .reactive:
            guard (0...BladeLighting.maxSpeed).contains(lighting.speed) else { throw .valueOutOfRange }
            return [.reactive(speed: UInt8(3 - lighting.speed), color: lighting.color)]
        case .custom:
            let cells = BladeLighting.rows * BladeLighting.columns
            guard lighting.perKey.count == cells else { throw .valueOutOfRange }
            var colors = lighting.perKey
            // The space bar's colour (cell 87) also lights the cells at each side (86 and 88).
            colors[86] = colors[87]
            colors[88] = colors[87]
            let rows = (0..<BladeLighting.rows).map { row -> BladeCommand in
                .row(row, Array(colors[row * BladeLighting.columns ..< (row + 1) * BladeLighting.columns]))
            }
            return rows + [.show]
        }
    }

    // MARK: - Reading replies

    /// Major and minor of a firmware reply (data bytes 0 and 1).
    public static func firmware(from reply: RazerReport) -> (Int, Int) {
        (Int(reply.arguments[0]), Int(reply.arguments[1]))
    }

    /// The layout id of a layout reply (data byte 0): 1 is US.
    public static func layoutID(from reply: RazerReport) -> Int { Int(reply.arguments[0]) }

    /// The brightness byte of a reply: the second data byte for `blade`, the third for `led`.
    public static func brightness(from reply: RazerReport, variant: BrightnessVariant) -> UInt8 {
        switch variant {
        case .blade: reply.arguments[1]
        case .led: reply.arguments[2]
        }
    }
}
