import TeclaKit

/// How «Macros» names a macro's steps and the keys it can add: the Mac's window and the
/// desktop window's bridge write them the same.
enum MacroText {
    /// «Pulsar ⇧ Mayús», «Soltar A».
    static func label(_ event: MacroEvent) -> String {
        let name = keyName(event.kind, code: event.code)
        return event.down ? tr("Pulsar %@", name) : tr("Soltar %@", name)
    }

    /// The key's name as «Teclas» writes it (`KeyActionText`). Modifier codes are the library's
    /// (`MacroEvent.modifierCodes`, HID order: E0 ⌃ … E3 ⌘, E4…E6 the right ones), each the
    /// keymap's modifier bit of the same place.
    static func keyName(_ kind: MacroEvent.Kind, code: UInt8) -> String {
        switch kind {
        case .key: KeyActionText.label(.key(usage: code))
        case .modifier:
            if let bit = MacroEvent.modifierCodes.firstIndex(of: code) {
                KeyActionText.label(.modifier(bits: 1 << UInt8(bit)))
            } else {
                KeyActionText.label(.key(usage: code))
            }
        }
    }

    struct AddableKey {
        let kind: MacroEvent.Kind
        let code: UInt8
    }

    /// `KeyActionText.groups` narrowed to the keys and modifiers the library writes in a macro.
    static var addableGroups: [(title: String, keys: [AddableKey])] {
        KeyActionText.groups.compactMap { entry in
            let keys: [AddableKey] = entry.actions.compactMap { action in
                switch action {
                case .key(let usage) where MacroEvent.keyCodes.contains(usage):
                    AddableKey(kind: .key, code: usage)
                case .modifier(let bits) where bits.nonzeroBitCount == 1:
                    MacroEvent.modifierCodes.indices.contains(bits.trailingZeroBitCount)
                        ? AddableKey(kind: .modifier, code: MacroEvent.modifierCodes[bits.trailingZeroBitCount]) : nil
                default: nil
                }
            }
            return keys.isEmpty ? nil : (entry.group.title, keys)
        }
    }
}
