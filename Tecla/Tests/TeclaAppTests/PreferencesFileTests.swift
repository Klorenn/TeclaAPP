import Foundation
import Testing
@testable import TeclaApp
import TeclaKit

// `ajustes.json`, the preferences on Linux and Windows; built and tested on every system.

private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tecla-ajustes-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func stored(_ url: URL) throws -> [String: String] {
    try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: String])
}

@Test func appearanceTitles() {
    #expect(Appearance.allCases.map(\.title) == ["Sistema", "Claro", "Oscuro"])
}

/// No file yet: no preference, and nothing is written until something is set; then the same
/// keys and values as the Mac's `UserDefaults`, in a folder made for it.
@MainActor
@Test func preferencesFileStartsEmptyAndKeepsTheMacKeys() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("Tecla/ajustes.json")

    let prefs = AppPreferences(defaults: PreferencesFile(url: url), setCurrent: { _ in })
    #expect(prefs.isFirstRun && prefs.appearance == .system)
    #expect(!FileManager.default.fileExists(atPath: url.path))

    prefs.setLanguage(.pt)
    prefs.setAppearance(.dark)
    #expect(try stored(url) == ["idioma": "pt-BR", "apariencia": "dark"])

    let again = AppPreferences(defaults: PreferencesFile(url: url), setCurrent: { _ in })
    #expect(again.language == .pt && again.appearance == .dark && !again.isFirstRun)
}

/// Unknown values are ignored, as on the Mac; values that are not strings are skipped.
@MainActor
@Test func preferencesFileIgnoresWhatItDoesNotKnow() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("ajustes.json")
    try Data(#"{"idioma":"klingon","apariencia":7,"otra":"cosa"}"#.utf8).write(to: url)

    let prefs = AppPreferences(defaults: PreferencesFile(url: url), setCurrent: { _ in })
    #expect(prefs.isFirstRun && prefs.appearance == .system)

    prefs.setAppearance(.light)
    #expect(try stored(url) == ["idioma": "klingon", "apariencia": "light", "otra": "cosa"])
}

/// A file that is not a JSON object of strings is set aside, never deleted: `ajustes.json.malo`,
/// then `.malo-2`; the defaults are used and the next change writes a good file.
@MainActor
@Test func corruptPreferencesFileIsSetAside() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("ajustes.json")
    let aside = folder.appendingPathComponent("ajustes.json.malo")

    try Data("{roto".utf8).write(to: url)
    let first = AppPreferences(defaults: PreferencesFile(url: url), setCurrent: { _ in })
    #expect(first.isFirstRun && first.appearance == .system)
    #expect(!FileManager.default.fileExists(atPath: url.path))
    #expect(try Data(contentsOf: aside) == Data("{roto".utf8))

    try Data("[1, 2]".utf8).write(to: url)
    _ = PreferencesFile(url: url)
    #expect(try Data(contentsOf: folder.appendingPathComponent("ajustes.json.malo-2")) == Data("[1, 2]".utf8))
    #expect(try Data(contentsOf: aside) == Data("{roto".utf8))

    first.setLanguage(.en)
    #expect(try stored(url) == ["idioma": "en"])
}

/// Quitting with the welcome unanswered saves what is in use, as on the Mac.
@MainActor
@Test func preferencesFileSavesWhatIsInUseOnQuit() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("ajustes.json")
    var applied: [AppLanguage] = []
    let prefs = AppPreferences(defaults: PreferencesFile(url: url), setCurrent: { applied.append($0) })

    Localization.withLanguage(.ja) { prefs.saveIfUnanswered() }
    #expect(applied == [.ja])
    #expect(try stored(url) == ["idioma": "ja", "apariencia": "system"])
}
