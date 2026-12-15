import Foundation
import Synchronization
import Testing
@testable import TeclaApp
import TeclaKit

@Test func versionIsWhatTheCorePrints() {
    #expect(AppVersion.text == "\(AppVersion.version) (\(AppVersion.build))")
}

/// The desktop window's version, in its first `"version": "…"` (JSON) or `version = "…"` (TOML).
private func desktopVersion(_ relativePath: String) throws -> String? {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let text = try String(contentsOf: repo.appendingPathComponent(relativePath), encoding: .utf8)
    for line in text.split(whereSeparator: \.isNewline) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(#""version":"#) || trimmed.hasPrefix("version =") else { continue }
        let parts = trimmed.split(separator: "\"", omittingEmptySubsequences: false)
        return parts.count >= 3 ? String(parts[parts.count - 2]) : nil
    }
    return nil
}

/// The core and the desktop window carry the same version: it cannot drift.
@Test func versionMatchesTheDesktopWindow() throws {
    for path in ["desktop/src-tauri/tauri.conf.json", "desktop/src-tauri/Cargo.toml", "desktop/package.json"] {
        #expect(try desktopVersion(path) == AppVersion.version, "\(path)")
    }
}

// Off the Mac, notifications go to `Notifier.sink` (the bridge's); the Mac's go to the system.
#if !os(macOS)
@MainActor
@Test func notificationsGoToTheSinkOrNowhere() {
    let received = Mutex<[[String]]>([])
    Notifier.sink = nil
    Notifier.send(.low20)  // dropped

    Notifier.sink = { title, body in received.withLock { $0.append([title, body]) } }
    defer { Notifier.sink = nil }
    Localization.withLanguage(.es) {
        Notifier.send(.low10)
        Notifier.sendChargeComplete(model: nil)
    }
    let all = received.withLock { $0 }
    #expect(all.count == 2)
    #expect(all.first == ["Batería del teclado al 10 %", ""])
    #expect(all.last?.first == Localization.withLanguage(.es) { ChargeCompletePolicy.title })
}
#endif
