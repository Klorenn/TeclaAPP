import Foundation
import Synchronization

/// The language every `tr` call uses. The app sets it from its preferences, the CLI from the
/// system's languages; it starts in Spanish, the source language.
public enum Localization {
    private static let selected = Mutex(AppLanguage.es)

    /// `current` for one task and what it starts (tests, captures), without touching the rest.
    @TaskLocal static var override: AppLanguage?

    public static var current: AppLanguage {
        get { override ?? selected.withLock { $0 } }
        set { selected.withLock { $0 = newValue } }
    }

    /// Runs `body` with `current` set to `language` for this task only.
    public static func withLanguage<T>(_ language: AppLanguage, _ body: () throws -> T) rethrows -> T {
        try $override.withValue(language, operation: body)
    }

    /// «75 y 80», «0, 1 y 2»: `items` as a list in `current`.
    public static func list(_ items: [String]) -> String {
        let formatter = ListFormatter()
        formatter.locale = Locale(identifier: current.rawValue)
        return formatter.string(from: items) ?? items.joined(separator: ", ")
    }

    /// Spanish is the key itself; another language's entry, else the English one, else the key.
    static func lookup(_ key: String, in language: AppLanguage,
                       tables: [AppLanguage: [String: String]] = Strings.tables) -> String {
        guard language != .es else { return key }
        return tables[language]?[key] ?? tables[.en]?[key] ?? key
    }

    /// `lookup`, then `String(format:)` with `arguments`: `%@`, `%ld`, `%%`, positional `%1$@`…
    static func format(_ key: String, in language: AppLanguage,
                       tables: [AppLanguage: [String: String]] = Strings.tables,
                       _ arguments: [any CVarArg]) -> String {
        String(format: lookup(key, in: language, tables: tables), locale: nil, arguments: arguments)
    }
}

/// The text `source` (its Spanish wording, the key) in `Localization.current`. Always a string
/// literal, so `LocalizationTests` can check every key has its translations.
public func tr(_ source: String) -> String {
    Localization.lookup(source, in: Localization.current)
}

/// `format` (its Spanish wording, the key) in `Localization.current`, filled with `arguments`
/// like `String(format:)`. A literal `%` is `%%`.
public func tr(_ format: String, _ arguments: any CVarArg...) -> String {
    Localization.format(format, in: Localization.current, arguments)
}

/// The translations, one table per language, keyed by the Spanish text (`Strings+en.swift`…).
enum Strings {
    static let tables: [AppLanguage: [String: String]] = [.en: en, .pt: pt, .zhHans: zhHans, .ja: ja]

    /// Every key: the English table's, which the others must match.
    static var allKeys: Set<String> { Set(en.keys) }
}
