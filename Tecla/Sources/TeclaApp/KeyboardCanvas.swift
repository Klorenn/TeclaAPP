import SwiftUI
import TeclaKit

/// The keyboard drawing: one `Canvas` inside a `TimelineView`, no view per key. It animates the
/// lighting with `EffectSimulator` only while the effect moves and the window is visible.
/// Fixed colours are used here on purpose: it is a picture of a black keyboard in both modes.
struct KeyboardCanvas: View {
    let keys: [KeyCap]
    /// What to imitate; `nil` draws the keys unlit and still.
    var lighting: LightingDraft?

    @Environment(\.windowIsVisible) private var windowIsVisible
    @State private var epoch = Date()
    @State private var size: CGSize = .zero
    /// «Reactivo»: when each clicked key was pressed, and when the last glow ends.
    @State private var presses: [Int: Date] = [:]
    @State private var pressesEnd: Date?

    var body: some View {
        let painter = KeyboardPainter(keys: keys, lighting: lighting, presses: presses, epoch: epoch)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: isPaused)) { timeline in
            Canvas { context, size in
                painter.paint(&context, size: size, date: timeline.date)
            }
        }
        .multilineTextAlignment(.center)
        .aspectRatio(KeyboardGeometry.aspectRatio, contentMode: .fit)
        .background { caseShape }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .contentShape(Rectangle())
        .onTapGesture { location in press(at: location) }
        .task(id: pressesEnd) { await clearPresses() }
        .accessibilityElement()
        .accessibilityLabel("Dibujo del teclado")
        .accessibilityAddTraits(.isImage)
    }

    private var isPaused: Bool {
        guard windowIsVisible, let lighting, lighting.brightness > 0 else { return true }
        if lighting.effect == EffectSimulator.reactiveEffect { return pressesEnd == nil }
        return !EffectSimulator.isAnimated(lighting.effect)
    }

    /// The keyboard case, outside the timeline so its shadow is not redrawn every frame.
    private var caseShape: some View {
        let unit = KeyboardGeometry(size: size).unit
        return RoundedRectangle(cornerRadius: unit * 0.4, style: .continuous)
            .fill(LinearGradient(colors: [Color(white: 0.19), Color(white: 0.11)], startPoint: .top, endPoint: .bottom))
            .overlay {
                RoundedRectangle(cornerRadius: unit * 0.4, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.28), radius: unit * 0.35, y: unit * 0.15)
    }

    private func press(at location: CGPoint) {
        guard let lighting, lighting.effect == EffectSimulator.reactiveEffect,
              let index = KeyboardGeometry(size: size).keyIndex(at: location, in: keys)
        else { return }
        let now = Date()
        presses[index] = now
        pressesEnd = now.addingTimeInterval(EffectSimulator.reactiveDuration(speed: lighting.speed))
    }

    private func clearPresses() async {
        guard let end = pressesEnd else { return }
        do { try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow) + 0.05)) } catch { return }
        presses = [:]
        pressesEnd = nil
    }
}

struct StageNote: Identifiable {
    let text: String
    let symbol: String
    var id: String { text }
}

/// The drawing in its card, with short notes under it («Dibujo aproximado»…).
struct KeyboardStage: View {
    let keys: [KeyCap]
    var lighting: LightingDraft?
    var notes: [StageNote] = []

    var body: some View {
        SettingsCard {
            VStack(spacing: 16) {
                KeyboardCanvas(keys: keys, lighting: lighting)
                    .frame(maxWidth: 920)
                    .padding(.horizontal, 6)
                    .padding(.top, 6)
                if !notes.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 18) { noteLabels }
                        VStack(alignment: .leading, spacing: 6) { noteLabels }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var noteLabels: some View {
        ForEach(notes) { Label($0.text, systemImage: $0.symbol) }
    }
}

/// Unit layout of the drawing: keys in key units, a small gap under the function row, and a
/// margin for the case. All models share the 1800 layout (19,25 u wide).
struct KeyboardGeometry {
    static let keysWidth = 19.25
    static let functionRowGap = 0.25
    static let margin = 0.45
    static let boardWidth = keysWidth + 2 * margin
    static let boardHeight = 6 + functionRowGap + 2 * margin
    static let aspectRatio = boardWidth / boardHeight

    /// Points per key unit, and where unit (0, 0) lands.
    let unit: CGFloat
    let origin: CGPoint

    init(size: CGSize) {
        unit = max(0, min(size.width / Self.boardWidth, size.height / Self.boardHeight))
        origin = CGPoint(x: (size.width - unit * Self.boardWidth) / 2 + unit * Self.margin,
                         y: (size.height - unit * Self.boardHeight) / 2 + unit * Self.margin)
    }

    func top(ofRow row: Int) -> CGFloat {
        origin.y + unit * (CGFloat(row) + (row > 0 ? Self.functionRowGap : 0))
    }

    /// The key's area in points: one rectangle (two rows high for numpad «+» and «Intro»), or the
    /// two parts of the L-shaped ISO Intro (top, then bottom).
    func parts(of key: KeyCap) -> [CGRect] {
        let top = CGRect(x: origin.x + unit * key.x, y: top(ofRow: key.row), width: unit * key.width, height: unit)
        guard let lower = key.lowerPart else { return [top] }
        let bottom = CGRect(x: origin.x + unit * lower.x, y: self.top(ofRow: key.row + 1),
                            width: unit * lower.width, height: unit)
        return lower.width < key.width ? [top, bottom] : [top.union(bottom)]
    }

    /// The key shape inset by `left`, `top`, `right` and `bottom` key units.
    func shape(of key: KeyCap, left: CGFloat, top: CGFloat, right: CGFloat, bottom: CGFloat, radius: CGFloat) -> Path {
        let parts = parts(of: key)
        let (l, t, r, b) = (left * unit, top * unit, right * unit, bottom * unit)
        guard parts.count == 2 else {
            let rect = CGRect(x: parts[0].minX + l, y: parts[0].minY + t,
                              width: parts[0].width - l - r, height: parts[0].height - t - b)
            guard rect.width > 0, rect.height > 0 else { return Path() }
            return Path(roundedRect: rect, cornerRadius: min(radius * unit, rect.width / 2, rect.height / 2),
                        style: .continuous)
        }
        // ISO Intro: an L, wide on top and narrower below, flush right.
        let (upper, lower) = (parts[0], parts[1])
        let points = [
            CGPoint(x: upper.minX + l, y: upper.minY + t), CGPoint(x: upper.maxX - r, y: upper.minY + t),
            CGPoint(x: upper.maxX - r, y: lower.maxY - b), CGPoint(x: lower.minX + l, y: lower.maxY - b),
            CGPoint(x: lower.minX + l, y: upper.maxY - b), CGPoint(x: upper.minX + l, y: upper.maxY - b),
        ]
        return Self.roundedPolygon(points, radius: radius * unit)
    }

    /// Area of the legend: the cap's top face (the upper part of the ISO Intro; the whole of a
    /// straight tall key).
    func legendRect(of key: KeyCap) -> CGRect {
        let top = parts(of: key)[0]
        return top.insetBy(dx: unit * 0.14, dy: unit * 0.12).offsetBy(dx: 0, dy: -unit * 0.04)
    }

    func keyIndex(at point: CGPoint, in keys: [KeyCap]) -> Int? {
        keys.firstIndex { parts(of: $0).contains { $0.contains(point) } }
    }

    var keysRect: CGRect {
        CGRect(x: origin.x, y: origin.y, width: unit * Self.keysWidth, height: unit * (6 + Self.functionRowGap))
    }

    private static func roundedPolygon(_ points: [CGPoint], radius: CGFloat) -> Path {
        let count = points.count
        let shortest = (0..<count).map { i in
            hypot(points[(i + 1) % count].x - points[i].x, points[(i + 1) % count].y - points[i].y)
        }.min() ?? 0
        let r = max(0, min(radius, shortest / 2))
        var path = Path()
        let last = points[count - 1]
        path.move(to: CGPoint(x: (last.x + points[0].x) / 2, y: (last.y + points[0].y) / 2))
        for i in 0..<count {
            path.addArc(tangent1End: points[i], tangent2End: points[(i + 1) % count], radius: r)
        }
        path.closeSubpath()
        return path
    }
}

/// Draws one frame. Plain value, so the canvas closure captures no view state.
private struct KeyboardPainter {
    let keys: [KeyCap]
    let lighting: LightingDraft?
    let presses: [Int: Date]
    let epoch: Date

    func paint(_ context: inout GraphicsContext, size: CGSize, date: Date) {
        let geometry = KeyboardGeometry(size: size)
        guard geometry.unit > 1 else { return }
        let unit = geometry.unit
        let leds = keys.indices.map { RGB(led(for: $0, date: date)) }

        // Plate under the keys.
        let plate = geometry.keysRect.insetBy(dx: -unit * 0.16, dy: -unit * 0.16)
        context.fill(Path(roundedRect: plate, cornerRadius: unit * 0.2, style: .continuous),
                     with: .color(Color(white: 0.06)))

        // Light leaking around each cap: one blurred layer for the whole board.
        if leds.contains(where: { $0.peak > 0 }) {
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: unit * 0.2))
                for (key, led) in zip(keys, leds) where led.peak > 0 {
                    let glow = geometry.shape(of: key, left: 0, top: 0, right: 0, bottom: 0, radius: 0.16)
                    layer.fill(glow, with: .color(led.hue.color.opacity(min(1, 1.1 * led.peak))))
                }
            }
        }

        // Caps: side, top face and legend, tinted by their LED.
        let lit = lighting != nil
        for (key, led) in zip(keys, leds) {
            let side = Palette.side.mixed(with: led.hue, by: 0.32 * led.peak)
            let face = Palette.face.mixed(with: led.hue, by: 0.16 * led.peak)
            context.fill(geometry.shape(of: key, left: 0.05, top: 0.05, right: 0.05, bottom: 0.05, radius: 0.13),
                         with: .color(side.color))
            context.fill(geometry.shape(of: key, left: 0.12, top: 0.08, right: 0.12, bottom: 0.17, radius: 0.1),
                         with: .color(face.color))
            guard let size = Self.legendSize(key.label) else { continue }
            let legend = lit
                ? Palette.legendDark.mixed(with: led.hue.mixed(with: .white, by: 0.3), by: led.peak > 0 ? 0.3 + 0.7 * led.peak : 0)
                : Palette.legendPlain
            var text = context.resolve(Text(key.label).font(.system(size: size * unit, weight: .medium, design: .rounded)))
            text.shading = .color(legend.color)
            let area = geometry.legendRect(of: key)
            let measured = text.measure(in: area.size)
            context.draw(text, in: CGRect(x: area.midX - measured.width / 2 - 0.5, y: area.midY - measured.height / 2,
                                          width: measured.width + 1, height: measured.height))
        }
    }

    private func led(for index: Int, date: Date) -> KeyColor {
        guard let lighting else { return .black }
        let key = keys[index]
        if lighting.effect == EffectSimulator.reactiveEffect, let pressed = presses[index] {
            return EffectSimulator.pressedColor(
                keyIndex: index, key: key, elapsed: max(0, date.timeIntervalSince(pressed)),
                brightness: lighting.brightness, speed: lighting.speed, base: lighting.color,
                multicolor: lighting.multicolor)
        }
        return EffectSimulator.color(
            effect: lighting.effect, keyIndex: index, key: key, time: date.timeIntervalSince(epoch),
            brightness: lighting.brightness, speed: lighting.speed, base: lighting.color,
            multicolor: lighting.multicolor)
    }

    /// Legend size in key units; `nil` for the space bar, which has none.
    private static func legendSize(_ label: String) -> CGFloat? {
        guard label != "Espacio" else { return nil }
        return switch label.count {
        case 1: 0.34
        case 2...3: 0.22
        default: 0.19
        }
    }

    private enum Palette {
        static let side = RGB(r: 0.16, g: 0.16, b: 0.18)
        static let face = RGB(r: 0.23, g: 0.23, b: 0.25)
        static let legendDark = RGB(r: 0.5, g: 0.5, b: 0.54)
        static let legendPlain = RGB(r: 0.86, g: 0.86, b: 0.89)
    }
}

/// Colour in 0…1, for mixing.
private struct RGB {
    var r: Double
    var g: Double
    var b: Double

    static let white = RGB(r: 1, g: 1, b: 1)

    init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    init(_ led: KeyColor) {
        self.init(r: Double(led.r) / 255, g: Double(led.g) / 255, b: Double(led.b) / 255)
    }

    /// How bright the LED is, 0…1.
    var peak: Double { max(r, g, b) }

    /// The same colour at full brightness (white when off).
    var hue: RGB { peak > 0 ? RGB(r: r / peak, g: g / peak, b: b / peak) : .white }

    func mixed(with other: RGB, by amount: Double) -> RGB {
        let a = min(max(amount, 0), 1)
        return RGB(r: r + (other.r - r) * a, g: g + (other.g - g) * a, b: b + (other.b - b) * a)
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
}
