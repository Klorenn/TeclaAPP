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

    /// Every text in `language`, keyed by its Spanish source (the desktop window's `strings`
    /// table, desktop/PUENTE.md). Empty for Spanish: the key is the text.
    public static func table(for language: AppLanguage) -> [String: String] {
        language == .es ? [:] : Strings.tables[language] ?? [:]
    }

    /// «75 y 80», «0, 1 y 2»: `items` as a list in `current`.
    public static func list(_ items: [String]) -> String {
        #if canImport(Darwin)
        let formatter = ListFormatter()
        formatter.locale = Locale(identifier: current.rawValue)
        return formatter.string(from: items) ?? items.joined(separator: ", ")
        #else
        joined(items, in: current)
        #endif
    }

    /// `items` as `ListFormatter` lists them in `language`, for systems without it: «a, b y c»,
    /// "a, b, and c", «a, b e c», «a、b和c», «a、b、c». Spanish «y» never turns into «e» (the
    /// lists are of numbers).
    static func joined(_ items: [String], in language: AppLanguage) -> String {
        let (separator, pairJoiner, lastJoiner) = switch language {
        case .es: (", ", " y ", " y ")
        case .en: (", ", " and ", ", and ")
        case .pt: (", ", " e ", " e ")
        case .zhHans: ("、", "和", "和")
        case .ja: ("、", "、", "、")
        }
        guard let last = items.last else { return "" }
        guard items.count > 1 else { return last }
        let head = items.dropLast().joined(separator: separator)
        return head + (items.count == 2 ? pairJoiner : lastJoiner) + last
    }

    /// Spanish is the key itself; another language's entry, else the English one, else the key.
    static func lookup(_ key: String, in language: AppLanguage,
                       tables: [AppLanguage: [String: String]] = Strings.tables) -> String {
        guard language != .es else { return key }
        return tables[language]?[key] ?? tables[.en]?[key] ?? key
    }

    #if canImport(Darwin)
    /// `lookup`, then `String(format:)` with `arguments`: `%@`, `%ld`, `%%`, positional `%1$@`…
    static func format(_ key: String, in language: AppLanguage,
                       tables: [AppLanguage: [String: String]] = Strings.tables,
                       _ arguments: [any CVarArg]) -> String {
        String(format: lookup(key, in: language, tables: tables), locale: nil, arguments: arguments)
    }
    #else
    /// `lookup`, then `TextFormat` with `arguments`: `%@`, `%ld`, `%%`, positional `%1$@`…
    static func format(_ key: String, in language: AppLanguage,
                       tables: [AppLanguage: [String: String]] = Strings.tables,
                       _ arguments: [any TextArgument]) -> String {
        TextFormat.format(lookup(key, in: language, tables: tables), arguments)
    }
    #endif
}

/// The text `source` (its Spanish wording, the key) in `Localization.current`. Always a string
/// literal, so `LocalizationTests` can check every key has its translations.
public func tr(_ source: String) -> String {
    Localization.lookup(source, in: Localization.current)
}

#if canImport(Darwin)
/// `format` (its Spanish wording, the key) in `Localization.current`, filled with `arguments`
/// like `String(format:)`. A literal `%` is `%%`.
public func tr(_ format: String, _ arguments: any CVarArg...) -> String {
    Localization.format(format, in: Localization.current, arguments)
}
#else
/// `format` (its Spanish wording, the key) in `Localization.current`, filled with `arguments`
/// by `TextFormat`, which writes what `String(format:)` would. A literal `%` is `%%`.
public func tr(_ format: String, _ arguments: any TextArgument...) -> String {
    Localization.format(format, in: Localization.current, arguments)
}
#endif

/// The translations, one table per language, keyed by the Spanish text (`Strings+en.swift`…),
/// with the desktop app's texts (`Strings+Desktop.swift`) added to each.
enum Strings {
    static let tables: [AppLanguage: [String: String]] = [
        .en: withDesktop(en, .en), .pt: withDesktop(pt, .pt), .zhHans: withDesktop(zhHans, .zhHans),
        .ja: withDesktop(ja, .ja),
    ]

    /// Every key: the English table's, which the others must match.
    static var allKeys: Set<String> { Set(tables[.en, default: [:]].keys) }

    /// `table` and `desktop[language]` in one. A key in both is a mistake, like a key written
    /// twice in one table: it stops the app.
    private static func withDesktop(_ table: [String: String], _ language: AppLanguage) -> [String: String] {
        table.merging(desktop[language] ?? [:]) { _, _ in
            preconditionFailure("a key of Strings.desktop[\(language)] is also in its main table")
        }
    }
}
