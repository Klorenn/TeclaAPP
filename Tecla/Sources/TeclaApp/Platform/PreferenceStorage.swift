import Foundation
import TeclaKit

/// Where `AppPreferences` keeps its values: `UserDefaults` on the Mac, `PreferencesFile`
/// (`ajustes.json`) on Linux and Windows.
protocol PreferenceStorage: AnyObject {
    func string(forKey key: String) -> String?
    func setString(_ value: String, forKey key: String)
    /// The language the system's own texts (menus, panels) use from the next launch: the Mac's
    /// `AppleLanguages`; nothing elsewhere.
    func setSystemLanguage(_ code: String)
}

enum PlatformPreferences {
    /// This system's store: `UserDefaults.standard` on the Mac, `ajustes.json` in
    /// `AppDirectories.data` elsewhere.
    static var standard: any PreferenceStorage {
        #if os(macOS)
        UserDefaults.standard
        #else
        PreferencesFile(url: PreferencesFile.defaultURL)
        #endif
    }
}

#if os(macOS)
extension UserDefaults: PreferenceStorage {
    func setString(_ value: String, forKey key: String) {
        set(value, forKey: key)
    }

    func setSystemLanguage(_ code: String) {
        set([code], forKey: "AppleLanguages")
    }
}
#endif

/// The preferences off the Mac: one JSON object of strings, `{"apariencia":"dark","idioma":"en"}`,
/// with the same keys and values as the Mac's `UserDefaults`. Read once when made; every change
/// is written at once, atomically, with every string value read (under any key, known or not);
/// a value that is not a string is not kept and is gone after the next write. A missing file is no preference yet; one that cannot be read
/// as such an object is set aside as `ajustes.json.malo` (`.malo-2`… if that is taken), never
/// deleted, and the defaults are used.
final class PreferencesFile: PreferenceStorage {
    static var defaultURL: URL { AppDirectories.data.appendingPathComponent("ajustes.json") }

    let url: URL
    private var values: [String: String]
    /// `false` when an unreadable file could not be set aside: it is never written over.
    private let writable: Bool

    init(url: URL) {
        self.url = url
        (values, writable) = Self.load(url)
    }

    func string(forKey key: String) -> String? { values[key] }

    func setString(_ value: String, forKey key: String) {
        values[key] = value
        save()
    }

    func setSystemLanguage(_ code: String) {}

    /// Values that are not strings are dropped (no key Tecla writes holds one).
    private static func load(_ url: URL) -> (values: [String: String], writable: Bool) {
        guard FileManager.default.fileExists(atPath: url.path) else { return ([:], true) }
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return ([:], setAside(url)) }
        return (object.compactMapValues { $0 as? String }, true)
    }

    /// The unreadable file goes to the first free `ajustes.json.malo`, `.malo-2`…; `false` if it
    /// could not be moved.
    private static func setAside(_ url: URL) -> Bool {
        let folder = url.deletingLastPathComponent()
        for number in 1...100 {
            let name = url.lastPathComponent + (number == 1 ? ".malo" : ".malo-\(number)")
            let target = folder.appendingPathComponent(name)
            guard !FileManager.default.fileExists(atPath: target.path) else { continue }
            return (try? FileManager.default.moveItem(at: url, to: target)) != nil
        }
        return false
    }

    /// A failed write keeps the values in memory for this run.
    private func save() {
        guard writable, let data = try? JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys])
        else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
