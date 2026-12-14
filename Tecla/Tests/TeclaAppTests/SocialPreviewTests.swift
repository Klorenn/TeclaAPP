#if canImport(SwiftUI)  // Views and their snapshots: the Mac's interface only.
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import TeclaApp
import TeclaKit

/// The GitHub social preview (Open Graph image), 1280 × 640, in English, rendered offscreen from
/// the app's own keyboard drawing. Off by default: `TECLA_CAPTURAS=1 swift test --filter SocialPreview`.
/// Writes `docs/social-preview.png`; GitHub takes it in the repository's Settings › Social preview.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TECLA_CAPTURAS"] == "1"))
struct SocialPreview {
    private static let docs = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("docs", isDirectory: true)

    /// In English for this task only (`Localization.withLanguage`): the tests running beside it
    /// keep Spanish.
    @Test func socialPreview() throws {
        _ = NSApplication.shared
        try Localization.withLanguage(.en) { try render() }
    }

    private func render() throws {
        let size = CGSize(width: 1280, height: 640)
        let host = NSHostingView(rootView: SocialCard().frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        // Exactly 1280 × 640 pixels: GitHub's recommended size, and well under its 1 MB limit.
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: Self.docs.appendingPathComponent("social-preview.png"))
    }
}

private struct SocialCard: View {
    private let keys = KeyboardLayout.keys(for: .f99Pro, physical: .ansi)

    /// The real app icon, from `Resources/` (an unbundled test run has only a generic one).
    private static let icon = NSImage(contentsOf: URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/AppIcon-1024.png")) ?? NSImage()

    /// A rainbow across the board, by each key's centre: the per-key colours Tecla can paint.
    private var rainbow: KeyPainting {
        let right = keys.map { $0.x + $0.width }.max() ?? 1
        var colors: [Int: KeyColor] = [:]
        for (index, key) in keys.enumerated() {
            let hue = (key.x + key.width / 2) / right * 0.82
            let rgb = NSColor(hue: hue, saturation: 0.85, brightness: 1, alpha: 1)
            colors[index] = KeyColor(r: UInt8(rgb.redComponent * 255), g: UInt8(rgb.greenComponent * 255),
                                     b: UInt8(rgb.blueComponent * 255))
        }
        return KeyPainting(colors: colors, paint: { _ in })
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.05, green: 0.06, blue: 0.09), Color(red: 0.09, green: 0.10, blue: 0.15)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            // Soft glow behind the keyboard, warm on the left and cool on the right like the keys.
            RadialGradient(colors: [Color(red: 1, green: 0.55, blue: 0.2).opacity(0.20), .clear],
                           center: UnitPoint(x: 0.56, y: 0.55), startRadius: 0, endRadius: 330)
            RadialGradient(colors: [Color(red: 0.25, green: 0.85, blue: 0.6).opacity(0.16), .clear],
                           center: UnitPoint(x: 0.75, y: 0.58), startRadius: 0, endRadius: 340)
            RadialGradient(colors: [Color(red: 0.55, green: 0.35, blue: 1).opacity(0.22), .clear],
                           center: UnitPoint(x: 0.93, y: 0.55), startRadius: 0, endRadius: 330)

            HStack(alignment: .center, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 18) {
                        Image(nsImage: Self.icon)
                            .resizable().frame(width: 84, height: 84)
                        Text("Tecla")
                            .font(.system(size: 80, weight: .bold))
                            .tracking(-1.5)
                            .foregroundStyle(.white)
                    }
                    Text("The native Mac app for\nyour keyboard")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineSpacing(2)
                        .padding(.top, 26)
                    VStack(alignment: .leading, spacing: 14) {
                        feature("battery.75percent", "Battery and time left")
                        feature("paintbrush.pointed.fill", "AULA lighting, key by key")
                        feature("keyboard", "Knows Logitech, Razer and more")
                        feature("checkmark.shield.fill", "Safe saves, with backups")
                    }
                    .padding(.top, 34)
                    Spacer(minLength: 0)
                    Text("macOS 15+  ·  Free and open source  ·  5 languages")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .frame(width: 470, alignment: .leading)
                .padding(.vertical, 64)

                KeyboardCanvas(keys: keys, painting: rainbow)
                    .frame(width: 690)
                    .shadow(color: .black.opacity(0.6), radius: 30, y: 18)
            }
            .padding(.leading, 72)
        }
        .environment(\.windowIsVisible, false)
    }

    private func feature(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 28)
            Text(text)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.white.opacity(0.78))
        }
    }
}
#endif
