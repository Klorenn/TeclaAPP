import AppKit
import Foundation
import SwiftUI
import Testing
@testable import TeclaApp
import TeclaKit

/// Renders the «Iluminación» pane with fake data into `docs/capturas/`, so the window can be
/// shown without launching the app. Off by default: `TECLA_CAPTURAS=1 swift test --filter Captures`.
/// Nothing here creates an `AppModel` or touches HID.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TECLA_CAPTURAS"] == "1"))
struct Captures {
    private static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("docs/capturas", isDirectory: true)

    @Test func lightingPane() throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        for physical in PhysicalLayout.allCases {
            for (appearance, suffix) in [(NSAppearance.Name.aqua, ""), (.darkAqua, "-oscuro")] {
                let png = try render(LightingCapture(physical: physical), size: CGSize(width: 860, height: 1060),
                                     appearance: appearance)
                try png.write(to: Self.folder.appendingPathComponent("iluminacion-\(physical.rawValue)\(suffix).png"))
            }
        }
        // By cable, after a save: «Aplicar» available and its result beside it.
        for (appearance, suffix) in [(NSAppearance.Name.aqua, ""), (.darkAqua, "-oscuro")] {
            let png = try render(LightingCapture(physical: .ansi, cable: true), size: CGSize(width: 860, height: 1060),
                                 appearance: appearance)
            try png.write(to: Self.folder.appendingPathComponent("iluminacion-cable\(suffix).png"))
        }
    }

    private func render(_ view: some View, size: CGSize, appearance: NSAppearance.Name) throws -> Data {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))  // let SwiftUI settle
        // 2× (Retina), whatever screen the offscreen window would belong to.
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}

/// Header plus «Iluminación» with an AULA F99 Pro on «Ondas al pulsar», brightness 7; by
/// receiver («Aplicar» off), or by cable just after «Guardado y comprobado».
private struct LightingCapture: View {
    let physical: PhysicalLayout
    var cable = false
    @State private var preview = PreviewController { nil }

    var body: some View {
        VStack(spacing: 0) {
            StatusHeader(state: cable ? .cable(.f99Pro) : .connected(.f99Pro),
                         battery: BatteryStatus(percent: cable ? 88 : 87, isCharging: true), message: nil)
            Divider()
            LightingView(keys: KeyboardLayout.keys(for: .f99Pro, physical: physical), keyboard: .f99Pro,
                         saved: LightingSummary(effect: 7, effectName: "Ondas al pulsar", brightness: 7, speed: 2),
                         canPreview: !cable, preview: preview,
                         save: cable ? CableSave(availability: .ready, result: "Guardado y comprobado") : .unavailable)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
