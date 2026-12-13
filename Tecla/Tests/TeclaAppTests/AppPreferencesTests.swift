import Foundation
import Testing
@testable import TeclaApp
import TeclaKit

// `setLanguage` is not exercised here: it sets `Localization.current` for the whole process,
// and other tests expect Spanish.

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

@Test func appearanceTitlesAndGeneralFirst() {
    #expect(Appearance.allCases.map(\.title) == ["Sistema", "Claro", "Oscuro"])
    #expect(Appearance.system.nsAppearance == nil)
    #expect(Appearance.dark.nsAppearance?.name == .darkAqua && Appearance.light.nsAppearance?.name == .aqua)
    #expect(SettingsSection.allCases.first == .general)
    #expect(SettingsSection.general.title == "General" && SettingsSection.general.symbol == "gearshape")
}
