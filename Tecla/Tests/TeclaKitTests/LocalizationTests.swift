import Foundation
import Testing
@testable import TeclaKit

// These tests never set `Localization.current`: the other tests run in parallel and expect
// Spanish. `Localization.withLanguage` changes the language for one task only.

// MARK: - Choosing the language

@Test func preferredLanguageMatchesByLanguageCode() {
    #expect(AppLanguage.preferred(from: ["es-ES"]) == .es)
    #expect(AppLanguage.preferred(from: ["es"]) == .es)
    #expect(AppLanguage.preferred(from: ["es_419"]) == .es)
    #expect(AppLanguage.preferred(from: ["en-GB"]) == .en)
    #expect(AppLanguage.preferred(from: ["pt-PT"]) == .pt)
    #expect(AppLanguage.preferred(from: ["pt-BR"]) == .pt)
    #expect(AppLanguage.preferred(from: ["zh-Hans-CN"]) == .zhHans)
    // Traditional Chinese gets Simplified: the closest there is.
    #expect(AppLanguage.preferred(from: ["zh-Hant-TW"]) == .zhHans)
    #expect(AppLanguage.preferred(from: ["zh-HK"]) == .zhHans)
    #expect(AppLanguage.preferred(from: ["ja-JP"]) == .ja)
    #expect(AppLanguage.preferred(from: ["JA"]) == .ja)
}

@Test func preferredLanguageTakesTheFirstMatchOrEnglish() {
    #expect(AppLanguage.preferred(from: ["fr-FR", "ja-JP", "es-ES"]) == .ja)
    #expect(AppLanguage.preferred(from: ["de-DE", "fr"]) == .en)
    #expect(AppLanguage.preferred(from: []) == .en)
    // A language code only: «jam» (Jamaican Creole) is not Japanese.
    #expect(AppLanguage.preferred(from: ["jam", "esu"]) == .en)
}

@Test func languagesInTheirOwnNamesAndOrder() {
    #expect(AppLanguage.allCases.map(\.nativeName) == ["English", "Español", "Português", "简体中文", "日本語"])
    #expect(AppLanguage.allCases.map(\.rawValue) == ["en", "es", "pt-BR", "zh-Hans", "ja"])
}

// MARK: - Looking up

private let fakeTables: [AppLanguage: [String: String]] = [
    .en: ["Brillo": "Brightness", "Solo en inglés": "English only", "Quedan %@": "%@ left",
          "%1$@ de %2$ld": "%1$@ of %2$ld"],
    .ja: ["Brillo": "明るさ", "%1$@ de %2$ld": "%2$ld の %1$@"],
]

@Test func spanishIsTheKeyItself() {
    #expect(Localization.lookup("Brillo", in: .es, tables: fakeTables) == "Brillo")
    #expect(Localization.lookup("Sin entrada", in: .es, tables: fakeTables) == "Sin entrada")
}

@Test func missingEntriesFallBackToEnglishThenToTheKey() {
    #expect(Localization.lookup("Brillo", in: .ja, tables: fakeTables) == "明るさ")
    #expect(Localization.lookup("Solo en inglés", in: .ja, tables: fakeTables) == "English only")
    #expect(Localization.lookup("Solo en inglés", in: .pt, tables: fakeTables) == "English only")
    #expect(Localization.lookup("Sin entrada", in: .ja, tables: fakeTables) == "Sin entrada")
    #expect(Localization.lookup("Sin entrada", in: .en, tables: fakeTables) == "Sin entrada")
}

@Test func formatsFillTheTranslationInItsOwnOrder() {
    #expect(Localization.format("Quedan %@", in: .es, tables: fakeTables, ["unos 3 días"]) == "Quedan unos 3 días")
    #expect(Localization.format("Quedan %@", in: .en, tables: fakeTables, ["about 3 days"]) == "about 3 days left")
    #expect(Localization.format("%1$@ de %2$ld", in: .ja, tables: fakeTables, ["7", 9]) == "9 の 7")
    #expect(Localization.format("%ld %%", in: .es, tables: fakeTables, [88]) == "88 %")
}

@Test func spanishByDefaultAndPerTaskOverride() {
    #expect(Localization.current == .es)
    #expect(tr("Brillo") == "Brillo")
    Localization.withLanguage(.en) {
        #expect(Localization.current == .en)
        #expect(tr("Brillo") == "Brightness")
        #expect(tr("Efecto %ld", 99) == "Effect 99")
    }
    #expect(Localization.current == .es)
    #expect(tr("Efecto %ld", 99) == "Efecto 99")
}

// MARK: - The tables

private let translated: [AppLanguage] = [.en, .pt, .zhHans, .ja]

@Test func everyTableHasTheSameKeys() throws {
    #expect(!Strings.allKeys.isEmpty)
    for language in translated {
        let table = try #require(Strings.tables[language])
        #expect(Set(table.keys) == Strings.allKeys, "\(language)")
        let missing = Strings.allKeys.subtracting(table.keys).sorted()
        let extra = Set(table.keys).subtracting(Strings.allKeys).sorted()
        #expect(missing.isEmpty && extra.isEmpty, "\(language): missing \(missing), extra \(extra)")
    }
}

/// Every `tr("…")` in `Sources/` has its key in every table, every key is used, and `tr` only
/// ever gets a string literal.
@Test func everyCallIsTranslated() throws {
    let calls = try sourceCalls()
    #expect(calls.keys.count > 200)
    for (key, files) in calls.sorted(by: { $0.key < $1.key }) {
        for language in translated {
            #expect(Strings.tables[language]?[key] != nil, "\(language) lacks «\(key)» (\(files.sorted()))")
        }
    }
    let unused = Strings.allKeys.subtracting(calls.keys).sorted()
    #expect(unused.isEmpty, "keys no `tr` uses: \(unused)")
}

@Test func placeholdersMatchTheKey() throws {
    for key in Strings.allKeys {
        let expected = try placeholders(key)
        for language in translated {
            let value = try #require(Strings.tables[language]?[key])
            #expect(try placeholders(value) == expected, "\(language): «\(key)» → «\(value)»")
        }
    }
}

/// Words that are the same in Spanish and the language; nothing else may be left as the key.
private let sameAsSpanish: [AppLanguage: Set<String>] = [
    .en: ["Tab", "Fn", "General", "Macros", "Color", "Multicolor", "Firmware", "Cable", "Cable: %@",
          "%@ · firmware %@", "Firmware: %@", "Error: %@", "%ld min", "%ld h %ld min"],
    .pt: ["Tab", "Fn", "Macros", "Teclas", "Teclado", "Diagnóstico", "Aplicar", "Cancelar", "Continuar",
          "Personalizado", "Estático", "Verde", "Turquesa", "Azul", "Sistema", "Claro", "Idioma", "Modelo",
          "Código", "Firmware", "Modelo: %@", "Mapa de teclas: %@", "Código: %@", "Firmware: %@",
          "Receptor: %@", "Receptor 2.4G",
          "%@ · receptor 2.4G", "%@ · firmware %@", "Código %@ · firmware %@", "Tecla · diagnóstico",
          "Automática (detectada: %@)", "Teclado AULA (%@:%@)", "Aviso: %@", "enviado: %@", "%ld de %ld",
          "Pintar", "%ld min", "%ld h %ld min", "menos de 1 h", "menos de 1 hora"],
    .zhHans: ["Tab", "Fn"],
    .ja: ["Tab", "Fn"],
]

@Test func noValueIsEmptyOrLeftInSpanish() throws {
    for language in translated {
        let table = try #require(Strings.tables[language])
        let allowed = sameAsSpanish[language] ?? []
        for (key, value) in table {
            #expect(!value.trimmingCharacters(in: .whitespaces).isEmpty, "\(language): «\(key)» is empty")
            #expect(value != key || allowed.contains(key), "\(language): «\(key)» is still in Spanish")
        }
        // The allow-list only names keys that really are the same.
        for key in allowed { #expect(table[key] == key, "\(language): «\(key)» is no longer the same") }
    }
}

/// Each language's own quotation marks, never the Spanish « ».
@Test func quotationMarksAreEachLanguagesOwn() throws {
    for language in translated {
        let table = try #require(Strings.tables[language])
        for (key, value) in table where value.contains("«") || value.contains("»") {
            Issue.record("\(language): «\(key)» → \(value)")
        }
    }
    #expect(Localization.lookup("Con «Multicolor» cada tecla lleva su propio color; el color elegido se usa en la vista previa.",
                                in: .ja).contains("「マルチカラー」"))
}

// MARK: - Spot checks

@Test func batteryLinesInEveryLanguage() {
    let charging = BatteryStatus(percent: 88, isCharging: true)
    let discharging = BatteryStatus(percent: 87, isCharging: false)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let in74 = BatteryEstimate.chargingUntil(now.addingTimeInterval(74 * 60))
    Localization.withLanguage(.en) {
        #expect(StatusFormatter.menuTitle(discharging) == "87%")
        #expect(StatusFormatter.batteryLine(charging, estimate: in74, now: now) == "Charging · full in about 1 h 14 min (approx.)")
        #expect(StatusFormatter.batteryLine(discharging, estimate: .timeLeft(4 * 86_400)) == "About 4 days remaining")
        #expect(StatusFormatter.batteryLine(discharging, estimate: .timeLeftApprox(0)) == "Less than 1 h remaining (approx.)")
        #expect(StatusFormatter.batteryText(discharging, estimate: .timeLeft(4 * 86_400)) == "87% · about 4 days remaining")
        #expect(StatusFormatter.batteryAccessibilityLabel(charging, estimate: .timeToFull(40 * 60))
                == "Battery 88%, charging, full in about 40 minutes")
        #expect(StatusFormatter.detail(.connected(.f99Pro), battery: charging) == "AULA F99 Pro · 2.4G receiver · 88% · charging")
    }
    Localization.withLanguage(.pt) {
        #expect(StatusFormatter.batteryLine(discharging, estimate: .timeLeft(4 * 86_400)) == "Restam cerca de 4 dias")
        #expect(StatusFormatter.batteryLine(charging, estimate: .full) == "Carregado")
        #expect(StatusFormatter.batteryText(charging, estimate: .timeToFull(40 * 60)) == "88% · carregando · carga completa em cerca de 40 min")
    }
    Localization.withLanguage(.zhHans) {
        #expect(StatusFormatter.batteryLine(charging, estimate: in74, now: now) == "正在充电 · 约1小时14分钟后充满（估计）")
        #expect(StatusFormatter.batteryLine(discharging, estimate: .timeLeft(4 * 86_400)) == "剩余约4天")
        #expect(StatusFormatter.batteryAccessibilityLabel(discharging, estimate: nil) == "电池 87%")
    }
    Localization.withLanguage(.ja) {
        #expect(StatusFormatter.batteryLine(charging, estimate: in74, now: now) == "充電中 · あと約1時間14分で満充電（概算）")
        #expect(StatusFormatter.batteryLine(discharging, estimate: .timeLeftApprox(53 * 3600)) == "残り約2日（概算）")
        #expect(StatusFormatter.batteryLine(discharging, estimate: nil) == "残り時間を計算中…")
    }
}

@Test func durationsInEveryLanguage() {
    let cases: [(AppLanguage, [String])] = [
        (.es, ["unos 40 min", "unas 5 h", "unos 4 días", "más de 30 días", "1 h 14 min", "unos 40 minutos"]),
        (.en, ["about 40 min", "about 5 h", "about 4 days", "more than 30 days", "1 h 14 min", "about 40 minutes"]),
        (.pt, ["cerca de 40 min", "cerca de 5 h", "cerca de 4 dias", "mais de 30 dias", "1 h 14 min", "cerca de 40 minutos"]),
        (.zhHans, ["约40分钟", "约5小时", "约4天", "超过30天", "1小时14分钟", "约40分钟"]),
        (.ja, ["約40分", "約5時間", "約4日", "30日以上", "1時間14分", "約40分"]),
    ]
    for (language, expected) in cases {
        Localization.withLanguage(language) {
            let texts = [StatusFormatter.duration(40 * 60), StatusFormatter.duration(5 * 3600),
                         StatusFormatter.duration(4 * 86_400), StatusFormatter.duration(40 * 86_400),
                         StatusFormatter.hoursAndMinutes(74 * 60), StatusFormatter.duration(40 * 60, spoken: true)]
            #expect(texts == expected, "\(language)")
        }
    }
}

@Test func keyLegendsAndEffectsFollowTheLanguage() {
    func legend(_ code: UInt16) -> String? {
        KeyboardLayout.keys(for: .f99Pro, physical: .iso).first { $0.keyCode == code }?.label
    }
    #expect(legend(0x24) == "Intro" && legend(0x39) == "Bloq Mayús")
    Localization.withLanguage(.en) {
        #expect(legend(0x24) == "Enter" && legend(0x39) == "Caps Lock" && legend(0x75) == "Del")
        #expect(legend(0x29) == "Ñ")  // the key's letter stays
        #expect(LightingSummary.name(for: 0) == "Off" && LightingSummary.name(for: 99) == "Effect 99")
        #expect(ErrorText.message(for: AppError.notIdentified) == "The keyboard hasn’t been identified yet.")
        #expect(Localization.list(["75", "80"]) == "75 and 80")
    }
    Localization.withLanguage(.ja) {
        #expect(legend(0x31) == "スペース")
        #expect(LightingSummary.name(for: 277) == "カスタム")
        #expect(ChargeCompletePolicy.body(model: .f99Pro) == "AULA F99 Proのバッテリーがフル充電されました。")
    }
}

@Test func receiverSaveTextsFollowTheLanguage() {
    let backup = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Tecla/Backups/2026-12-12_180000-f99Pro-receptor")
    let path = "~/Library/Application Support/Tecla/Backups/2026-12-12_180000-f99Pro-receptor"
    let noAck = ReceiverSaveError.writeNotConfirmed(backup: backup, reason: .noAck, reread: nil)
    Localization.withLanguage(.en) {
        #expect(ErrorText.message(for: noAck)
                == "Not confirmed: the keyboard stopped acknowledging what was sent wirelessly and the save stopped. "
                + "Nothing was retried or restored. The backup of what it had before is in “\(path)”.")
        #expect(CableSaveAvailability.reading.note(via: .receiver) == "Reading the keyboard’s lighting through the receiver…")
    }
    Localization.withLanguage(.ja) {
        #expect(ErrorText.message(for: noAck)
                == "未確認：キーボードが無線で送信内容を確認しなくなったため、保存を中止しました。"
                + "再試行も復元もしていません。以前の設定のバックアップは「\(path)」にあります。")
    }
}

// MARK: - Helpers

/// The `tr("…")` keys in `Sources/`, unescaped, with the files that use them. Fails on a `tr(`
/// whose argument is not a string literal.
private func sourceCalls() throws -> [String: Set<String>] {
    let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources", isDirectory: true)
    let call = try NSRegularExpression(pattern: #"(?<![\w.])tr\("#)
    let literal = try NSRegularExpression(pattern: #"\G\s*"((?:[^"\\\n]|\\.)*)""#)
    var keys: [String: Set<String>] = [:]
    let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
        .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
    #expect(files.count > 40)
    for file in files {
        let text = try String(contentsOf: file, encoding: .utf8)
        let ns = text as NSString
        for match in call.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let after = match.range.location + match.range.length
            let lineStart = ns.lineRange(for: NSRange(location: match.range.location, length: 0)).location
            let before = ns.substring(with: NSRange(location: lineStart, length: match.range.location - lineStart))
            if before.contains("func ") || before.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
            guard let found = literal.firstMatch(in: text, range: NSRange(location: after, length: ns.length - after)) else {
                Issue.record("\(file.lastPathComponent): `tr(` without a string literal near «\(ns.substring(with: NSRange(location: after, length: min(40, ns.length - after))))»")
                continue
            }
            let key = try unescape(ns.substring(with: found.range(at: 1)))
            keys[key, default: []].insert(file.lastPathComponent)
        }
    }
    return keys
}

/// Swift's escapes in a literal: `\"`, `\\`, `\n`, `\t`, `\u{…}`. Interpolation is no key.
private func unescape(_ literal: String) throws -> String {
    var result = ""
    var characters = literal.makeIterator()
    while let character = characters.next() {
        guard character == "\\" else {
            result.append(character)
            continue
        }
        switch characters.next() {
        case "n": result.append("\n")
        case "t": result.append("\t")
        case "\"": result.append("\"")
        case "\\": result.append("\\")
        case "'": result.append("'")
        case "u":
            var hex = ""
            while let next = characters.next(), next != "}" {
                if next != "{" { hex.append(next) }
            }
            let scalar = try #require(UInt32(hex, radix: 16).flatMap(Unicode.Scalar.init))
            result.append(Character(scalar))
        case let other:
            Issue.record("interpolation or unknown escape \\\(other.map(String.init) ?? "") in «\(literal)»")
        }
    }
    return result
}

/// The format specifiers by argument position (`%@` and `%ld` take the next one, `%2$@` the
/// second): what `String(format:)` reads from the arguments. `%%` takes none.
private func placeholders(_ format: String) throws -> [Int: String] {
    let pattern = try NSRegularExpression(pattern: #"%(?:(\d+)\$)?[-+#0]*\d*(?:\.\d+)?(hh|h|ll|l|q|z|t|j)?([@dDiuUxXoOeEfFgGcCsSpaA%])"#)
    let ns = format as NSString
    var result: [Int: String] = [:]
    var next = 1
    for match in pattern.matches(in: format, range: NSRange(location: 0, length: ns.length)) {
        let conversion = ns.substring(with: match.range(at: 3))
        if conversion == "%" { continue }
        let length = match.range(at: 2).location == NSNotFound ? "" : ns.substring(with: match.range(at: 2))
        let position: Int
        if match.range(at: 1).location != NSNotFound {
            position = try #require(Int(ns.substring(with: match.range(at: 1))))
        } else {
            position = next
            next += 1
        }
        #expect(result[position] == nil, "«\(format)» uses argument \(position) twice")
        result[position] = length + conversion
    }
    return result
}
