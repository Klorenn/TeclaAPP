// The texts only the desktop app for Linux and Windows shows, keyed by the Spanish source text
// (`tr`), one dictionary per language. `Strings.tables` adds each to that language's table, so
// `LocalizationTests` checks them like the rest.
extension Strings {
    static let desktop: [AppLanguage: [String: String]] = [
        .en: [:],
        .pt: [:],
        .zhHans: [:],
        .ja: [:],
    ]
}
