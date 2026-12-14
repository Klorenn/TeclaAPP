#if canImport(SwiftUI)  // The Mac's menu and windows; on Linux and Windows the desktop window (desktop/) draws them.
import SwiftUI
import TeclaKit

/// «Personalizado» on the drawing: each key's own colour, and what a click or drag does.
struct KeyPainting {
    /// Colour of each key that can be painted, by its position in `keys`. The others are dimmed.
    var colors: [Int: KeyColor]
    /// Called with the position in `keys` of the key clicked, and of each key a drag crosses.
    var paint: @MainActor (Int) -> Void
}

/// A changed key's face in «Teclas», and the swatch of its note.
private let changedKey = RGB(r: 0.0, g: 0.48, b: 1.0)

/// «Teclas» on the drawing: the keys unlit, the changed ones tinted, the selected one ringed,
/// and a click selects. Positions are in `keys`.
struct KeyMarks {
    var selected: Int?
    /// Keys that will not do their original, or have a change not yet saved.
    var changed: Set<Int> = []
    /// Keys with no index in the keyboard's map: shown faint, not selectable.
    var dimmed: Set<Int> = []
    /// Called with the position of the key clicked.
    var select: @MainActor (Int) -> Void

    /// The tint of changed keys, for the legend.
    static var changedColor: Color { changedKey.color }
}

/// The keyboard drawing: one `Canvas` inside a `TimelineView`, no view per key. It animates the
/// lighting with `EffectSimulator` only while the effect moves and the window is visible, or
/// shows the per-key colours of `painting`, at full brightness, still.
/// Fixed colours are used here on purpose: it is a picture of a black keyboard in both modes.
struct KeyboardCanvas: View {
    let keys: [KeyCap]
    /// What to imitate; `nil` draws the keys unlit and still (unless `painting` is set).
    var lighting: LightingDraft?
    /// Per-key colours to show and paint; takes over from `lighting`.
    var painting: KeyPainting?
    /// Selection and changed keys («Teclas»); the keys are drawn unlit.
    var marks: KeyMarks?

    @Environment(\.windowIsVisible) private var windowIsVisible
    @State private var epoch = Date()
    @State private var size: CGSize = .zero
    /// «Reactivo»: when each clicked key was pressed, and when the last glow ends.
    @State private var presses: [Int: Date] = [:]
    @State private var pressesEnd: Date?
    /// The drag being painted: where the pointer was last, and the keys already painted. A
    /// gesture state, so it starts empty with each drag, even after one that was cancelled.
    @GestureState private var stroke = Stroke()

    var body: some View {
        let painter = KeyboardPainter(keys: keys, lighting: lighting, painting: painting?.colors,
                                      marks: marks.map { KeyboardPainter.Marks(selected: $0.selected, changed: $0.changed,
                                                                                 dimmed: $0.dimmed) },
                                      presses: presses, epoch: epoch)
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
        // Painting: a click is a drag that does not move. Off (subviews only) otherwise.
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .updating($stroke) { value, stroke, _ in paint(&stroke, from: value.startLocation, to: value.location) },
            including: painting == nil ? .subviews : .all)
        .task(id: pressesEnd) { await clearPresses() }
        .accessibilityElement()
        .accessibilityLabel(tr("Dibujo del teclado"))
        .accessibilityAddTraits(.isImage)
    }

    private var isPaused: Bool {
        guard windowIsVisible, painting == nil, marks == nil, let lighting, lighting.brightness > 0 else { return true }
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
        if let marks {
            if let index = KeyboardGeometry(size: size).keyIndex(at: location, in: keys), !marks.dimmed.contains(index) {
                marks.select(index)
            }
            return
        }
        guard let lighting, lighting.effect == EffectSimulator.reactiveEffect,
              let index = KeyboardGeometry(size: size).keyIndex(at: location, in: keys)
        else { return }
        let now = Date()
        presses[index] = now
        pressesEnd = now.addingTimeInterval(EffectSimulator.reactiveDuration(speed: lighting.speed))
    }

    /// Paints every key between the last point of the drag (its start, the first time) and
    /// `location`, each once per drag.
    private func paint(_ stroke: inout Stroke, from start: CGPoint, to location: CGPoint) {
        guard let painting else { return }
        let crossed = KeyboardGeometry(size: size).keyIndices(from: stroke.end ?? start, to: location, in: keys)
        stroke.end = location
        for index in crossed where stroke.keys.insert(index).inserted {
            painting.paint(index)
        }
    }

    private func clearPresses() async {
        guard let end = pressesEnd else { return }
        do { try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow) + 0.05)) } catch { return }
        presses = [:]
        pressesEnd = nil
    }
}

/// One drag on the drawing while painting.
private struct Stroke {
    var end: CGPoint?
    var keys: Set<Int> = []
}

struct StageNote: Identifiable {
    let text: String
    let symbol: String
    /// The symbol's colour, when it stands for one in the drawing; secondary otherwise.
    var tint: Color?
    var id: String { text }
}

/// The drawing in its card, with short notes under it («Dibujo aproximado»…).
struct KeyboardStage: View {
    let keys: [KeyCap]
    var lighting: LightingDraft?
    var painting: KeyPainting?
    var marks: KeyMarks?
    var notes: [StageNote] = []

    var body: some View {
        SettingsCard {
            VStack(spacing: 16) {
                KeyboardCanvas(keys: keys, lighting: lighting, painting: painting, marks: marks)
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
        ForEach(notes) { note in
            Label {
                Text(note.text)
            } icon: {
                Image(systemName: note.symbol)
                    .foregroundStyle(note.tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary))
            }
        }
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

    /// The keys a straight move from `start` to `end` crosses, in order, each once: sampled every
    /// 0,1 key units, so a fast drag that jumps several keys between two events skips none.
    func keyIndices(from start: CGPoint, to end: CGPoint, in keys: [KeyCap]) -> [Int] {
        let step = max(unit * 0.1, 1)
        let steps = Int((hypot(end.x - start.x, end.y - start.y) / step).rounded(.up))
        var crossed: [Int] = []
        for i in 0...steps {
            let t = steps == 0 ? 0 : CGFloat(i) / CGFloat(steps)
            let point = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
            if let index = keyIndex(at: point, in: keys), !crossed.contains(index) { crossed.append(index) }
        }
        return crossed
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
    /// Per-key colours by position in `keys`; keys missing are dimmed.
    let painting: [Int: KeyColor]?
    let marks: Marks?
    let presses: [Int: Date]
    let epoch: Date

    /// Opacity of a key that cannot be painted.
    private static let dimmed = 0.35

    /// `KeyMarks` without its closure, so the painter stays a plain value.
    struct Marks {
        let selected: Int?
        let changed: Set<Int>
        let dimmed: Set<Int>
    }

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
        let lit = lighting != nil || painting != nil
        for (index, (key, led)) in zip(keys, leds).enumerated() {
            context.opacity = painting.map { $0[index] == nil ? Self.dimmed : 1 }
                ?? marks.map { $0.dimmed.contains(index) ? Self.dimmed : 1 } ?? 1
            let side = Palette.side.mixed(with: led.hue, by: 0.32 * led.peak)
            let face = Palette.face.mixed(with: led.hue, by: 0.16 * led.peak)
            context.fill(geometry.shape(of: key, left: 0.05, top: 0.05, right: 0.05, bottom: 0.05, radius: 0.13),
                         with: .color(side.color))
            let top = geometry.shape(of: key, left: 0.12, top: 0.08, right: 0.12, bottom: 0.17, radius: 0.1)
            context.fill(top, with: .color(face.color))
            if let marks, marks.changed.contains(index) {
                context.fill(top, with: .color(Palette.changed.color.opacity(0.55)))
            }
            guard let size = Self.legendSize(key) else { continue }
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
        context.opacity = 1
        // The selected key: a ring around the whole cap, above its neighbours.
        if let selected = marks?.selected, keys.indices.contains(selected) {
            let ring = geometry.shape(of: keys[selected], left: -0.02, top: -0.02, right: -0.02, bottom: -0.02, radius: 0.16)
            context.stroke(ring, with: .color(.white), lineWidth: max(2, unit * 0.075))
            context.stroke(ring, with: .color(Palette.selected.color), lineWidth: max(1.5, unit * 0.045))
        }
    }

    private func led(for index: Int, date: Date) -> KeyColor {
        if let painting { return painting[index] ?? .black }  // as stored: full brightness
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

    /// Legend size in key units; `nil` for the space bar (`kVK_Space`), which has none.
    private static func legendSize(_ key: KeyCap) -> CGFloat? {
        guard key.keyCode != 0x31 else { return nil }
        return switch key.label.count {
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
        /// «Teclas»: a changed key's face, and the selection ring (the system blue, fixed: the
        /// drawing is a picture of a black keyboard).
        static let changed = changedKey
        static let selected = RGB(r: 0.25, g: 0.6, b: 1.0)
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
#endif
