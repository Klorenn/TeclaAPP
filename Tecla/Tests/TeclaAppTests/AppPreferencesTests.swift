import Foundation
import Testing
@testable import TeclaApp
import TeclaKit

// The Mac's store, `UserDefaults` (and its `AppleLanguages`), and the Mac's appearance and
// sidebar. Linux and Windows keep the same values in `ajustes.json`: `PreferencesFileTests`.
#if os(macOS)

// `AppPreferences` gets its own `setCurrent`: the real one sets `Localization.current` for the
// whole process, and other tests expect Spanish.

/// No language until the welcome is answered; what was stored is read back under `idioma` and
/// `apariencia`.
@MainActor
@Test func preferencesReadWhatWasStored() throws {
    let suite = "local.tecla.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let fresh = AppPreferences(defaults: defaults)
    #expect(fresh.isFirstRun && fresh.language == nil && fresh.appearance == .system)

    defaults.set("ja", forKey: "idioma")
    defaults.set("dark", forKey: "apariencia")
    let stored = AppPreferences(defaults: defaults)
    #expect(!stored.isFirstRun && stored.language == .ja && stored.appearance == .dark)
    #expect(stored.currentLanguage == .ja)

    stored.setAppearance(.light)
    #expect(stored.appearance == .light && defaults.string(forKey: "apariencia") == "light")
    #expect(Appearance.stored(in: defaults) == .light)

    // Unknown values are ignored.
    defaults.set("klingon", forKey: "idioma")
    defaults.set("sepia", forKey: "apariencia")
    let unknown = AppPreferences(defaults: defaults)
    #expect(unknown.isFirstRun && unknown.appearance == .system)
}

/// Picking a language switches it now, keeps it under `idioma`, and asks the system for it
/// (its menus and panels) from the next launch through `AppleLanguages`.
@MainActor
@Test func setLanguageAppliesAndStoresIt() throws {
    let suite = "local.tecla.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var applied: [AppLanguage] = []
    let prefs = AppPreferences(defaults: defaults, setCurrent: { applied.append($0) })

    prefs.setLanguage(.ja)
    #expect(applied == [.ja])
    #expect(prefs.language == .ja && prefs.currentLanguage == .ja && !prefs.isFirstRun)
    #expect(defaults.string(forKey: "idioma") == "ja")
    #expect(defaults.stringArray(forKey: "AppleLanguages") == ["ja"])

    prefs.setLanguage(.pt)
    #expect(applied == [.ja, .pt])
    #expect(defaults.string(forKey: "idioma") == "pt-BR")
    #expect(defaults.stringArray(forKey: "AppleLanguages") == ["pt-BR"])
    #expect(AppPreferences(defaults: defaults).language == .pt)
}

/// Closing the welcome, or quitting with it open, saves what is in use: the system's language
/// until one is picked, and the appearance.
@MainActor
@Test func unansweredWelcomeSavesWhatIsInUse() throws {
    let suite = "local.tecla.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var applied: [AppLanguage] = []
    let prefs = AppPreferences(defaults: defaults, setCurrent: { applied.append($0) })
    #expect(prefs.isFirstRun)

    // In use: the language `applyAtLaunch` took from the system (here, this task's).
    Localization.withLanguage(.zhHans) { prefs.saveIfUnanswered() }
    #expect(applied == [.zhHans])
    #expect(prefs.language == .zhHans && !prefs.isFirstRun)
    #expect(defaults.string(forKey: "idioma") == "zh-Hans" && defaults.string(forKey: "apariencia") == "system")
    #expect(defaults.stringArray(forKey: "AppleLanguages") == ["zh-Hans"])

    // Answered: quitting changes nothing more.
    Localization.withLanguage(.en) { prefs.saveIfUnanswered() }
    #expect(applied == [.zhHans] && defaults.string(forKey: "idioma") == "zh-Hans")

    // «Continuar» and closing the window both save the language picked.
    prefs.setLanguage(.en)
    prefs.saveCurrentChoices()
    #expect(applied == [.zhHans, .en, .en] && defaults.string(forKey: "idioma") == "en")
}

@Test func appearanceTitlesAndGeneralFirst() {
    #expect(Appearance.allCases.map(\.title) == ["Sistema", "Claro", "Oscuro"])
    #expect(Appearance.system.nsAppearance == nil)
    #expect(Appearance.dark.nsAppearance?.name == .darkAqua && Appearance.light.nsAppearance?.name == .aqua)
    #expect(SettingsSection.allCases.first == .general)
    #expect(SettingsSection.general.title == "General" && SettingsSection.general.symbol == "gearshape")
}
#endif
