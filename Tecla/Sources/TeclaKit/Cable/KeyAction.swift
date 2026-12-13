/// What one key does, as one entry of the keymap: four bytes, big-endian, `[b3 b2 b1 b0]`
/// (PTM §B). Reading is total: any value has a case, and `raw` gives back exactly the value
/// read. What may be written is decided elsewhere (`KeymapPlan`, `KeyActionCatalog`): `.other`,
/// `.fn` and `.empty` are only ever written back where the reference map has them.
public enum KeyAction: Equatable, Hashable, Sendable {
    /// `00 00 00 UU`: HID usage `UU` (A = 04, Esc = 29).
    case key(usage: UInt8)
    /// `00 MM 00 00`: modifiers alone, one bit each (01 LCtrl … 80 RWin).
    case modifier(bits: UInt8)
    /// `00 MM UU 00` (the HUB's usual form) or, with `usageInLowByte`, `00 MM 00 UU` (the HUB's
    /// Ctrl+Esc, and the Fn layer). Both bytes are kept as read: the firmware may tell them apart.
    case combo(modifiers: UInt8, usage: UInt8, usageInLowByte: Bool)
    /// `02 00 HH LL`: a 16-bit consumer usage (play/pause CD, calculator 0192…).
    case consumer(usage: UInt16)
    /// `03 01 NN II`: macro `II` of the macro page, `NN` times (mode 1, «N veces», the only mode
    /// Tecla knows). A count of 0 and the other modes (2, 4) read as `.other`.
    case macro(index: UInt8, count: UInt8)
    /// `0D 00 00 00`: Fn.
    case fn
    /// `00 00 00 00`: nothing (the HUB never writes it).
    case empty
    /// Anything else: «special» `07…`, lighting `08…`, mouse `01…`, `20…22`, Fn1 `0D 01 00 00`…
    /// Shown, never written unless it is the reference's own value.
    case other(raw: UInt32)

    public init(raw: UInt32) {
        let b3 = UInt8(raw >> 24), b2 = UInt8((raw >> 16) & 0xFF)
        let b1 = UInt8((raw >> 8) & 0xFF), b0 = UInt8(raw & 0xFF)
        switch (b3, b2, b1, b0) {
        case (0x00, 0x00, 0x00, 0x00): self = .empty
        case (0x00, 0x00, 0x00, _): self = .key(usage: b0)
        case (0x00, _, 0x00, 0x00) where b2 != 0: self = .modifier(bits: b2)
        case (0x00, _, _, 0x00) where b2 != 0: self = .combo(modifiers: b2, usage: b1, usageInLowByte: false)
        case (0x00, _, 0x00, _) where b2 != 0: self = .combo(modifiers: b2, usage: b0, usageInLowByte: true)
        case (0x02, 0x00, _, _) where b1 != 0 || b0 != 0: self = .consumer(usage: UInt16(b1) << 8 | UInt16(b0))
        case (0x03, 0x01, _, _) where b1 != 0: self = .macro(index: b0, count: b1)
        case (0x0D, 0x00, 0x00, 0x00): self = .fn
        default: self = .other(raw: raw)
        }
    }

    /// The four bytes as one big-endian value, as the keyboard stores them.
    public var raw: UInt32 {
        switch self {
        case .key(let usage): UInt32(usage)
        case .modifier(let bits): UInt32(bits) << 16
        case .combo(let modifiers, let usage, let low): UInt32(modifiers) << 16 | UInt32(usage) << (low ? 0 : 8)
        case .consumer(let usage): 0x0200_0000 | UInt32(usage)
        case .macro(let index, let count): 0x0301_0000 | UInt32(count) << 8 | UInt32(index)
        case .fn: 0x0D00_0000
        case .empty: 0
        case .other(let raw): raw
        }
    }

    /// `raw` as `[b3 b2 b1 b0]`.
    var bytes: [UInt8] { [UInt8(raw >> 24), UInt8((raw >> 16) & 0xFF), UInt8((raw >> 8) & 0xFF), UInt8(raw & 0xFF)] }
}
