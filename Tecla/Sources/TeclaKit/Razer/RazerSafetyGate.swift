public enum RazerSafetyError: Error, Equatable, Sendable {
    /// Not 91 bytes, or the first byte (the report id) is not `00`.
    case wrongLength
    /// Status, transaction id, remaining packets or protocol type are not `00 FF 00 00 00`.
    case headerNotAllowed
    /// A class or command of the design's «Nunca» list: fans, power, battery, device mode, logo…
    case forbidden(commandClass: UInt8, commandID: UInt8)
    /// A class and command that is not in the table.
    case commandNotAllowed(commandClass: UInt8, commandID: UInt8)
    /// A listed command whose size or data is not one of the exact shapes.
    case shapeNotAllowed(commandClass: UInt8, commandID: UInt8)
    /// A listed shape this model does not have (wave, rows and show on one zone; breathing on the 0256).
    case modelNotAllowed(commandClass: UInt8, commandID: UInt8)
    /// A non-zero byte after the data, or in the last byte.
    case paddingNotZero
    case checksumMismatch
    /// `BladeCommand.effectCommands`: the model has no such effect.
    case effectNotAvailable(BladeEffect)
    /// `BladeCommand.effectCommands`: a speed outside 0…2, or not 96 colours.
    case valueOutOfRange
}

/// Every report sent to a Blade passes this gate (design «Protocolo»). Default is deny: eight
/// commands (`allowed`), each in its exact shapes, byte by byte, for the model that has it.
///
/// The gate does not call `BladeCommand`: it reads the shape from the bytes with its own `switch`,
/// one case per row of the design's table, so a mistake in the builder cannot hide in the gate or
/// the other way round. Requests are checked strictly; replies are read leniently by
/// `RazerReport.parse`.
public enum RazerSafetyGate {
    /// `class << 8 | command`: firmware, layout, read and set brightness (A), read and set
    /// brightness (B), effect, frame row.
    public static let allowed: Set<UInt16> = [0x0081, 0x0086, 0x0E84, 0x0E04, 0x0383, 0x0303, 0x030A, 0x030B]

    /// Fans and power (`0D`), battery (`07`), `02` and the extended family (`0F`): by class.
    private static let forbiddenClasses: Set<UInt8> = [0x0D, 0x07, 0x02, 0x0F]
    /// Device mode (`00 04`) and the logo (`03 00`, `03 02`): by class and command.
    private static let forbiddenCommands: Set<UInt16> = [0x0004, 0x0300, 0x0302]

    /// `wire`: the 91 bytes about to be sent.
    public static func check(_ wire: [UInt8], model: BladeModel) throws(RazerSafetyError) {
        guard wire.count == RazerReport.wireLength, wire[0] == 0x00 else { throw .wrongLength }
        let commandClass = wire[7], commandID = wire[8]
        let key = UInt16(commandClass) << 8 | UInt16(commandID)
        guard !forbiddenClasses.contains(commandClass), !forbiddenCommands.contains(key) else {
            throw .forbidden(commandClass: commandClass, commandID: commandID)
        }
        // status 00, transaction id FF, remaining packets 00 00, protocol type 00.
        guard wire[1] == 0x00, wire[2] == 0xFF, wire[3] == 0x00, wire[4] == 0x00, wire[5] == 0x00 else {
            throw .headerNotAllowed
        }
        guard allowed.contains(key) else { throw .commandNotAllowed(commandClass: commandClass, commandID: commandID) }
        let size = Int(wire[6])
        // Data at wire 9…88 (80 bytes), checksum at 89, last byte 90.
        func data(_ index: Int) -> UInt8 { wire[9 + index] }
        func zero(_ range: Range<Int>) -> Bool { range.allSatisfy { data($0) == 0 } }

        let shape: Bool
        var needs: [BladeEffect] = []
        var needsPerKey = false
        switch key {
        case 0x0081, 0x0086:
            shape = size == 2 && zero(0..<2)
        case 0x0E84:
            shape = size == 2 && data(0) == 0x01 && data(1) == 0x00
        case 0x0E04:
            shape = size == 2 && data(0) == 0x01
        case 0x0383:
            shape = size == 3 && data(0) == 0x00 && data(1) == 0x05 && data(2) == 0x00
        case 0x0303:
            shape = size == 3 && data(0) == 0x00 && data(1) == 0x05
        case 0x030A:
            switch (size, data(0)) {
            case (1, 0x00):
                shape = true
                needs = [.off]
            case (1, 0x04):
                shape = true
                needs = [.spectrum]
            case (4, 0x06):
                shape = true
                needs = [.staticColor]
            case (8, 0x03) where data(1) == 0x01:
                shape = zero(5..<8)
                needs = [.breathing]
            case (8, 0x03) where data(1) == 0x03:
                shape = zero(2..<8)
                needs = [.breathing]
            case (2, 0x01) where data(1) == 0x01:
                shape = true
                needs = [.waveRight]
                needsPerKey = true
            case (2, 0x01) where data(1) == 0x02:
                shape = true
                needs = [.waveLeft]
                needsPerKey = true
            case (5, 0x02) where (1...3).contains(data(1)):
                shape = true
                needs = [.reactive]
            case (2, 0x05) where data(1) == 0x00:
                shape = true
                needs = [.custom]
                needsPerKey = true
            default:
                shape = false
            }
        case 0x030B:
            // The full row: frame id FF, row 0…5, columns 0…15, column 0 black.
            shape = size == 0x34 && data(0) == 0xFF && data(1) <= 5 && data(2) == 0x00 && data(3) == 0x0F && zero(4..<7)
            needs = [.custom]
            needsPerKey = true
        default:
            shape = false
        }
        guard shape else { throw .shapeNotAllowed(commandClass: commandClass, commandID: commandID) }
        guard !needsPerKey || model.perKey, needs.allSatisfy({ model.effects.contains($0) }) else {
            throw .modelNotAllowed(commandClass: commandClass, commandID: commandID)
        }
        guard zero(size..<80), wire[90] == 0x00 else { throw .paddingNotZero }
        guard wire[89] == wire[3...88].reduce(0, ^) else { throw .checksumMismatch }
    }
}
