/// The languages Tecla speaks. The raw value is the localization code (Info.plist
/// `CFBundleLocalizations`, `AppleLanguages`). Spanish is the source: its texts are the keys.
public enum AppLanguage: String, CaseIterable, Sendable, Identifiable {
    case en
    case es
    case pt = "pt-BR"
    case zhHans = "zh-Hans"
    case ja

    public var id: String { rawValue }

    /// The language's name in itself, as the pickers show it.
    public var nativeName: String {
        switch self {
        case .en: "English"
        case .es: "Español"
        case .pt: "Português"
        case .zhHans: "简体中文"
        case .ja: "日本語"
        }
    }

    /// The first of `identifiers` (e.g. `Locale.preferredLanguages`) whose language Tecla has,
    /// by language code: any Portuguese gets pt-BR and any Chinese, Traditional included,
    /// Simplified. English when none matches.
    public static func preferred(from identifiers: [String]) -> AppLanguage {
        for identifier in identifiers {
            let code = identifier.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? ""
            switch code {
            case "es": return .es
            case "en": return .en
            case "pt": return .pt
            case "zh": return .zhHans
            case "ja": return .ja
            default: continue
            }
        }
        return .en
    }
}
