import Foundation
import Testing
@testable import TeclaKit

// MARK: - TextFormat

@Test func textFormatFillsTheSpecifiersTeclaUses() {
    #expect(TextFormat.format("Quedan %@", ["unos 3 días"]) == "Quedan unos 3 días")
    #expect(TextFormat.format("%ld %%", [88]) == "88 %")
    #expect(TextFormat.format("%d · %lld", [Int32(-7), 1 << 40]) == "-7 · 1099511627776")
    #expect(TextFormat.format("%2$ld の %1$@", ["7", 9]) == "9 の 7")
    #expect(TextFormat.format("%1$ld de %2$ld trozos de %3$@", [10, 37, "0x04"]) == "10 de 37 trozos de 0x04")
    #expect(TextFormat.format("0x%02X", [UInt8(0x0A)]) == "0x0A")
    #expect(TextFormat.format("0x%02X", [UInt8(0xE2)]) == "0xE2")
    #expect(TextFormat.format("%04X:%04X", [UInt16(0x258A), UInt16(0x10C)]) == "258A:010C")
    #expect(TextFormat.format("%@ (%@)", [42, 0.5]) == "42 (0.5)")
}

@Test func textFormatLeavesWhatItDoesNotKnow() {
    #expect(TextFormat.format("100%", []) == "100%")
    #expect(TextFormat.format("%.1f s", [1.5]) == "%.1f s")
    #expect(TextFormat.format("%@ y %@", ["uno"]) == "uno y ")
    #expect(TextFormat.format("sin nada", ["sobra"]) == "sin nada")
}

#if canImport(Darwin)
/// Off Apple's systems `tr` formats with `TextFormat`: for every key and every translation, with
/// sample arguments, it writes what `String(format:)` writes on the Mac.
@Test func textFormatWritesWhatStringFormatWrites() throws {
    var formats = Strings.allKeys
    for table in Strings.tables.values { formats.formUnion(table.values) }
    #expect(formats.count > 2000)
    for format in formats {
        let specifiers = try placeholders(format)
        var cArguments: [any CVarArg] = []
        var arguments: [any TextArgument] = []
        for position in 1..<(specifiers.count + 1) {
            let specifier = try #require(specifiers[position], "«\(format)» skips argument \(position)")
            if specifier.hasSuffix("@") {
                cArguments.append("texto \(position)")
                arguments.append("texto \(position)")
            } else {
                cArguments.append(40 + position)
                arguments.append(40 + position)
            }
        }
        #expect(TextFormat.format(format, arguments) == String(format: format, locale: nil, arguments: cArguments),
                "«\(format)»")
    }
    for value in [0, 0x0A, 0x7F, 0xE2, 0xFF] as [UInt8] {
        #expect(TextFormat.format("0x%02X", [value]) == String(format: "0x%02X", value))
    }
    for value in [0, 0x10C, 0xFA09] as [UInt16] {
        #expect(TextFormat.format("%04X", [value]) == String(format: "%04X", value))
    }
}

/// Off Apple's systems `Localization.list` joins by hand: the same text `ListFormatter` gives.
@Test func listJoinerMatchesListFormatter() {
    let formatter = ListFormatter()
    for language in AppLanguage.allCases {
        formatter.locale = Locale(identifier: language.rawValue)
        for items in [["75"], ["75", "80"], ["0", "1", "2"]] {
            #expect(Localization.joined(items, in: language) == formatter.string(from: items), "\(language) \(items)")
        }
    }
}
#endif

@Test func listJoinerInEveryLanguage() {
    let expected: [AppLanguage: (String, String, String)] = [
        .es: ("0", "0 y 1", "0, 1 y 2"),
        .en: ("0", "0 and 1", "0, 1, and 2"),
        .pt: ("0", "0 e 1", "0, 1 e 2"),
        .zhHans: ("0", "0和1", "0、1和2"),
        .ja: ("0", "0、1", "0、1、2"),
    ]
    for language in AppLanguage.allCases {
        let lists = (Localization.joined(["0"], in: language), Localization.joined(["0", "1"], in: language),
                     Localization.joined(["0", "1", "2"], in: language))
        #expect(lists == expected[language]!, "\(language)")
    }
    #expect(Localization.joined([], in: .es) == "")
}

// MARK: - AppDirectories

@Test func appDataFolderOnEachSystem() {
    let home = URL(fileURLWithPath: "/home/ana", isDirectory: true)
    func data(_ platform: AppDirectories.Platform, _ environment: [String: String] = [:]) -> String {
        AppDirectories.data(on: platform, home: home, environment: { environment[$0] }).path
    }
    #expect(data(.macOS) == "/home/ana/Library/Application Support/Tecla")
    #expect(data(.macOS, ["XDG_DATA_HOME": "/xdg", "APPDATA": "/appdata"]) == "/home/ana/Library/Application Support/Tecla")
    #expect(data(.linux) == "/home/ana/.local/share/Tecla")
    #expect(data(.linux, ["XDG_DATA_HOME": "/srv/datos"]) == "/srv/datos/Tecla")
    // Empty or relative: ignored, as the XDG specification says.
    #expect(data(.linux, ["XDG_DATA_HOME": ""]) == "/home/ana/.local/share/Tecla")
    #expect(data(.linux, ["XDG_DATA_HOME": "datos"]) == "/home/ana/.local/share/Tecla")
    #expect(data(.windows, ["APPDATA": "/appdata"]) == "/appdata/Tecla")
    #expect(data(.windows) == "/home/ana/AppData/Roaming/Tecla")
}

@Test func appDataFolderIsTodaysOnTheMac() {
    #if canImport(Darwin)
    #expect(AppDirectories.Platform.current == .macOS)
    #expect(AppDirectories.data.path
            == FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Application Support/Tecla")
    #elseif os(Linux)
    #expect(AppDirectories.Platform.current == .linux)
    #endif
}
