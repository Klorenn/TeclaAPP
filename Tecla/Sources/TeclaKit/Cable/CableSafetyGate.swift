public enum CableSafetyError: Error, Equatable, Sendable {
    /// Not 520 bytes, or byte 0 is not the report ID 0x06.
    case malformedFrame
    /// A command outside the twelve allowed ones (`0x11`, `0x08`, `0x01`…).
    case cableCommandNotAllowed(command: UInt8)
    /// An allowed command whose header or padding is not exactly the allowed shape.
    case frameShapeNotAllowed(command: UInt8)
    /// The battery before a cable identity of a model in the catalog, or a lighting, per-key,
    /// keymap or macro read or write without a cable identity of a model in `writableModels`.
    case modelNotAllowed(command: UInt8)
}

/// Every frame sent by cable passes this gate. Default is deny: only twelve exact shapes, byte by
/// byte (PCH §4.1, §10, §5.1, §7.9.2, §6.4, §7.9.3, §8.1–8.2; CPT §2.4; PTM §A.1, §C.1, §D.1, §D.9). Before the
/// identity only the identity request; the battery once the keyboard has identified as a model in
/// the catalog; everything else only for a model whose HUB effect list is the F99 Pro's (PCH
/// §7.2). The keymap is read and written on layer 0 of the normal system only, and a written block
/// must hold an Fn entry; what else goes in its entries is `KeymapPlan`'s to check. A macro page
/// written must be exactly one Tecla itself would write (`MacroPage.parse`), or 512 zeros. The
/// receiver's `SafetyGate` is separate and allows no keymap or macro write.
public enum CableSafetyGate {
    /// Identity, battery, read lighting, read palette, write lighting, write palette, read
    /// per-key colours, read keymap, write per-key colours, write keymap, read macros, write macros.
    public static let allowedCommands: Set<UInt8> = [0x82, 0x87, 0x84, 0x8A, 0x04, 0x0A, 0x86, 0x83, 0x06, 0x03, 0x85, 0x05]
    /// Allowed before the keyboard is identified, and for any model.
    public static let commandsWithoutIdentity: Set<UInt8> = [0x82]
    /// Allowed once the keyboard has identified by cable as any model in `ModelCatalog`.
    public static let commandsForAnyKnownModel: Set<UInt8> = [0x87]
    /// Models sharing the HUB effect list and block layout of the F99 Pro (PCH §7.2).
    public static let writableModels: Set<KeyboardModel> = [.f75, .f87, .f87Pro, .f99, .f99Pro]

    /// Shape and model. `identity` is the model code read by cable on this same connection.
    public static func check(_ bytes: [UInt8], identity: ModelCode?) throws(CableSafetyError) {
        try checkShape(bytes)
        let command = bytes[1]
        let model = identity.flatMap(ModelCatalog.model(for:))
        guard commandsWithoutIdentity.contains(command)
              || (commandsForAnyKnownModel.contains(command) && model != nil)
              || model.map(writableModels.contains) == true
        else { throw .modelNotAllowed(command: command) }
    }

    /// One of the twelve shapes, whatever the model (the transport checks this too).
    public static func checkShape(_ bytes: [UInt8]) throws(CableSafetyError) {
        guard bytes.count == CableRequest.frameLength, bytes[0] == CableRequest.reportID else { throw .malformedFrame }
        let command = bytes[1]
        guard allowedCommands.contains(command) else { throw .cableCommandNotAllowed(command: command) }
        func header(_ expected: [UInt8]) -> Bool { Array(bytes[1..<8]) == expected }
        func zero(_ range: Range<Int>) -> Bool { bytes[range].allSatisfy { $0 == 0 } }
        let ok = switch command {
        case 0x82: header([0x82, 0x01, 0x00, 0x01, 0x00, 0x06, 0x00]) && zero(8..<520)
        case 0x87: header([0x87, 0x00, 0x00, 0x01, 0x00, 0x02, 0x00]) && zero(8..<520)
        case 0x84: header([0x84, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00]) && zero(8..<520)
        case 0x8A: header([0x8A, 0x00, 0x00, 0x01, 0x00, 0xE3, 0x01]) && zero(8..<520)
        // 128 bytes of block at 8…135, any value.
        case 0x04: header([0x04, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00]) && zero(136..<520)
        // 483 bytes of palette at 8…490, any value.
        case 0x0A: header([0x0A, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02]) && zero(491..<514)
            && bytes[514] == 0x5A && bytes[515] == 0xA5 && zero(516..<520)
        case 0x86: header([0x86, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01]) && zero(8..<520)
        // Layer 0 of the normal system only (CPT §2.4: byte 2 = layer | system << 2).
        case 0x83: header([0x83, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01]) && zero(8..<520)
        // 378 bytes of per-key colours at 8…385, any value; no `5A A5`.
        case 0x06: header([0x06, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01]) && zero(386..<520)
        // Layer 0 of the normal system only: 504 bytes of block and 6 of tail at 8…517, then
        // `5A A5` (PTM §C.1, §H.1). The block must hold Fn (`0D 00 00 00`) at some entry, so an
        // empty or shifted map never passes; the rest of its content is `KeymapPlan`'s.
        case 0x03: header([0x03, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01]) && bytes[518] == 0x5A && bytes[519] == 0xA5
            && stride(from: 8, to: 512, by: 4).contains { bytes[$0 ..< $0 + 4].elementsEqual([0x0D, 0x00, 0x00, 0x00]) }
        case 0x85: header([0x85, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02]) && zero(8..<520)
        // The 512-byte page fills 8…519 (length field 0, no `5A A5`), and must be exactly a page
        // Tecla writes: canonical layout, ≤ 126 bytes used, valid events, or 512 zeros.
        case 0x05: header([0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00])
            && MacroPage.parse(Array(bytes[8..<520]))?.bytes == Array(bytes[8..<520])
        default: false
        }
        guard ok else { throw .frameShapeNotAllowed(command: command) }
    }
}
