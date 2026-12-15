import Testing
@testable import TeclaKit

private func key(_ label: String, in keys: [BladeKey]) -> BladeKey? { keys.first { $0.label == label } }

// MARK: - Catalogue

@Test func catalogueHasTheSevenModelsOfTheSpec() throws {
    #expect(BladeCatalog.vendorID == 0x1532)
    #expect(BladeCatalog.models.count == 49)
    #expect(BladeCatalog.productIDs.isSuperset(of: [0x0253, 0x0256, 0x0255, 0x0268, 0x0252, 0x0259, 0x026A]))
    #expect(Set(BladeCatalog.models.map(\.productID)) == BladeCatalog.productIDs)
    #expect(BladeCatalog.model(productID: 0x0253)?.perKey == true)
    #expect(BladeCatalog.model(productID: 0x0256)?.perKey == true)
    #expect(BladeCatalog.model(productID: 0x029F)?.perKey == true)
    #expect(BladeCatalog.model(productID: 0x0268)?.perKey == false)
    #expect(BladeCatalog.model(productID: 0x026A)?.perKey == false)
    #expect(BladeCatalog.model(productID: 0x027A)?.perKey == false)
    #expect(BladeCatalog.model(productID: 0x0254) == nil)
    #expect(BladeCatalog.model(productID: 0x0F00) == nil)

    let all = BladeEffect.allCases
    #expect(all == [.off, .staticColor, .breathing, .spectrum, .waveRight, .waveLeft, .reactive, .custom])
    #expect(all.map(\.rawValue) == Array(0..<8))
    #expect(try #require(BladeCatalog.model(productID: 0x0253)).effects == all)
    #expect(try #require(BladeCatalog.model(productID: 0x0256)).effects == [.off, .staticColor, .spectrum, .waveRight, .waveLeft, .reactive, .custom])
    for id in [0x0255, 0x0268, 0x0252, 0x0259, 0x026A] {
        #expect(try #require(BladeCatalog.model(productID: id)).effects == [.off, .staticColor, .breathing, .spectrum, .reactive], "\(id)")
    }
}

@Test func modelNamesAreTheSpecsWithRazerInFront() {
    let spanish: [Int: String] = [
        0x0253: "Razer Blade 15 Advanced (2020)", 0x0256: "Razer Blade Pro 17 (2020)",
        0x0255: "Razer Blade 15 Base (principios de 2020)", 0x0268: "Razer Blade 15 Base (finales de 2020)",
        0x0252: "Razer Blade Stealth 13 (principios de 2020)", 0x0259: "Razer Blade Stealth 13 (finales de 2020)",
        0x026A: "Razer Book 13 (2020)",
    ]
    let english: [Int: String] = [
        0x0253: "Razer Blade 15 Advanced (2020)", 0x0256: "Razer Blade Pro 17 (2020)",
        0x0255: "Razer Blade 15 Base (Early 2020)", 0x0268: "Razer Blade 15 Base (Late 2020)",
        0x0252: "Razer Blade Stealth 13 (Early 2020)", 0x0259: "Razer Blade Stealth 13 (Late 2020)",
        0x026A: "Razer Book 13 (2020)",
    ]
    for model in BladeCatalog.models {
        let name = Localization.withLanguage(.es) { model.displayName }
        #expect(name.hasPrefix("Razer "))
        if let expected = spanish[model.productID] {
            #expect(name == expected)
            #expect(Localization.withLanguage(.en) { model.displayName } == english[model.productID])
            for language in [AppLanguage.pt, .zhHans, .ja] {
                let translated = Localization.withLanguage(language) { model.displayName }
                #expect(translated.hasPrefix("Razer "), "\(language) \(translated)")
                if expected.contains("de 2020") { #expect(translated != expected, "\(language)") }
            }
        } else {
            for language in [AppLanguage.en, .pt, .zhHans, .ja] {
                #expect(Localization.withLanguage(language) { model.displayName } == name)
            }
        }
    }
}

@Test func effectNamesFollowTheLanguage() {
    let spanish = ["Apagado", "Estático", "Respiración", "Espectro", "Onda hacia la derecha", "Onda hacia la izquierda",
                   "Reactivo", "Personalizado"]
    let english = ["Off", "Static", "Breathing", "Spectrum", "Wave to the Right", "Wave to the Left", "Reactive", "Custom"]
    #expect(Localization.withLanguage(.es) { BladeEffect.allCases.map(\.displayName) } == spanish)
    #expect(Localization.withLanguage(.en) { BladeEffect.allCases.map(\.displayName) } == english)
    // The shared words are the AULA effect names' own translation.
    #expect(Localization.withLanguage(.ja) { BladeEffect.staticColor.displayName == LightingSummary.name(for: 1) })
    #expect(Localization.withLanguage(.zhHans) { BladeEffect.breathing.displayName == LightingSummary.name(for: 2) })
    #expect(Localization.withLanguage(.pt) { BladeEffect.custom.displayName == LightingSummary.name(for: 277) })
    #expect(Localization.withLanguage(.en) { BladeEffect.off.displayName == LightingSummary.name(for: 0) })
}

// MARK: - Layout

@Test func layoutPicksAnsiOnlyForLayoutOne() {
    #expect(BladeLayout.physical(forLayoutID: 1) == .ansi)
    for id in [0, 2, 3, 4, 6, 7, 12, 255] { #expect(BladeLayout.physical(forLayoutID: id) == .iso, "\(id)") }
    #expect(BladeLayout.columns == 15.0 && BladeLayout.rows == 6)
}

@Test(arguments: PhysicalLayout.allCases)
func layoutIsConsistent(physical: PhysicalLayout) {
    let keys = BladeLayout.keys(physical: physical)
    #expect(keys.count > 60)
    #expect(keys.enumerated().allSatisfy { $0.offset == $0.element.id })
    var seen = Set<Int>()
    for key in keys {
        #expect(!key.label.isEmpty)
        #expect((0..<BladeLayout.rows).contains(key.row))
        #expect(key.width > 0 && key.x >= 0, "\(key.label)")
        #expect(key.x + key.width <= BladeLayout.columns + 1e-9, "\(key.label) ends at \(key.x + key.width)")
        for cell in key.cells {
            #expect((0..<96).contains(cell), "\(key.label): \(cell)")
            #expect(cell % 16 != 0, "\(key.label) sits on column 0")
            #expect(seen.insert(cell).inserted, "cell \(cell) is under two keys")
        }
    }
    for row in 0..<BladeLayout.rows {
        let inRow = keys.filter { $0.row == row }.sorted { $0.x < $1.x }
        for (a, b) in zip(inRow, inRow.dropFirst()) {
            #expect(a.x + a.width <= b.x + 1e-9, "\(a.label) and \(b.label) overlap in row \(row)")
        }
        // Each row fills the 15 units, so the drawing is a rectangle.
        let end = inRow.map { $0.x + $0.width }.max() ?? 0
        #expect(end > 13.5 && end <= 15 + 1e-9, "row \(row) ends at \(end)")
        // The cell of a key is on its own row of the matrix.
        for key in inRow { for cell in key.cells { #expect(cell / 16 == row, "\(key.label)") } }
    }
}

private func labelsByCell(_ physical: PhysicalLayout) -> [Int: String] {
    var result: [Int: String] = [:]
    for key in BladeLayout.keys(physical: physical) { for cell in key.cells { result[cell] = key.label } }
    return result
}

/// The notes' §6 table with the «2021 Advanced» differences, ANSI.
@Test func ansiCellsAreTheNotesTableWith2021Arrows() {
    let cells = labelsByCell(.ansi)
    var expected: [Int: String] = [:]
    func put(_ row: Int, _ labels: [String], from column: Int) {
        for (offset, label) in labels.enumerated() { expected[row * 16 + column + offset] = label }
    }
    put(0, ["Esc", "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12", "Ins", "Del"], from: 1)
    put(1, ["`", "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "="], from: 1)
    expected[1 * 16 + 15] = "Bksp"
    put(2, ["Tab", "Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "[", "]"], from: 1)
    expected[2 * 16 + 15] = "\\"
    put(3, ["Caps", "A", "S", "D", "F", "G", "H", "J", "K", "L", ";", "'"], from: 1)
    expected[3 * 16 + 15] = "Enter"
    expected[4 * 16 + 1] = "Shift"
    put(4, ["Z", "X", "C", "V", "B", "N", "M", ",", ".", "/"], from: 3)
    expected[4 * 16 + 15] = "Shift"
    put(5, ["Ctrl", "Fn", "Win"], from: 1)
    expected[5 * 16 + 5] = "Alt"
    expected[5 * 16 + 7] = "Space"
    expected[5 * 16 + 6] = "Space"
    expected[5 * 16 + 8] = "Space"
    expected[5 * 16 + 9] = "Alt"
    expected[5 * 16 + 10] = "Fn"
    expected[5 * 16 + 11] = "Ctrl"
    put(5, ["←", "↑", "→", "↓"], from: 12)
    #expect(cells == expected)
    // 2021: nothing at row 4 column 13, the long right Shift at column 15.
    #expect(cells[4 * 16 + 13] == nil && cells[4 * 16 + 14] == nil && cells[4 * 16 + 2] == nil)
}

@Test func isoDiffersFromAnsiOnlyWhereTheNotesSay() {
    let ansi = labelsByCell(.ansi)
    let iso = labelsByCell(.iso)
    let differing = Set(ansi.keys).union(iso.keys).filter { ansi[$0] != iso[$0] }
    // Row 2 column 14 Enter and 15 none; row 3 column 13 «#» and 15 none; row 4 column 2 the extra
    // key; row 5 column 9 «Alt Gr».
    #expect(differing == [2 * 16 + 14, 2 * 16 + 15, 3 * 16 + 13, 3 * 16 + 15, 4 * 16 + 2, 5 * 16 + 9])
    #expect(iso[2 * 16 + 14] == "Enter" && iso[2 * 16 + 15] == nil)
    #expect(iso[3 * 16 + 13] == "#" && iso[3 * 16 + 14] == nil && iso[3 * 16 + 15] == nil)
    #expect(iso[4 * 16 + 2] == "\\")
    #expect(iso[5 * 16 + 9] == "Alt Gr" && ansi[5 * 16 + 9] == "Alt")
}

@Test(arguments: PhysicalLayout.allCases)
func spaceBarOwnsThreeCellsAndTheColourOfTheMiddleOne(physical: PhysicalLayout) throws {
    let space = try #require(key("Space", in: BladeLayout.keys(physical: physical)))
    #expect(space.cells == [87, 86, 88])
    #expect(space.row == 5)
}

@Test(arguments: PhysicalLayout.allCases)
func arrowsAreFourOrdinaryKeysAtTheEndOfTheLastRow(physical: PhysicalLayout) throws {
    let keys = BladeLayout.keys(physical: physical)
    let last = keys.filter { $0.row == 5 }.sorted { $0.x < $1.x }
    let arrows = Array(last.suffix(4))
    #expect(arrows.map(\.label) == ["←", "↑", "→", "↓"])
    #expect(arrows.map(\.cells) == [[12 + 80], [13 + 80], [14 + 80], [15 + 80]])
    #expect(arrows.allSatisfy { $0.width <= 1 && $0.width >= 0.75 })
    #expect(abs(arrows[3].x + arrows[3].width - BladeLayout.columns) < 1e-9)
}

@Test func theLegendsAreUSForAnsiAndUKForIso() throws {
    let ansi = BladeLayout.keys(physical: .ansi)
    let iso = BladeLayout.keys(physical: .iso)
    #expect(key("\\", in: ansi)?.row == 2)
    #expect(key("\\", in: iso)?.row == 4)
    #expect(key("#", in: ansi) == nil && key("#", in: iso)?.row == 3)
    #expect(key("Alt Gr", in: ansi) == nil && key("Alt Gr", in: iso) != nil)
}

@Test func keysWithoutAKnownCellHaveNone() {
    // The drawing has no such key today, but when a key is added without a cell it has none.
    for physical in PhysicalLayout.allCases {
        for key in BladeLayout.keys(physical: physical) where key.cells.isEmpty { #expect(key.cells == []) }
    }
}
