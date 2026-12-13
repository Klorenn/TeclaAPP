import Testing
@testable import TeclaKit

// MARK: - Labels

@Test func keyLabelsAreMacStyle() {
    #expect(KeyActionText.label(.key(usage: 0x04)) == "A")
    #expect(KeyActionText.label(.key(usage: 0x1D)) == "Z")
    #expect(KeyActionText.label(.key(usage: 0x1E)) == "1")
    #expect(KeyActionText.label(.key(usage: 0x27)) == "0")
    #expect(KeyActionText.label(.key(usage: 0x3A)) == "F1")
    #expect(KeyActionText.label(.key(usage: 0x45)) == "F12")
    #expect(KeyActionText.label(.key(usage: 0x29)) == "⎋ Esc")
    #expect(KeyActionText.label(.key(usage: 0x39)) == "⇪ Bloq Mayús")
    #expect(KeyActionText.label(.key(usage: 0x4C)) == "⌦ Supr")
    #expect(KeyActionText.label(.key(usage: 0x5C)) == "Numérico 4")
    #expect(KeyActionText.label(.modifier(bits: 0x01)) == "⌃ Control")
    #expect(KeyActionText.label(.modifier(bits: 0x02)) == "⇧ Mayús")
    #expect(KeyActionText.label(.modifier(bits: 0x04)) == "⌥ Option")
    #expect(KeyActionText.label(.modifier(bits: 0x08)) == "⌘ Command")
    #expect(KeyActionText.label(.modifier(bits: 0x10)) == "⌃ Control (derecha)")
    #expect(KeyActionText.label(.consumer(usage: 0x00E9)) == "Subir volumen")
    #expect(KeyActionText.label(.consumer(usage: 0x00CD)) == "Reproducir o pausar")
}

@Test func shortcutsUseSymbolsInMacOrder() {
    // ⌃⌥⌦: Ctrl + Alt + Supr, written ⌃ ⌥ ⇧ ⌘ as on a Mac menu.
    #expect(KeyActionText.label(KeyAction(raw: 0x0005_4C00)) == "⌃⌥⌦")
    #expect(KeyActionText.label(KeyAction(raw: 0x0001_0600)) == "⌃C")
    #expect(KeyActionText.label(KeyAction(raw: 0x0001_0029)) == "⌃⎋")
    #expect(KeyActionText.label(KeyAction(raw: 0x0003_2900)) == "⌃⇧⎋")
    #expect(KeyActionText.label(KeyAction(raw: 0x0004_2B00)) == "⌥⇥")
    #expect(KeyActionText.label(KeyAction(raw: 0x0004_3D00)) == "⌥F4")
    #expect(KeyActionText.label(KeyAction(raw: 0x0008_0F00)) == "⌘L")
    #expect(KeyActionText.label(KeyAction(raw: 0x0009_5800)) == "⌃⌘⌤")
    #expect(KeyActionText.label(.combo(modifiers: 0x08, usage: 0x4A, usageInLowByte: false)) == "⌘↖")
    // A key with no symbol keeps its word, after a space.
    #expect(KeyActionText.label(.combo(modifiers: 0x08, usage: 0x49, usageInLowByte: false)) == "⌘ Insertar")
}

@Test func readOnlyActionsHaveLabels() {
    #expect(KeyActionText.label(.fn) == "Fn")
    #expect(KeyActionText.label(.macro(index: 0, count: 3)) == "Macro 1 ×3")
    #expect(KeyActionText.label(.macro(index: 2, count: 1)) == "Macro 3 ×1")
    #expect(KeyActionText.label(.empty) == "Sin función")
    #expect(KeyActionText.label(.other(raw: 0x0700_001D)) == "Función del teclado")
    #expect(KeyActionText.label(.key(usage: 0x87)) == "Tecla de código 0x87")
    #expect(KeyActionText.label(.modifier(bits: 0x03)) == "⌃⇧")
}

@Test func everyLabelIsNonEmptyInEveryLanguage() {
    let extra: [KeyAction] = [.fn, .empty, .macro(index: 0, count: 3), .other(raw: 0x0700_001D), .key(usage: 0x87),
                              .modifier(bits: 0x80), .consumer(usage: 0x0001)]
    for language in AppLanguage.allCases {
        Localization.withLanguage(language) {
            let labels = (KeyActionCatalog.assignable + extra).map(KeyActionText.label)
            for (action, label) in zip(KeyActionCatalog.assignable + extra, labels) {
                #expect(!label.trimmingCharacters(in: .whitespaces).isEmpty, "\(language) \(action)")
            }
            // Each assignable action reads differently from the others.
            let assignable = labels.prefix(KeyActionCatalog.assignable.count)
            #expect(Set(assignable).count == assignable.count, "\(language)")
            for group in KeyActionGroup.allCases { #expect(!group.title.isEmpty, "\(language) \(group)") }
        }
    }
    Localization.withLanguage(.en) {
        #expect(KeyActionText.label(.modifier(bits: 0x02)) == "⇧ Shift")
        #expect(KeyActionText.label(.key(usage: 0x39)) == "⇪ Caps Lock")
        #expect(KeyActionText.label(.consumer(usage: 0x00E9)) == "Volume Up")
        #expect(KeyActionText.label(.modifier(bits: 0x40)) == "⌥ Option (right)")
        #expect(KeyActionText.label(.key(usage: 0x04)) == "A")
    }
    Localization.withLanguage(.ja) {
        #expect(KeyActionText.label(.macro(index: 0, count: 3)) == "マクロ1 ×3")
    }
}

// MARK: - Groups

@Test func everyAssignableActionIsInExactlyOneGroup() {
    let grouped = KeyActionText.groups
    let all = grouped.flatMap(\.actions)
    #expect(all.count == KeyActionCatalog.assignable.count)
    #expect(Set(all) == Set(KeyActionCatalog.assignable))
    for action in KeyActionCatalog.assignable {
        #expect(KeyActionText.group(of: action) != nil, "\(action)")
    }
    #expect(grouped.map(\.group) == KeyActionGroup.allCases)
    #expect(grouped.allSatisfy { !$0.actions.isEmpty })
}

@Test func groupsHoldWhatTheirNamesSay() {
    func members(_ group: KeyActionGroup) -> [KeyAction] { KeyActionText.groups.first { $0.group == group }?.actions ?? [] }
    #expect(members(.lettersAndDigits).count == 36)
    #expect(members(.modifiers).count == 7)
    #expect(members(.functionRow).prefix(12).map(KeyActionText.label) == (1...12).map { "F\($0)" })
    #expect(members(.numericPad).count == 17)
    #expect(members(.media).count == 9)
    // What macOS does nothing with, last and apart, so nobody picks it expecting it to work.
    #expect(Set(members(.windowsOnly)) == Set([0x0183, 0x018A, 0x0192, 0x0194, 0x0223, 0x022A].map {
        KeyAction.consumer(usage: $0)
    }))
    #expect(KeyActionGroup.allCases.last == .windowsOnly)
    #expect(members(.shortcuts).count == 30)
    #expect(members(.navigation).count == 8)
    #expect(members(.media).first == .consumer(usage: 0x00CD))
    #expect(KeyActionText.group(of: .fn) == nil)
    #expect(KeyActionText.group(of: .macro(index: 0, count: 1)) == nil)
}

@Test func searchMatchesLabelsAndGroupsLoosely() {
    #expect(KeyActionText.matches(.consumer(usage: 0x00E9), query: "volumen"))
    #expect(KeyActionText.matches(.consumer(usage: 0x00E9), query: "  VOLUMEN "))
    #expect(KeyActionText.matches(.key(usage: 0x5C), query: "numerico"))
    #expect(KeyActionText.matches(.consumer(usage: 0x00E9), query: "multimedia"))
    #expect(KeyActionText.matches(.key(usage: 0x04), query: ""))
    #expect(!KeyActionText.matches(.key(usage: 0x04), query: "volumen"))
    #expect(KeyActionText.matches(.modifier(bits: 0x01), query: "⌃"))
}
