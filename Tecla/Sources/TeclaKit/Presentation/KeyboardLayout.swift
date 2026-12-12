/// Physical key shape: ANSI has a one-row Intro and a long left ⇧; ISO has a two-row Intro and
/// an extra key (`<`) beside the left ⇧.
public enum PhysicalLayout: String, Sendable, CaseIterable {
    case ansi, iso
}

/// One key of the keyboard drawing. `x` and `width` are in key units (1 u = a normal key);
/// `row` is 0…5 from the top.
public struct KeyCap: Equatable, Sendable {
    /// Fallback legend: US in ANSI, Spanish in ISO. The app shows the system's character instead
    /// when it can.
    public let label: String
    public let x: Double
    public let row: Int
    public let width: Double
    /// Spans `row` and `row + 1`: numpad «+» and «Intro» (straight, 1 u wide) and the ISO Intro
    /// (an L: `width` on top, 1,25 u below, flush right). See `lowerPart`.
    public let tall: Bool
    /// macOS virtual key code (`kVK_*` in Carbon `Events.h`); `nil` for keys without a character.
    public let keyCode: UInt16?

    public init(label: String, x: Double, row: Int, width: Double = 1, tall: Bool = false, keyCode: UInt16? = nil) {
        self.label = label
        self.x = x
        self.row = row
        self.width = width
        self.tall = tall
        self.keyCode = keyCode
    }

    /// Rows the key covers: 2 when `tall`, otherwise 1.
    public var height: Int { tall ? 2 : 1 }

    /// A tall key's extent in `row + 1`, in key units: the full width, or 1,25 u flush right when
    /// the key is wider (the ISO Intro). `nil` for one-row keys.
    public var lowerPart: (x: Double, width: Double)? {
        guard tall else { return nil }
        let lower = min(width, KeyboardLayout.tallLowerWidth)
        return (x + width - lower, lower)
    }

    public func relabeled(_ label: String) -> KeyCap {
        KeyCap(label: label, x: x, row: row, width: width, tall: tall, keyCode: keyCode)
    }
}

/// The keyboard drawing. One 1800 layout (F99 style, standard 1800 numpad with two-row «+» and
/// «Intro») for every model in this plan; only the F99 and F99 Pro are drawn as they are.
public enum KeyboardLayout {
    /// Widest lower part of a tall key (the ISO Intro's), in key units.
    public static let tallLowerWidth = 1.25

    public static func isApproximate(for model: KeyboardModel?) -> Bool {
        model != .f99Pro && model != .f99
    }

    public static func keys(for model: KeyboardModel?, physical: PhysicalLayout) -> [KeyCap] {
        physical == .iso ? iso : ansi
    }

    private static let ansi = build(.ansi)
    private static let iso = build(.iso)

    /// Where the numeric keypad (and the four keys above it) starts: main block 15 u + 0,25 u.
    private static let rightBlock = 15.25

    private static func build(_ physical: PhysicalLayout) -> [KeyCap] {
        let isISO = physical == .iso
        var keys: [KeyCap] = []

        // Row 0: Esc, F1–F12 in groups of four, then four keys over the keypad.
        var r = Row(0)
        r.key("Esc")
        r.gap(1)
        for (n, f) in (1...12).enumerated() {
            if n == 4 || n == 8 { r.gap(0.5) }
            r.key("F\(f)")
        }
        r.jump(to: rightBlock)
        ["Supr", "Inicio", "RePág", "AvPág"].forEach { r.key($0) }
        keys += r.keys

        // Row 1: numbers. On ISO Macs the key left of 1 is kVK_ISO_Section (0x0A), not 0x32.
        r = Row(1)
        if isISO { r.key("º", code: VK.isoSection) } else { r.key("`", code: VK.grave) }
        for (digit, code) in zip(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"], VK.digits) {
            r.key(digit, code: code)
        }
        r.key(isISO ? "'" : "-", code: VK.minus)
        r.key(isISO ? "¡" : "=", code: VK.equal)
        r.key("⌫", 2)
        r.jump(to: rightBlock)
        r.key("Bloq Num")
        r.key("/", code: VK.keypadDivide)
        r.key("*", code: VK.keypadMultiply)
        r.key("-", code: VK.keypadMinus)
        keys += r.keys

        // Row 2: Q–P.
        r = Row(2)
        r.key("Tab", 1.5)
        for (letter, code) in zip("QWERTYUIOP", VK.qwerty) { r.key(String(letter), code: code) }
        if isISO {
            r.key("`", code: VK.leftBracket)
            r.key("+", code: VK.rightBracket)
            r.key("Intro", 1.5, tall: true)
        } else {
            r.key("[", code: VK.leftBracket)
            r.key("]", code: VK.rightBracket)
            r.key("\\", 1.5, code: VK.backslash)
        }
        r.jump(to: rightBlock)
        r.key("7", code: VK.keypad7)
        r.key("8", code: VK.keypad8)
        r.key("9", code: VK.keypad9)
        r.key("+", tall: true, code: VK.keypadPlus)  // rows 2–3
        keys += r.keys

        // Row 3: A–L.
        r = Row(3)
        r.key("Bloq Mayús", 1.75)
        for (letter, code) in zip("ASDFGHJKL", VK.asdf) { r.key(String(letter), code: code) }
        if isISO {
            r.key("Ñ", code: VK.semicolon)
            r.key("´", code: VK.quote)
            r.key("Ç", code: VK.backslash)
            r.gap(tallLowerWidth)  // lower part of the ISO Intro
        } else {
            r.key(";", code: VK.semicolon)
            r.key("'", code: VK.quote)
            r.key("Intro", 2.25)
        }
        r.jump(to: rightBlock)
        r.key("4", code: VK.keypad4)
        r.key("5", code: VK.keypad5)
        r.key("6", code: VK.keypad6)  // then the lower part of «+»
        keys += r.keys

        // Row 4: Z–/. The ISO extra key beside ⇧ is kVK_ANSI_Grave (0x32) on a Mac.
        r = Row(4)
        if isISO {
            r.key("⇧", 1.25)
            r.key("<", code: VK.grave)
            for (letter, code) in zip("ZXCVBNM", VK.zxcv) { r.key(String(letter), code: code) }
            r.key(",", code: VK.comma)
            r.key(".", code: VK.period)
            r.key("-", code: VK.slash)
        } else {
            r.key("⇧", 2.25)
            for (letter, code) in zip("ZXCVBNM", VK.zxcv) { r.key(String(letter), code: code) }
            r.key(",", code: VK.comma)
            r.key(".", code: VK.period)
            r.key("/", code: VK.slash)
        }
        r.key("⇧", 1.75)
        r.key("↑")
        r.jump(to: rightBlock)
        r.key("1", code: VK.keypad1)
        r.key("2", code: VK.keypad2)
        r.key("3", code: VK.keypad3)
        r.key("Intro", tall: true)  // rows 4–5
        keys += r.keys

        // Row 5: modifiers, space and arrows (← ↓ → under ⇧ ↑), then 0 and the decimal key.
        r = Row(5)
        r.key("⌃", 1.25)
        r.key("⌥", 1.25)
        r.key("⌘", 1.25)
        r.key("Espacio", 6.25)
        r.key("⌘")
        r.key("Fn")
        r.key("⌃")
        r.key("←")
        r.key("↓")
        r.key("→")
        r.gap(0.25)
        r.key("0", code: VK.keypad0)
        r.key(",", code: VK.keypadDecimal)  // then the lower part of the numpad «Intro»
        keys += r.keys

        return keys
    }

    /// Lays keys out left to right.
    private struct Row {
        let row: Int
        var x = 0.0
        var keys: [KeyCap] = []

        init(_ row: Int) { self.row = row }

        mutating func key(_ label: String, _ width: Double = 1, tall: Bool = false, code: UInt16? = nil) {
            keys.append(KeyCap(label: label, x: x, row: row, width: width, tall: tall, keyCode: code))
            x += width
        }

        mutating func gap(_ width: Double) { x += width }

        mutating func jump(to position: Double) { x = max(x, position) }
    }

    /// Carbon `kVK_*` virtual key codes (Events.h), named by their ANSI position.
    private enum VK {
        static let isoSection: UInt16 = 0x0A
        static let grave: UInt16 = 0x32
        static let digits: [UInt16] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19, 0x1D]
        static let minus: UInt16 = 0x1B
        static let equal: UInt16 = 0x18
        static let qwerty: [UInt16] = [0x0C, 0x0D, 0x0E, 0x0F, 0x11, 0x10, 0x20, 0x22, 0x1F, 0x23]
        static let leftBracket: UInt16 = 0x21
        static let rightBracket: UInt16 = 0x1E
        static let backslash: UInt16 = 0x2A
        static let asdf: [UInt16] = [0x00, 0x01, 0x02, 0x03, 0x05, 0x04, 0x26, 0x28, 0x25]
        static let semicolon: UInt16 = 0x29
        static let quote: UInt16 = 0x27
        static let zxcv: [UInt16] = [0x06, 0x07, 0x08, 0x09, 0x0B, 0x2D, 0x2E]
        static let comma: UInt16 = 0x2B
        static let period: UInt16 = 0x2F
        static let slash: UInt16 = 0x2C
        static let keypadDivide: UInt16 = 0x4B
        static let keypadMultiply: UInt16 = 0x43
        static let keypadMinus: UInt16 = 0x4E
        static let keypadPlus: UInt16 = 0x45
        static let keypadDecimal: UInt16 = 0x41
        static let keypad0: UInt16 = 0x52
        static let keypad1: UInt16 = 0x53
        static let keypad2: UInt16 = 0x54
        static let keypad3: UInt16 = 0x55
        static let keypad4: UInt16 = 0x56
        static let keypad5: UInt16 = 0x57
        static let keypad6: UInt16 = 0x58
        static let keypad7: UInt16 = 0x59
        static let keypad8: UInt16 = 0x5B
        static let keypad9: UInt16 = 0x5C
    }
}
