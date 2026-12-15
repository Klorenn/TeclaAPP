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

/// The desktop app's texts are in every language and in `Strings.tables`, and none is also a
/// key of the main tables (that would stop the app when the tables are built).
@Test func desktopTextsAreMergedIntoTheTables() throws {
    #expect(Set(Strings.desktop.keys) == Set(translated))
    let main: [AppLanguage: [String: String]] = [.en: Strings.en, .pt: Strings.pt, .zhHans: Strings.zhHans, .ja: Strings.ja]
    for language in translated {
        let desktop = try #require(Strings.desktop[language])
        let table = try #require(Strings.tables[language])
        let base = try #require(main[language])
        #expect(Set(desktop.keys).isDisjoint(with: base.keys), "\(language)")
        #expect(table.count == base.count + desktop.count, "\(language)")
        for (key, value) in desktop { #expect(table[key] == value, "\(language): «\(key)»") }
    }
}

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

/// Every `tr("…")` in `Sources/` has its key in every table, every key is used (except the desktop
/// window's: it names them with `t("…")` in `desktop/src`, which `DesktopStringsTests` and
/// `check-strings.mjs` read), and `tr` only ever gets a string literal.
@Test func everyCallIsTranslated() throws {
    let calls = try sourceCalls()
    #expect(calls.keys.count > 200)
    for (key, files) in calls.sorted(by: { $0.key < $1.key }) {
        for language in translated {
            #expect(Strings.tables[language]?[key] != nil, "\(language) lacks «\(key)» (\(files.sorted()))")
        }
    }
    let windowOnly = Set(Strings.desktop[.en]?.keys ?? [:].keys)
    let unused = Strings.allKeys.subtracting(calls.keys).subtracting(windowOnly).sorted()
    #expect(unused.isEmpty, "keys no `tr` uses: \(unused)")
}

/// Spanish that is not text for the user, so it stays outside `tr(`: by file under `Sources/`,
/// each literal as written. Comments are never read.
private let notUIText: [String: Set<String>] = [
    // `UserDefaults` keys (`ajustes.json` off the Mac).
    "TeclaApp/AppPreferences.swift": ["idioma", "apariencia"],
    "TeclaApp/Platform/PreferenceStorage.swift": ["ajustes.json"],
    // A backup's folder name ends in its channel, also its manifest's `channel`; and a model
    // Tecla does not know.
    "TeclaKit/Backup/BackupStore.swift": ["receptor", "desconocido"],
    "TeclaApp/BackupsView.swift": ["receptor"],
    // Files in `AppDirectories.data` (~/Library/Application Support/Tecla on the Mac).
    "TeclaApp/BuiltIn/BladeMemory.swift": ["integrado-%04x.json"],
    "TeclaApp/StatusFile.swift": ["estado.txt"],
    "TeclaKit/Battery/BatteryHistory.swift": ["bateria.json"],
    // Tells one connection from the next (`.task(id:)`), never shown.
    "TeclaApp/AppModel.swift": [#"receptor \(receiverSaveConnections)"#],
    // Legends of the Spanish ISO keyboard, printed on the keys.
    "TeclaKit/Presentation/KeyboardLayout.swift": ["¡", "Ñ"],
    // The Spanish list joiner, for systems without `ListFormatter`.
    "TeclaKit/Localization/Localization.swift": [" y "],
    // Each language in its own name.
    "TeclaKit/Localization/AppLanguage.swift": ["Español"],
    // Product names of other brands, as printed («SE» is an edition, not the Spanish word).
    "TeclaKit/Catalog/KnownKeyboards+Entries.swift": ["K70 RGB MK.2 SE", "K95 RGB PLATINUM SE"],
    // Words looked for in a device's own product name, to tell a mouse from a keyboard.
    "TeclaKit/Catalog/KnownKeyboards.swift": ["ratón", "raton", "teclado"],
]

/// Whole files: the tables, keyed by the Spanish text, and the HUB's catalog («Bytech mecánico»
/// families, never shown), generated from its JSON.
private let notUIFiles: Set<String> = [
    "TeclaKit/Localization/Strings+en.swift", "TeclaKit/Localization/Strings+pt.swift",
    "TeclaKit/Localization/Strings+zhHans.swift", "TeclaKit/Localization/Strings+ja.swift",
    "TeclaKit/Localization/Strings+Desktop.swift",
    "TeclaKit/Catalog/AulaDevices.generated.swift",
]

/// No Spanish for the user outside `tr(`: every string literal in `Sources/` that `looksSpanish`
/// (interpolations and comments aside) is the key of a `tr` call or named in `notUIText`, and
/// every name there is still in its file.
@Test func noSpanishOutsideTr() throws {
    let source = try SourceFiles.read()
    #expect(source.literals.count > 1000)
    for path in notUIFiles {
        #expect(FileManager.default.fileExists(atPath: SourceFiles.root.appendingPathComponent(path).path), "\(path)")
    }
    var found: [String: Set<String>] = [:]
    for literal in source.literals where !literal.isKey && !notUIFiles.contains(literal.path) {
        guard looksSpanish(literal.text) else { continue }
        found[literal.path, default: []].insert(literal.body)
        if notUIText[literal.path]?.contains(literal.body) != true {
            Issue.record("\(literal.place): Spanish outside `tr(`: \"\(literal.body)\"")
        }
    }
    for (path, bodies) in notUIText {
        for body in bodies.subtracting(found[path] ?? []) {
            Issue.record("notUIText: \(path) no longer has \"\(body)\"")
        }
    }
}

/// The test above would see any text of the tables left out of `tr(`: every key English
/// translates looks Spanish, and the names, files and codes around them do not.
@Test func spanishLooksSpanish() {
    for key in Strings.allKeys where Strings.tables[.en]?[key] != key && !keyWithoutWords.contains(key) {
        #expect(looksSpanish(key), "«\(key)»")
    }
    for text in ["Brillo", "Guardar", "receptor", "Sin copias", "unos  min", " de ", "Abrir ajustes…", "Conecta el cable"] {
        #expect(looksSpanish(text), "«\(text)»")
    }
    for text in ["lighting", "perKeyRGB", "keymap-0", "AULA F99 Pro", "Tecla", "Firmware", "manifest.json",
                 "local.tecla.hid-monitor", "en_US_POSIX", "yyyy-MM-dd_HHmmss", "one call at a time within a turn",
                 "sub must fit in a nibble", "x-apple.systempreferences:com.apple.preference.security", "→ ", " · ",
                 "en", "es", "es_ES"] {
        #expect(!looksSpanish(text), "«\(text)»")
    }
}

/// Keys English writes differently with no word to tell: only the spacing or the order changes.
private let keyWithoutWords: Set<String> = ["%ld %%", "Cable USB"]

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
    .en: ["Tab", "Fn", "General", "Macros", "Macros: %@", "Color", "Multicolor", "Firmware", "Cable", "Cable: %@",
          "%@ · firmware %@", "Firmware: %@", "Error: %@", "%ld min", "%ld h %ld min", "Bluetooth", "USB",
          "%@ (experimental)", "Original", "Macro %ld ×%ld", "Beta"],
    .pt: ["Tab", "Fn", "Macros", "Macros: %@", "Teclas", "Teclado", "Diagnóstico", "Aplicar", "Cancelar", "Continuar",
          "Personalizado", "Estático", "Verde", "Turquesa", "Azul", "Sistema", "Idioma", "Modelo",
          "Código", "Firmware", "Modelo: %@", "Mapa de teclas: %@", "Código: %@", "Firmware: %@",
          "Receptor: %@", "Receptor 2.4G",
          "%@ · receptor 2.4G", "%@ · firmware %@", "Código %@ · firmware %@", "Tecla · diagnóstico",
          "Automática (detectada: %@)", "Teclado AULA (%@:%@)", "Aviso: %@", "enviado: %@", "%ld de %ld",
          "Pintar", "%ld min", "%ld h %ld min", "menos de 1 h", "menos de 1 hora", "Teclado %@", "Teclado %@ (%@)",
          "Teclado (%@:%@)", "Receptor %@", "Bluetooth", "USB", "%@ (experimental)", "Original", "Macro %ld ×%ld",
          "Restaurar esta tecla", "Restaurar todas", "Buscar", "Modificadores", "Teclado numérico", "Tecla de código %@",
          "Silenciar", "Calculadora", "Restaurar", "Restaurar…", "Restaurando…", "Soltar %@",
          "Beta", "Apagar", "apagada", "Abrir", "Diagnóstico copiado", "Comando copiado"],
    .zhHans: ["Tab", "Fn", "USB"],
    .ja: ["Tab", "Fn", "Bluetooth", "USB"],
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
        #expect(StatusFormatter.batteryAccessibilityLabel(discharging, estimate: nil) == "电池87%")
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

/// macOS 15's names for the panes of System Settings Tecla sends the user to, with « › »
/// between the steps of a path.
@Test func systemSettingsNamesInEveryLanguage() {
    let open = "Abrir Ítems de inicio y extensiones…"
    let approve = "Falta permitirlo en Ajustes del Sistema › General › Ítems de inicio y extensiones"
    let expected: [(AppLanguage, String, String)] = [
        (.es, open, approve),
        (.en, "Open Login Items & Extensions…",
         "Needs your approval in System Settings › General › Login Items & Extensions"),
        (.pt, "Abrir Itens de Início de Sessão e Extensões…",
         "Falta permitir em Ajustes do Sistema › Geral › Itens de Início de Sessão e Extensões"),
        (.zhHans, "打开“登录项与扩展”…", "仍需在“系统设置 › 通用 › 登录项与扩展”中允许"),
        (.ja, "「ログイン項目と機能拡張」を開く…", "「システム設定 › 一般 › ログイン項目と機能拡張」で許可する必要があります"),
    ]
    for (language, openText, approveText) in expected {
        #expect(Localization.lookup(open, in: language) == openText, "\(language)")
        #expect(Localization.lookup(approve, in: language) == approveText, "\(language)")
    }
    let paths = Strings.allKeys.filter { $0.contains("Ajustes del Sistema") }
    #expect(paths.count == 4)
    for key in paths {
        for language in AppLanguage.allCases {
            let value = Localization.lookup(key, in: language)
            #expect(value.contains(" › ") && !value.contains("→"), "\(language): \(value)")
        }
    }
    #expect(Localization.lookup("Sin permiso de Monitorización de entrada", in: .pt)
            == "Sem permissão de Monitoração de Entrada")
    #expect(!(Strings.tables[.pt] ?? [:]).values.contains { $0.contains("Monitoramento") })
}

@Test func receiverSaveTextsFollowTheLanguage() {
    let backup = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Tecla/Backups/2026-12-12_180000-f99Pro-receptor")
    let path = shownPath("~/Library/Application Support/Tecla/Backups/2026-12-12_180000-f99Pro-receptor", of: backup)
    let interrupted = ReceiverSaveError.writeNotConfirmed(backup: backup, reason: .interrupted, reread: nil, echoes: [])
    let echoes = [ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 10, deviceError: false),
                  ReceiverBlockEcho(command: 0x09, sent: 37, echoed: 36, deviceError: true)]
    Localization.withLanguage(.en) {
        #expect(ErrorText.message(for: interrupted)
                == "Not confirmed: the wireless save was interrupted and couldn’t be verified. "
                + "Nothing was retried or restored. The backup of what it had before is in “\(path)”.")
        #expect(CableSaveAvailability.reading.note(via: .receiver) == "Reading the keyboard’s lighting through the receiver…")
        #expect(ReceiverBlockEcho.summary(echoes)
                == "10 of 10 pieces of 0x04 · 36 of 37 pieces of 0x09 (the keyboard replied with an error)")
    }
    Localization.withLanguage(.pt) {
        #expect(ReceiverBlockEcho.summary(echoes) == "10 de 10 partes de 0x04 · 36 de 37 partes de 0x09 (o teclado respondeu com um erro)")
    }
    Localization.withLanguage(.zhHans) {
        #expect(ReceiverBlockEcho.summary(echoes) == "0x04：10段中的10段 · 0x09：37段中的36段（键盘返回了错误）")
    }
    Localization.withLanguage(.ja) {
        #expect(ErrorText.message(for: interrupted)
                == "未確認：無線での保存が中断され、確認できませんでした。"
                + "再試行も復元もしていません。以前の設定のバックアップは「\(path)」にあります。")
        #expect(ReceiverBlockEcho.summary(echoes) == "0x04：10個中10個 · 0x09：37個中36個（キーボードがエラーを返しました）")
    }
}

/// The first save by radio asks first, and says not to type meanwhile, in every language.
@Test func radioConfirmationAsksNotToType() {
    let keys = Strings.allKeys.filter { $0.contains("por radio, a través del receptor, trozo a trozo") }
    #expect(keys.count == 2)
    for key in keys {
        #expect(key.hasSuffix(" No escribas con el teclado durante unos segundos, mientras se guarda."))
        #expect(Localization.lookup(key, in: .en).hasSuffix(" Don’t type on the keyboard for a few seconds while it saves."))
        #expect(Localization.lookup(key, in: .pt).hasSuffix(" Não digite no teclado por alguns segundos, até o salvamento terminar."))
        #expect(Localization.lookup(key, in: .zhHans).hasSuffix("存储期间的几秒钟内请不要在键盘上打字。"))
        #expect(Localization.lookup(key, in: .ja).hasSuffix("保存中の数秒間はキーボードで入力しないでください。"))
    }
    // No text speaks of confirmations by the keyboard or of sending again: there are none.
    for key in Strings.allKeys {
        #expect(!key.contains("dejó de confirmar") && !key.contains("el guardado se paró"), "«\(key)»")
    }
}

// MARK: - Helpers

/// The `tr("…")` keys in `Sources/`, unescaped, with the files that use them. Fails on a `tr(`
/// whose first argument is not a plain string literal.
private func sourceCalls() throws -> [String: Set<String>] {
    let source = try SourceFiles.read()
    var keys: [String: Set<String>] = [:]
    for literal in source.literals where literal.isKey {
        guard literal.isPlain else {
            Issue.record("\(literal.place): the key of `tr(` must be a plain \"…\" literal: \(literal.body)")
            continue
        }
        let key = try unescape(literal.body)
        keys[key, default: []].insert(literal.file.lastPathComponent)
    }
    return keys
}

/// Whether `text` reads as Spanish: a letter or sign Spanish has and English lacks (á é í ó ú
/// ü ñ ¿ ¡ « »); one of its little words (el, la, de, por…) between other words; or a word of
/// the Spanish keys that no English translation has (brillo, receptor, idioma…).
private func looksSpanish(_ text: String) -> Bool {
    if text.unicodeScalars.contains(where: spanishSigns.contains) { return true }
    let words = text.split(whereSeparator: \.isWhitespace)
        .map { $0.trimmingCharacters(in: .punctuationCharacters).lowercased() }.filter { !$0.isEmpty }
    // Between other words, or a piece of a sentence joined to others (« de »).
    let isPiece = words.count > 1 || text.first?.isWhitespace == true || text.last?.isWhitespace == true
    if isPiece, words.contains(where: spanishLittleWords.contains) { return true }
    return !spanishVocabulary.isDisjoint(with: foldedWords(text))
}

private let spanishSigns = Set("áéíóúüñÁÉÍÓÚÜÑ¿¡«»".unicodeScalars)
private let spanishLittleWords: Set<String> = [
    "el", "la", "los", "las", "lo", "del", "al", "de", "y", "en", "por", "para", "con", "sin", "que",
    "se", "un", "una", "unos", "unas", "su", "sus", "es", "está", "hay",
]

/// The words (three letters or more, without accents, lowercase) of the Spanish keys that are
/// in no English translation.
private let spanishVocabulary: Set<String> = {
    let keys = Strings.allKeys.reduce(into: Set<String>()) { $0.formUnion(foldedWords($1)) }
    let english = (Strings.tables[.en] ?? [:]).values.reduce(into: Set<String>()) { $0.formUnion(foldedWords($1)) }
    return keys.subtracting(english)
}()

private func foldedWords(_ text: String) -> Set<String> {
    let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    return Set(folded.components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 3 })
}

/// The Swift files under `Sources/`, read the way the compiler reads them: comments skipped,
/// every string literal found (those inside an interpolation too), and each `tr(` checked.
private struct SourceFiles {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources", isDirectory: true)

    var files: [URL] = []
    var literals: [SourceLiteral] = []

    static func read() throws -> SourceFiles {
        var result = SourceFiles()
        let urls = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        #expect(urls.count > 40)
        for url in urls.sorted(by: { $0.path < $1.path }) {
            var lexer = SwiftLexer(try String(contentsOf: url, encoding: .utf8), file: url)
            lexer.code(inInterpolation: false)
            result.files.append(url)
            result.literals += lexer.literals
        }
        return result
    }
}

private struct SourceLiteral {
    let file: URL
    let line: Int
    /// Between the quotes, as written: escapes and interpolations included.
    let body: String
    /// What it writes outside its interpolations (each one a space), escapes as written.
    let text: String
    /// The first argument of a `tr(` call.
    let isKey: Bool
    /// `"…"` on one line: not raw (`#"…"#`), not multi-line (`"""`).
    let isPlain: Bool

    /// `TeclaApp/MenuView.swift`: the file, under `Sources/`.
    var path: String {
        let components = file.pathComponents
        let sources = components.lastIndex(of: "Sources") ?? components.startIndex
        return components[(sources + 1)...].joined(separator: "/")
    }
    var place: String { "\(path):\(line)" }
}

/// Just enough of Swift's grammar for the above: `//` and nested `/* */` comments, `"…"`,
/// `"""…"""` and raw `#"…"#` literals with their escapes, and `\(…)` interpolations.
private struct SwiftLexer {
    private let s: [Unicode.Scalar]
    private let file: URL
    /// Where each line after the first starts.
    private let lineStarts: [Int]
    private var i = 0
    /// Where the literal that is the key of the `tr(` just read starts.
    private var keyStart: Int?
    private(set) var literals: [SourceLiteral] = []

    init(_ text: String, file: URL) {
        let scalars = Array(text.unicodeScalars)
        s = scalars
        self.file = file
        lineStarts = scalars.indices.filter { scalars[$0] == "\n" }.map { $0 + 1 }
    }

    /// Code, up to the end of the file or, in an interpolation, past its closing parenthesis.
    mutating func code(inInterpolation: Bool) {
        var depth = 0
        while i < s.count {
            if starts(with: "//") {
                while i < s.count, s[i] != "\n" { i += 1 }
            } else if starts(with: "/*") {
                blockComment()
            } else if s[i] == "\"" || (s[i] == "#" && rawQuote() != nil) {
                literal()
            } else if starts(with: "tr("), !isIdentifier(at: i - 1), i == 0 || s[i - 1] != "." {
                callOfTr()
            } else {
                switch s[i] {
                case "(": depth += 1
                case ")" where inInterpolation && depth == 0:
                    i += 1
                    return
                case ")": depth -= 1
                default: break
                }
                i += 1
            }
        }
    }

    /// At `tr(`: unless it is `func tr(`, its first argument must be a string literal.
    private mutating func callOfTr() {
        var before = i - 1
        while before >= 0, s[before] == " " { before -= 1 }
        let word = before >= 3 ? String(String.UnicodeScalarView(s[(before - 3)...before])) : ""
        i += 2  // the `(` is left for `code`, which counts the parentheses
        if word == "func", !isIdentifier(at: before - 4) { return }
        var next = i + 1
        while next < s.count, s[next] == " " || s[next] == "\n" { next += 1 }
        if next < s.count, s[next] == "\"" || (s[next] == "#" && rawQuote(at: next) != nil) {
            keyStart = next
        } else {
            let around = String(String.UnicodeScalarView(s[(i + 1)..<min(s.count, i + 41)]))
            Issue.record("\(file.lastPathComponent):\(line(at: i)): `tr(` without a string literal: «\(around)»")
        }
    }

    private mutating func literal() {
        let start = i
        let hashes = rawQuote() ?? 0
        i += hashes
        let multiline = starts(with: "\"\"\"")
        let quote: [Unicode.Scalar] = multiline ? ["\"", "\"", "\""] : ["\""]
        let close = quote + Array(repeating: "#", count: hashes)
        let escape: [Unicode.Scalar] = ["\\"] + Array(repeating: "#", count: hashes)
        i += quote.count
        let bodyStart = i
        var text = String.UnicodeScalarView()
        var bodyEnd = s.count
        while i < s.count {
            if starts(with: close) {
                bodyEnd = i
                i += close.count
                break
            }
            if starts(with: escape) {
                let after = i + escape.count
                if after < s.count, s[after] == "(" {
                    i = after + 1
                    code(inInterpolation: true)
                    text.append(" ")
                    continue
                }
                text.append(contentsOf: s[i..<min(s.count, after + 1)])
                i = after + 1
                continue
            }
            text.append(s[i])
            i += 1
        }
        literals.append(SourceLiteral(
            file: file, line: line(at: start), body: String(String.UnicodeScalarView(s[bodyStart..<bodyEnd])),
            text: String(text), isKey: keyStart == start, isPlain: hashes == 0 && !multiline))
    }

    private mutating func blockComment() {
        var depth = 0
        repeat {
            if starts(with: "/*") {
                depth += 1
                i += 2
            } else if starts(with: "*/") {
                depth -= 1
                i += 2
            } else {
                i += 1
            }
        } while depth > 0 && i < s.count
    }

    /// The number of `#` before a `"` starting at `at` (or `i`), if it opens a raw literal.
    private func rawQuote(at start: Int? = nil) -> Int? {
        var j = start ?? i
        while j < s.count, s[j] == "#" { j += 1 }
        return j < s.count && s[j] == "\"" ? j - (start ?? i) : nil
    }

    private func starts(with text: some Sequence<Unicode.Scalar>) -> Bool {
        var j = i
        for scalar in text {
            guard j < s.count, s[j] == scalar else { return false }
            j += 1
        }
        return true
    }

    private func starts(with text: String) -> Bool { starts(with: text.unicodeScalars) }

    private func isIdentifier(at index: Int) -> Bool {
        guard index >= 0, index < s.count else { return false }
        return s[index] == "_" || s[index].properties.isAlphabetic || ("0"..."9").contains(s[index])
    }

    private func line(at index: Int) -> Int {
        var low = 0, high = lineStarts.count
        while low < high {
            let middle = (low + high) / 2
            if lineStarts[middle] <= index { low = middle + 1 } else { high = middle }
        }
        return low + 1
    }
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
func placeholders(_ format: String) throws -> [Int: String] {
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
