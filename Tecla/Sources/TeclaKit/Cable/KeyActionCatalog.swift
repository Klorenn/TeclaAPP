/// What a key may be set to: the values the HUB's key editor offers for this family
/// (`keysMap_f87`, PTM §B, §F.1), so Tecla never writes anything the official software would not.
public enum KeyActionCatalog {
    /// The 150 keys of `keysMap_f87` in the HUB's chunk `DhYlHwi2.js` (raw offset 135742), as
    /// numbers only, in the order the HUB lists them (a `for…in` over integer keys: ascending).
    /// Letters, digits, punctuation, F1–F12, navigation, the numeric pad, seven modifiers (no right Win),
    /// Fn, shortcuts of modifiers and a key (`00 MM UU 00`, and Ctrl+Esc `00 01 00 29`) and
    /// consumer keys (`02 00 HH LL`). No `07…`, `08…`, mouse, macro or `00 00 00 00`.
    static let hubValues: [UInt32] = [
        0x0000_0004, 0x0000_0005, 0x0000_0006, 0x0000_0007, 0x0000_0008, 0x0000_0009,
        0x0000_000A, 0x0000_000B, 0x0000_000C, 0x0000_000D, 0x0000_000E, 0x0000_000F,
        0x0000_0010, 0x0000_0011, 0x0000_0012, 0x0000_0013, 0x0000_0014, 0x0000_0015,
        0x0000_0016, 0x0000_0017, 0x0000_0018, 0x0000_0019, 0x0000_001A, 0x0000_001B,
        0x0000_001C, 0x0000_001D, 0x0000_001E, 0x0000_001F, 0x0000_0020, 0x0000_0021,
        0x0000_0022, 0x0000_0023, 0x0000_0024, 0x0000_0025, 0x0000_0026, 0x0000_0027,
        0x0000_0028, 0x0000_0029, 0x0000_002A, 0x0000_002B, 0x0000_002C, 0x0000_002D,
        0x0000_002E, 0x0000_002F, 0x0000_0030, 0x0000_0031, 0x0000_0033, 0x0000_0034,
        0x0000_0035, 0x0000_0036, 0x0000_0037, 0x0000_0038, 0x0000_0039, 0x0000_003A,
        0x0000_003B, 0x0000_003C, 0x0000_003D, 0x0000_003E, 0x0000_003F, 0x0000_0040,
        0x0000_0041, 0x0000_0042, 0x0000_0043, 0x0000_0044, 0x0000_0045, 0x0000_0046,
        0x0000_0047, 0x0000_0048, 0x0000_0049, 0x0000_004A, 0x0000_004B, 0x0000_004C,
        0x0000_004D, 0x0000_004E, 0x0000_004F, 0x0000_0050, 0x0000_0051, 0x0000_0052,
        0x0000_0053, 0x0000_0054, 0x0000_0055, 0x0000_0056, 0x0000_0057, 0x0000_0058,
        0x0000_0059, 0x0000_005A, 0x0000_005B, 0x0000_005C, 0x0000_005D, 0x0000_005E,
        0x0000_005F, 0x0000_0060, 0x0000_0061, 0x0000_0062, 0x0000_0063, 0x0000_0064,
        0x0000_0065, 0x0001_0000, 0x0001_0029, 0x0001_0600, 0x0001_1600, 0x0001_1900,
        0x0001_1B00, 0x0001_1D00, 0x0001_2D00, 0x0001_2E00, 0x0002_0000, 0x0003_2900,
        0x0004_0000, 0x0004_2900, 0x0004_2B00, 0x0004_3D00, 0x0005_4C00, 0x0008_0000,
        0x0008_0400, 0x0008_0500, 0x0008_0700, 0x0008_0800, 0x0008_0A00, 0x0008_0C00,
        0x0008_0E00, 0x0008_0F00, 0x0008_1500, 0x0008_1600, 0x0008_1700, 0x0008_1800,
        0x0008_1B00, 0x0008_2B00, 0x0008_2E00, 0x0008_3700, 0x0009_5800, 0x0010_0000,
        0x0020_0000, 0x0040_0000, 0x0200_006F, 0x0200_0070, 0x0200_00B5, 0x0200_00B6,
        0x0200_00B7, 0x0200_00CD, 0x0200_00E2, 0x0200_00E9, 0x0200_00EA, 0x0200_0183,
        0x0200_018A, 0x0200_0192, 0x0200_0194, 0x0200_0223, 0x0200_022A, 0x0D00_0000,
    ]

    /// `hubValues` without Fn (`0D 00 00 00`): the HUB lets any key be Fn, but a second Fn, or
    /// none, could leave the keyboard without its Fn layer and its recovery (PTM §B, §F.4), so
    /// Fn is never written except where the reference map has it.
    public static let assignable: [KeyAction] = hubValues.filter { $0 != KeyAction.fn.raw }.map(KeyAction.init(raw:))

    private static let assignableRaw = Set(assignable.map(\.raw))

    /// Whether `action` is one of `assignable`, by the four bytes it writes.
    public static func isAssignable(_ action: KeyAction) -> Bool { assignableRaw.contains(action.raw) }
}
