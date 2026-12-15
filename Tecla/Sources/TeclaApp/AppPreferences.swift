import Foundation
import Observation
import TeclaKit
#if os(macOS)
import AppKit
#endif

/// Light, dark, or whatever the system uses.
enum Appearance: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: tr("Sistema")
        case .light: tr("Claro")
        case .dark: tr("Oscuro")
        }
    }
}

/// «General»: the language and the appearance, under `idioma` and `apariencia`: in
/// `UserDefaults` on the Mac, in `ajustes.json` elsewhere (`PreferencesFile`). The language is
/// `nil` until the user picks one (the welcome asks for it).
@MainActor @Observable
final class AppPreferences {
    nonisolated static let languageKey = "idioma"
    nonisolated static let appearanceKey = "apariencia"

    /// Read by the root views, so the whole interface follows it: `tr` reads
    /// `Localization.current`, which Observation does not track.
    private(set) var language: AppLanguage?
    private(set) var appearance: Appearance

    @ObservationIgnored private let defaults: any PreferenceStorage
    /// Sets `Localization.current`: the whole process, so tests pass their own.
    @ObservationIgnored private let setCurrent: (AppLanguage) -> Void

    init(defaults: any PreferenceStorage = PlatformPreferences.standard,
         setCurrent: @escaping (AppLanguage) -> Void = { Localization.current = $0 }) {
        self.defaults = defaults
        self.setCurrent = setCurrent
        language = defaults.string(forKey: Self.languageKey).flatMap(AppLanguage.init(rawValue:))
        appearance = defaults.string(forKey: Self.appearanceKey).flatMap(Appearance.init(rawValue:)) ?? .system
    }

    var prefersBuiltIn: Bool {
        get { defaults.string(forKey: "tecladoElegido") == "builtIn" }
        set { defaults.setString(newValue ? "builtIn" : "aula", forKey: "tecladoElegido") }
    }

    /// The welcome has not been answered yet.
    var isFirstRun: Bool { language == nil }

    /// The language in use: the one chosen, or until then the system's.
    var currentLanguage: AppLanguage { language ?? Localization.current }

    /// At launch, before any view: the language chosen, or the system's first one Tecla has.
    func applyAtLaunch() {
        if let language {
            apply(language)
        } else {
            setCurrent(.preferred(from: Locale.preferredLanguages))
        }
        appearance.apply()
    }

    /// Switches every text now, and the system's own (menus, panels) from the next launch.
    func setLanguage(_ language: AppLanguage) {
        apply(language)
        defaults.setString(language.rawValue, forKey: Self.languageKey)
        self.language = language
    }

    func setAppearance(_ appearance: Appearance) {
        defaults.setString(appearance.rawValue, forKey: Self.appearanceKey)
        self.appearance = appearance
        appearance.apply()
    }

    /// What is in use now, saved: the welcome closed without «Continuar» asks no more.
    func saveCurrentChoices() {
        setLanguage(currentLanguage)
        setAppearance(appearance)
    }

    /// On quitting («Salir») with the welcome still unanswered: what is in use, saved, as when
    /// the welcome is closed.
    func saveIfUnanswered() {
        if isFirstRun { saveCurrentChoices() }
    }

    private func apply(_ language: AppLanguage) {
        setCurrent(language)
        defaults.setSystemLanguage(language.rawValue)
    }
}

#if os(macOS)
extension Appearance {
    /// For `NSApp.appearance`: `nil` follows the system.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// Before `NSApp` exists this does nothing: `applicationDidFinishLaunching` applies it again.
    @MainActor func apply() {
        NSApp?.appearance = nsAppearance
    }

    /// The stored one, for `applicationDidFinishLaunching`.
    static func stored(in defaults: UserDefaults = .standard) -> Appearance {
        defaults.string(forKey: AppPreferences.appearanceKey).flatMap(Appearance.init(rawValue:)) ?? .system
    }
}
#else
extension Appearance {
    /// The desktop window follows `AppPreferences.appearance` itself: nothing to do here.
    @MainActor func apply() {}
}
#endif
