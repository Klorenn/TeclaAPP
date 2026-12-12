/// HID keyboard usages (page 0x07) to the macOS virtual key codes (`kVK_*`, Carbon `Events.h`)
/// that `KeyCap.keyCode` uses, so a value of the keyboard's own keymap (0x83, CPT §2.4–2.5) finds
/// its key in the drawing. It goes by the key's place, not its character.
///
/// The only codes that depend on the physical layout are the key left of 1 (usage 0x35) and the
/// ISO key beside the left ⇧ (usage 0x64): macOS swaps them on ISO keyboards, where the first is
/// `kVK_ISO_Section` (0x0A) and the second `kVK_ANSI_Grave` (0x32), as the ISO drawing has them.
public enum HIDUsageMap {
    /// `kVK_Function`: the keymap's Fn (`0x0D000000`).
    public static let fnKeyCode: UInt16 = 0x3F

    /// The key code of `usage`, or `nil` for a usage outside the table.
    public static func keyCode(forUsage usage: UInt8, physical: PhysicalLayout) -> UInt16? {
        switch usage {
        case 0x35: physical == .iso ? 0x0A : 0x32
        case 0x64: physical == .iso ? 0x32 : 0x0A
        default: table[usage]
        }
    }

    /// The key code of one modifier bit of the keymap's byte 2 (CPT §2.5): `0x01` ⌃, `0x02` ⇧,
    /// `0x04` ⌥ and `0x08` ⌘ on the left, `0x10`…`0x80` the same on the right. `nil` unless
    /// exactly one bit is set.
    public static func keyCode(forModifier bits: UInt8) -> UInt16? {
        switch bits {
        case 0x01: 0x3B  // kVK_Control
        case 0x02: 0x38  // kVK_Shift
        case 0x04: 0x3A  // kVK_Option
        case 0x08: 0x37  // kVK_Command
        case 0x10: 0x3E  // kVK_RightControl
        case 0x20: 0x3C  // kVK_RightShift
        case 0x40: 0x3D  // kVK_RightOption
        case 0x80: 0x36  // kVK_RightCommand
        default: nil
        }
    }

    private static let table: [UInt8: UInt16] = {
        var table: [UInt8: UInt16] = [:]
        // A…Z (0x04…0x1D).
        let letters: [UInt16] = [0x00, 0x0B, 0x08, 0x02, 0x0E, 0x03, 0x05, 0x04, 0x22, 0x26, 0x28, 0x25, 0x2E,
                                 0x2D, 0x1F, 0x23, 0x0C, 0x0F, 0x01, 0x11, 0x20, 0x09, 0x0D, 0x07, 0x10, 0x06]
        for (offset, code) in letters.enumerated() { table[UInt8(0x04 + offset)] = code }
        // 1…9, 0 (0x1E…0x27).
        let digits: [UInt16] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19, 0x1D]
        for (offset, code) in digits.enumerated() { table[UInt8(0x1E + offset)] = code }
        // F1…F12 (0x3A…0x45).
        let functionKeys: [UInt16] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F]
        for (offset, code) in functionKeys.enumerated() { table[UInt8(0x3A + offset)] = code }
        let others: [UInt8: UInt16] = [
            0x28: 0x24,  // Return
            0x29: 0x35,  // Escape
            0x2A: 0x33,  // Delete (backspace)
            0x2B: 0x30,  // Tab
            0x2C: 0x31,  // Space
            0x2D: 0x1B,  // - _
            0x2E: 0x18,  // = +
            0x2F: 0x21,  // [ {
            0x30: 0x1E,  // ] }
            0x31: 0x2A,  // \ |
            0x32: 0x2A,  // the ISO key beside Return (non-US #): the same key on a Mac
            0x33: 0x29,  // ; :
            0x34: 0x27,  // ' "
            0x36: 0x2B,  // , <
            0x37: 0x2F,  // . >
            0x38: 0x2C,  // / ?
            0x39: 0x39,  // Caps Lock
            // Print Screen, Scroll Lock and Pause are F13–F15 on a Mac, like F13–F15 themselves.
            0x46: 0x69, 0x47: 0x6B, 0x48: 0x71, 0x68: 0x69, 0x69: 0x6B, 0x6A: 0x71,
            0x49: 0x72,  // Insert (Help)
            0x4A: 0x73,  // Home
            0x4B: 0x74,  // Page Up
            0x4C: 0x75,  // Delete forward
            0x4D: 0x77,  // End
            0x4E: 0x79,  // Page Down
            0x4F: 0x7C,  // →
            0x50: 0x7B,  // ←
            0x51: 0x7D,  // ↓
            0x52: 0x7E,  // ↑
            0x53: 0x47,  // Num Lock (Clear)
            0x54: 0x4B,  // keypad /
            0x55: 0x43,  // keypad *
            0x56: 0x4E,  // keypad -
            0x57: 0x45,  // keypad +
            0x58: 0x4C,  // keypad Enter
            0x59: 0x53, 0x5A: 0x54, 0x5B: 0x55, 0x5C: 0x56, 0x5D: 0x57, 0x5E: 0x58,  // keypad 1…6
            0x5F: 0x59, 0x60: 0x5B, 0x61: 0x5C, 0x62: 0x52,  // keypad 7, 8, 9, 0
            0x63: 0x41,  // keypad .
            0x67: 0x51,  // keypad =
            0x87: 0x5E,  // International 1 (JIS «ろ»), in the F99 Pro's keymap
            // Modifier usages, in case a keymap uses them instead of the bits.
            0xE0: 0x3B, 0xE1: 0x38, 0xE2: 0x3A, 0xE3: 0x37, 0xE4: 0x3E, 0xE5: 0x3C, 0xE6: 0x3D, 0xE7: 0x36,
        ]
        table.merge(others) { _, new in new }
        return table
    }()
}
