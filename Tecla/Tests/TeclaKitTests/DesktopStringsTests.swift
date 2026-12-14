import Foundation
import Testing
@testable import TeclaKit

// The desktop window (`desktop/src`) shows its texts through `t("…")` and `data-t="…"`, with the
// Spanish text as the key. Every one of them needs a translation in `Strings.tables`, or the
// window would show Spanish in another language. `desktop/scripts/check-strings.mjs` does the
// same check from Node; the extraction rules here mirror that script's.

/// The repository root: this file is `Tecla/Tests/TeclaKitTests/DesktopStringsTests.swift`.
private let repositoryRoot: URL = {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<4 { url.deleteLastPathComponent() }
    return url
}()

private let windowSources = repositoryRoot.appendingPathComponent("desktop", isDirectory: true)
    .appendingPathComponent("src", isDirectory: true)

/// A text the window asks for and the file it asks in (relative to `desktop/src`).
private struct WindowText: Hashable {
    let text: String
    let file: String
}

private let windowTexts: [WindowText] = {
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: windowSources.path, isDirectory: &isDirectory), isDirectory.boolValue,
          let walker = FileManager.default.enumerator(at: windowSources, includingPropertiesForKeys: nil) else {
        return []
    }
    // `t("…")`, with an escaped-quote-aware JS string; and the three data attributes (HTML).
    let call = try! NSRegularExpression(pattern: #"(?<![\w.$])t\(\s*"((?:[^"\\]|\\.)*)""#)
    let attribute = try! NSRegularExpression(pattern: #"data-t(?:-label|-title)?="([^"]*)""#)
    let basePath = windowSources.standardizedFileURL.path

    var files: [URL] = []
    for case let url as URL in walker {
        let ext = url.pathExtension
        // `mock-textos.js` is generated from the tables; the checker skips it too.
        if (ext == "js" || ext == "html") && url.lastPathComponent != "mock-textos.js" { files.append(url) }
    }
    files.sort { $0.path < $1.path }

    var found: [WindowText] = []
    for url in files {
        guard let source = try? String(contentsOf: url, encoding: .utf8) else { continue }
        var relative = url.standardizedFileURL.path
        if relative.hasPrefix(basePath) { relative.removeFirst(basePath.count) }
        relative = String(relative.drop { $0 == "/" || $0 == "\\" })
        let isHTML = url.pathExtension == "html"
        let range = NSRange(source.startIndex..., in: source)
        for regex in [call, attribute] {
            for match in regex.matches(in: source, range: range) {
                guard let group = Range(match.range(at: 1), in: source) else { continue }
                let raw = String(source[group])
                let text = (isHTML || regex === attribute)
                    ? raw.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
                    : unescapeJS(raw)
                found.append(WindowText(text: text, file: relative))
            }
        }
    }
    return found
}()

/// What the checker does: read the literal as a JSON string; if that is not possible, as it is.
private func unescapeJS(_ raw: String) -> String {
    guard let data = "\"\(raw)\"".data(using: .utf8),
          let text = try? JSONDecoder().decode(String.self, from: data) else { return raw }
    return text
}

@Test func everyTextOfTheWindowIsTranslatedInEveryLanguage() throws {
    var isDirectory: ObjCBool = false
    let exists = FileManager.default.fileExists(atPath: windowSources.path, isDirectory: &isDirectory)
    guard exists, isDirectory.boolValue else {
        Issue.record("desktop/src not found at \(windowSources.path): the test needs the whole repository, not only Tecla/")
        return
    }
    for language in [AppLanguage.en, .pt, .zhHans, .ja] {
        let table = try #require(Strings.tables[language], "\(language)")
        var reported = Set<String>()
        for item in windowTexts where table[item.text] == nil && reported.insert(item.text).inserted {
            let files = Set(windowTexts.filter { $0.text == item.text }.map(\.file)).sorted().joined(separator: ", ")
            Issue.record("\(language): «\(item.text)» (\(files)) is not in Strings.tables")
        }
    }
}

@Test func theWindowSourcesYieldEnoughTexts() {
    // A wrong path would find nothing and the check above would pass without checking anything.
    #expect(windowTexts.count >= 100, "only \(windowTexts.count) literals found under \(windowSources.path)")
}
