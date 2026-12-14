#if canImport(SwiftUI)  // Views and their snapshots: the Mac's interface only.
import Testing
@testable import TeclaApp

/// Green while charging or full, red up to 20 %, amber up to 40 %, the primary colour above.
@MainActor
@Test func gaugeColours() {
    #expect(BatteryGauge.tone(percent: 10, charging: true, full: false) == .green)
    #expect(BatteryGauge.tone(percent: 100, charging: false, full: true) == .green)
    #expect(BatteryGauge.tone(percent: 0, charging: false, full: false) == .red)
    #expect(BatteryGauge.tone(percent: 20, charging: false, full: false) == .red)
    #expect(BatteryGauge.tone(percent: 21, charging: false, full: false) == .amber)
    #expect(BatteryGauge.tone(percent: 40, charging: false, full: false) == .amber)
    #expect(BatteryGauge.tone(percent: 41, charging: false, full: false) == .primary)
    #expect(BatteryGauge.tone(percent: 88, charging: false, full: false) == .primary)
}
#endif
