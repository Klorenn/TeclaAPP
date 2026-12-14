import Foundation

/// Where an assignable action is listed in «Teclas». Every action of `KeyActionCatalog` is in
/// exactly one, in this order.
public enum KeyActionGroup: CaseIterable, Hashable, Sendable {
    /// `windowsOnly`: consumer keys macOS does nothing with (calculator, mail…), listed last and
    /// apart so nobody picks one expecting it to work on a Mac.
    case lettersAndDigits, symbols, editing, modifiers, functionRow, navigation, numericPad, media, shortcuts,
         windowsOnly

    /// In `Localization.current`.
    public var title: String {
        switch self {
        case .lettersAndDigits: tr("Letras y números")
        case .symbols: tr("Signos")
        case .editing: tr("Edición")
        case .modifiers: tr("Modificadores")
        case .functionRow: tr("Fila de funciones")
        case .navigation: tr("Navegación")
        case .numericPad: tr("Teclado numérico")
        case .media: tr("Multimedia")
        case .shortcuts: tr("Atajos")
        case .windowsOnly: tr("Solo en Windows")
        }
    }
}

/// What a key does, as a Mac user reads it: modifiers as on a Mac keyboard («⌃ Control»,
/// «⌥ Option», «⌘ Command», «⇧ Mayús»), shortcuts as in a Mac menu («⌃⌥⌦», «⌘L»), media keys
/// in words («Subir volumen»). Letters, digits, signs and F-keys are not translated. Built on
/// each call, in `Localization.current`.
public enum KeyActionText {
    public static func label(_ action: KeyAction) -> String {
        switch action {
        case .key(let usage): keyName(usage)
        case .modifier(let bits): modifierName(bits)
        case .combo(let modifiers, let usage, _): shortcut(modifiers: modifiers, usage: usage)
        case .consumer(let usage): consumerName(usage) ?? tr("Función del teclado")
        case .macro(let index, let count): tr("Macro %ld ×%ld", Int(index) + 1, Int(count))
        case .fn: tr("Fn")
        case .empty: tr("Sin función")
        case .other: tr("Función del teclado")
        }
    }

    /// The group an action is listed in; `nil` for what is never offered (Fn, macros, empty…).
    public static func group(of action: KeyAction) -> KeyActionGroup? {
        switch action {
        case .key(let usage):
            switch usage {
            case 0x04...0x27: .lettersAndDigits
            case 0x2D...0x31, 0x33...0x38, 0x64: .symbols
            case 0x28...0x2C, 0x39, 0x49, 0x4C, 0x65: .editing
            case 0x3A...0x48: .functionRow
            case 0x4A, 0x4B, 0x4D...0x52: .navigation
            case 0x53...0x63: .numericPad
            default: nil
            }
        case .modifier(let bits): bits.nonzeroBitCount == 1 ? .modifiers : nil
        case .combo: .shortcuts
        case .consumer(let usage):
            consumerName(usage) == nil ? nil : windowsOnlyUsages.contains(usage) ? .windowsOnly : .media
        case .macro, .fn, .empty, .other: nil
        }
    }

    /// `KeyActionCatalog.assignable` by group, in `KeyActionGroup` order; within a group in the
    /// catalog's order, except the media keys, playback first.
    public static var groups: [(group: KeyActionGroup, actions: [KeyAction])] {
        KeyActionGroup.allCases.map { group in
            var actions = KeyActionCatalog.assignable.filter { Self.group(of: $0) == group }
            if group == .media || group == .windowsOnly {
                actions.sort { mediaOrder.firstIndex(of: $0.raw & 0xFFFF) ?? .max < mediaOrder.firstIndex(of: $1.raw & 0xFFFF) ?? .max }
            }
            return (group, actions)
        }
    }

    /// Whether `query` (trimmed; case, accents and width ignored) is in the action's label or
    /// its group's title. An empty query matches everything.
    public static func matches(_ action: KeyAction, query: String) -> Bool {
        let wanted = fold(query.trimmingCharacters(in: .whitespaces))
        guard !wanted.isEmpty else { return true }
        return fold(label(action)).contains(wanted) || group(of: action).map { fold($0.title).contains(wanted) } == true
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    // MARK: - Keys

    private static func keyName(_ usage: UInt8) -> String {
        if let plain = plainKey(usage) { return plain }
        switch usage {
        case 0x28: return "↩ " + tr("Intro")
        case 0x29: return "⎋ Esc"
        case 0x2A: return "⌫ " + tr("Retroceso")
        case 0x2B: return "⇥ " + tr("Tab")
        case 0x2C: return tr("Espacio")
        case 0x39: return "⇪ " + tr("Bloq Mayús")
        case 0x46: return tr("Impr Pant")
        case 0x47: return tr("Bloq Despl")
        case 0x48: return tr("Pausa")
        case 0x49: return tr("Insertar")
        case 0x4A: return "↖ " + tr("Inicio")
        case 0x4B: return "⇞ " + tr("RePág")
        case 0x4C: return "⌦ " + tr("Supr")
        case 0x4D: return "↘ " + tr("Fin")
        case 0x4E: return "⇟ " + tr("AvPág")
        case 0x4F: return "→ " + tr("Derecha")
        case 0x50: return "← " + tr("Izquierda")
        case 0x51: return "↓ " + tr("Abajo")
        case 0x52: return "↑ " + tr("Arriba")
        case 0x53: return tr("Bloq Num")
        case 0x54...0x63: return tr("Numérico %@", keypadKey(usage))
        case 0x64: return tr("Tecla ISO junto a ⇧")
        case 0x65: return tr("Menú contextual")
        default: return tr("Tecla de código %@", TextFormat.format("0x%02X", [usage]))
        }
    }

    /// Letters, digits, signs (as on a US keyboard) and F1–F12: the same in every language.
    private static func plainKey(_ usage: UInt8) -> String? {
        switch usage {
        case 0x04...0x1D: String(UnicodeScalar(UInt8(ascii: "A") + usage - 0x04))
        case 0x1E...0x26: String(usage - 0x1D)
        case 0x27: "0"
        case 0x3A...0x45: "F\(usage - 0x39)"
        default: signs[usage]
        }
    }

    private static let signs: [UInt8: String] = [
        0x2D: "-", 0x2E: "=", 0x2F: "[", 0x30: "]", 0x31: "\\", 0x33: ";", 0x34: "'", 0x35: "`",
        0x36: ",", 0x37: ".", 0x38: "/",
    ]

    private static func keypadKey(_ usage: UInt8) -> String {
        switch usage {
        case 0x54: "/"
        case 0x55: "*"
        case 0x56: "-"
        case 0x57: "+"
        case 0x58: tr("Intro")
        case 0x59...0x61: String(usage - 0x58)
        case 0x62: "0"
        default: "."
        }
    }

    /// The key inside a shortcut: its Mac symbol, or its plain legend; `nil` for a word.
    private static func keySymbol(_ usage: UInt8) -> String? {
        switch usage {
        case 0x28: "↩"
        case 0x29: "⎋"
        case 0x2A: "⌫"
        case 0x2B: "⇥"
        case 0x4A: "↖"
        case 0x4B: "⇞"
        case 0x4C: "⌦"
        case 0x4D: "↘"
        case 0x4E: "⇟"
        case 0x4F: "→"
        case 0x50: "←"
        case 0x51: "↓"
        case 0x52: "↑"
        case 0x58: "⌤"
        default: plainKey(usage)
        }
    }

    // MARK: - Modifiers

    /// One bit, left or right: «⌃ Control», «⌥ Option (derecha)»…; several: their symbols.
    private static func modifierName(_ bits: UInt8) -> String {
        let left: String? = switch bits {
        case 0x01, 0x10: "⌃ Control"
        case 0x02, 0x20: "⇧ " + tr("Mayús")
        case 0x04, 0x40: "⌥ Option"
        case 0x08, 0x80: "⌘ Command"
        default: nil
        }
        guard let left else { return modifierSymbols(bits) }
        return bits >= 0x10 ? tr("%@ (derecha)", left) : left
    }

    /// ⌃ ⌥ ⇧ ⌘, in the order a Mac writes them, for the bits of either side.
    private static func modifierSymbols(_ bits: UInt8) -> String {
        let either = bits | bits >> 4
        return [(0x01, "⌃"), (0x04, "⌥"), (0x02, "⇧"), (0x08, "⌘")]
            .filter { either & UInt8($0.0) != 0 }.map(\.1).joined()
    }

    private static func shortcut(modifiers: UInt8, usage: UInt8) -> String {
        let symbols = modifierSymbols(modifiers)
        if let key = keySymbol(usage) { return symbols + key }
        return symbols + " " + keyName(usage)
    }

    // MARK: - Media

    /// Application-launch and browser keys: Windows acts on them, macOS does not.
    private static let windowsOnlyUsages: Set<UInt16> = [0x0183, 0x018A, 0x0192, 0x0194, 0x0223, 0x022A]

    /// Playback first, then volume, brightness and the app keys.
    private static let mediaOrder: [UInt32] = [0x00CD, 0x00B6, 0x00B5, 0x00B7, 0x00E2, 0x00EA, 0x00E9, 0x0070, 0x006F,
                                               0x0183, 0x018A, 0x0192, 0x0194, 0x0223, 0x022A]

    private static func consumerName(_ usage: UInt16) -> String? {
        switch usage {
        case 0x006F: tr("Subir brillo")
        case 0x0070: tr("Bajar brillo")
        case 0x00B5: tr("Pista siguiente")
        case 0x00B6: tr("Pista anterior")
        case 0x00B7: tr("Detener")
        case 0x00CD: tr("Reproducir o pausar")
        case 0x00E2: tr("Silenciar")
        case 0x00E9: tr("Subir volumen")
        case 0x00EA: tr("Bajar volumen")
        case 0x0183: tr("Reproductor multimedia")
        case 0x018A: tr("Correo")
        case 0x0192: tr("Calculadora")
        case 0x0194: tr("Explorador de archivos")
        case 0x0223: tr("Inicio del navegador")
        case 0x022A: tr("Favoritos del navegador")
        default: nil
        }
    }
}
