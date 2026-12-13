/// One step of a macro: a key or a modifier pressed (`down`) or released, then `delay` (10…0xFFFFF,
/// the HUB's unit, read as ms). On the keyboard it is four bytes,
/// `[(F << 4) | (delay >> 16 & 0xF), delay >> 8, delay, code]`, with F = 0 key down, 8 key up,
/// 1 modifier down, 9 modifier up (PTM §D.4–D.5). Mouse events (F = 2/A) are not written.
public struct MacroEvent: Equatable, Sendable {
    public enum Kind: Sendable { case key, modifier }

    public let kind: Kind
    public let down: Bool
    /// `keyCodes` for a key, `modifierCodes` for a modifier (checked by `Macro`).
    public let code: UInt8
    public let delay: UInt32

    public init(kind: Kind, down: Bool, code: UInt8, delay: UInt32) {
        self.kind = kind
        self.down = down
        self.code = code
        self.delay = delay
    }

    public static let minDelay: UInt32 = 10
    public static let maxDelay: UInt32 = 0xFFFFF

    /// Codes of modifier events: Left Control, Left Shift, Left Alt, Left Meta (⌘), Right Control,
    /// Right Shift, Right Alt, the HID order. Right Meta has none: the HUB encodes it as a key
    /// event with code 0.
    ///
    /// Source: the HUB's driver `DPk7Oogo.js`, table `Ti` (raw byte offset 1917005), which the
    /// macro encoder (raw byte offset ~1944477) searches by `KeyboardEvent.code` name for every
    /// event: `ControlLeft` 224, `ShiftLeft` 225, `AltLeft` 226, `MetaLeft` 227, `ControlRight` 228,
    /// `ShiftRight` 229 (written in clear), `AltRight` 230. The list `[ShiftLeft, ControlLeft,
    /// MetaLeft, AltLeft, AltRight, ShiftRight, ControlRight]` there only decides F = 1/9; it is
    /// not the order of the codes.
    public static let modifierCodes: [UInt8] = [0xE0, 0xE1, 0xE2, 0xE3, 0xE4, 0xE5, 0xE6]

    /// Codes of key events: the HID usages of the HUB's table `Ti` (same source), 0x04…0x63
    /// without 0x32 (Non-US #), and 0x65 (Menu). Nothing else is written as a key event.
    public static let keyCodes: Set<UInt8> = Set((0x04...0x63).map(UInt8.init)).subtracting([0x32]).union([0x65])

    /// The four bytes on the keyboard.
    var bytes: [UInt8] {
        let type: UInt8 = (kind == .key ? 0x0 : 0x1) | (down ? 0x0 : 0x8)
        return [type << 4 | UInt8(delay >> 16 & 0xF), UInt8(delay >> 8 & 0xFF), UInt8(delay & 0xFF), code]
    }

    /// The event of four bytes, or `nil` for a type other than key or modifier.
    init?(bytes: ArraySlice<UInt8>) {
        guard bytes.count == 4 else { return nil }
        let b = Array(bytes)
        let kind: Kind
        switch b[0] >> 4 {
        case 0x0, 0x8: kind = .key
        case 0x1, 0x9: kind = .modifier
        default: return nil
        }
        self.init(kind: kind, down: b[0] & 0x80 == 0, code: b[3],
                  delay: UInt32(b[0] & 0xF) << 16 | UInt32(b[1]) << 8 | UInt32(b[2]))
    }

    var isValid: Bool {
        guard (Self.minDelay...Self.maxDelay).contains(delay) else { return false }
        return switch kind {
        case .key: Self.keyCodes.contains(code)
        case .modifier: Self.modifierCodes.contains(code)
        }
    }
}

/// A macro as Tecla writes it: a name of 1…8 printable ASCII characters and at least one event,
/// each valid, every key and modifier pressed released later, never pressed twice in a row.
public struct Macro: Equatable, Sendable {
    public static let maxNameLength = 8

    public let name: String
    public let events: [MacroEvent]

    public init(name: String, events: [MacroEvent]) throws(MacroError) {
        let scalars = name.unicodeScalars
        guard (1...Self.maxNameLength).contains(scalars.count),
              scalars.allSatisfy({ (0x20...0x7E).contains($0.value) }) else { throw .badName }
        guard !events.isEmpty else { throw .badEvent(index: 0) }
        if let bad = events.firstIndex(where: { !$0.isValid }) { throw .badEvent(index: bad) }
        var held = Set<[UInt8]>()
        for event in events {
            let id = [event.kind == .key ? 0 : 1, event.code]
            if event.down {
                guard held.insert(id).inserted else { throw .unbalanced }
            } else {
                guard held.remove(id) != nil else { throw .unbalanced }
            }
        }
        guard held.isEmpty else { throw .unbalanced }
        self.name = name
        self.events = events
    }

    /// `[L][name][events]` (PTM §D.3).
    var bytes: [UInt8] {
        let name = Array(name.utf8)
        return [UInt8(name.count)] + name + events.flatMap(\.bytes)
    }
}

/// Why a macro, a macro page or a macro save was refused. Nothing was written.
public enum MacroError: Error, Equatable, Sendable {
    /// Empty, longer than 8, not printable ASCII, or the same as another macro's on the page.
    case badName
    /// More than `MacroPage.maxMacros`.
    case tooManyMacros
    /// The page would use more than `MacroPage.safeCapacity` bytes.
    case tooLong(used: Int)
    /// The event at `index` of a macro has a delay outside 10…0xFFFFF or a code Tecla does not
    /// write (or the macro has no events: index 0).
    case badEvent(index: Int)
    /// A key released without being pressed, pressed twice, or left pressed.
    case unbalanced
    /// The page on the keyboard (or in the backup) is not empty and not one Tecla could have written.
    case unreadablePage
    /// A key of layer 0 points at macro `index`, which would disappear, move, or start to exist.
    case inUse(index: Int)
    /// A macro that is not the last would be deleted.
    case notLast
}
