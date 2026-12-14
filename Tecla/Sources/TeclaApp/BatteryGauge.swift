#if canImport(SwiftUI)  // The Mac's menu and windows; on Linux and Windows the desktop window (desktop/) draws them.
import SwiftUI
import TeclaKit

/// A battery drawn like the system's: rounded outline, terminal and a fill in proportion to the
/// percent. While charging a shine runs over the fill, left to right, every 1.6 s, and the bolt
/// on top pulses; full, the bolt stays still. At most 30 frames a second; nothing moves with
/// Reduce Motion, nor while the settings window is hidden.
struct BatteryGauge: View {
    let percent: Int
    let charging: Bool
    let full: Bool
    /// A fixed shine position, 0…1, for snapshots: with it nothing animates.
    var phase: Double? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.windowIsVisible) private var windowIsVisible

    static let period: TimeInterval = 1.6

    private static let bodySize = CGSize(width: 34, height: 17)
    private static let inset: CGFloat = 2.5
    private static let outerRadius: CGFloat = 5
    private static let innerRadius: CGFloat = 2.5

    private var isFull: Bool { full || (charging && percent >= 100) }
    /// The shine shows while charging (not yet full), unless Reduce Motion is on.
    private var shines: Bool { charging && !isFull && !reduceMotion }
    private var animates: Bool { shines && phase == nil && windowIsVisible }

    var body: some View {
        HStack(spacing: 1.5) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: Self.outerRadius, style: .continuous)
                    .strokeBorder(.secondary, lineWidth: 1.3)
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animates)) { context in
                    fill(shineAt: shinePhase(at: context.date))
                }
                .padding(Self.inset)
            }
            .frame(width: Self.bodySize.width, height: Self.bodySize.height)
            .overlay {
                if charging || isFull { bolt }
            }
            UnevenRoundedRectangle(bottomTrailingRadius: 1.5, topTrailingRadius: 1.5, style: .continuous)
                .fill(.secondary)
                .frame(width: 2.5, height: 6.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(StatusFormatter.batteryAccessibilityLabel(
            BatteryStatus(percent: percent, isCharging: charging, isFull: full), estimate: nil))
    }

    /// The fill, and over it the shine band at `shineAt` (0: just left of the fill, 1: just right).
    private func fill(shineAt shine: Double?) -> some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width * CGFloat(min(max(percent, 0), 100)) / 100, percent > 0 ? 3 : 0)
            let band = max(width * 0.45, 8)
            RoundedRectangle(cornerRadius: Self.innerRadius, style: .continuous)
                .fill(tint)
                .overlay(alignment: .leading) {
                    if let shine {
                        LinearGradient(colors: [.white.opacity(0), .white.opacity(0.65), .white.opacity(0)],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: band)
                            .offset(x: CGFloat(shine) * (width + band) - band)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Self.innerRadius, style: .continuous))
                .frame(width: width)
        }
    }

    private var bolt: some View {
        Image(systemName: "bolt.fill")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.45), radius: 0.8)
            .symbolEffect(.pulse, options: .repeating, isActive: animates)
    }

    private func shinePhase(at date: Date) -> Double? {
        guard shines else { return nil }
        if let phase { return phase }
        return date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.period) / Self.period
    }

    /// Green while charging or full, red up to 20 %, amber up to 40 %, the primary colour above.
    private var tint: Color {
        switch Self.tone(percent: percent, charging: charging, full: full) {
        case .green: .green
        case .red: .red
        case .amber: .orange
        case .primary: .primary
        }
    }

    enum Tone: Equatable { case green, red, amber, primary }

    static func tone(percent: Int, charging: Bool, full: Bool) -> Tone {
        if charging || full { return .green }
        if percent <= 20 { return .red }
        if percent <= 40 { return .amber }
        return .primary
    }
}
#endif
