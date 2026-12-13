import Foundation
import Synchronization
import Testing
@testable import TeclaKit

/// The registry as a dictionary: (registry ID, key) → value. Nothing real is read.
final class FakeRegistry: RegistryPropertyReading, @unchecked Sendable {
    private let values: [UInt64: [String: Any]]
    private let asked = Mutex<[UInt64]>([])

    init(_ values: [UInt64: [String: Any]]) {
        self.values = values
    }

    func value(forKey key: String, registryID: UInt64) -> Any? {
        asked.withLock { $0.append(registryID) }
        return values[registryID]?[key]
    }

    var reads: [UInt64] { asked.withLock { $0 } }
}

// MARK: - BatteryPercent

@Test func registryPercentIsAWholeNumberFromOneToAHundred() {
    #expect(RegistryBattery.parse(percent: 81) == RecognizedBattery(percent: 81, source: .system))
    #expect(RegistryBattery.parse(percent: NSNumber(value: 100))?.percent == 100)
    #expect(RegistryBattery.parse(percent: 1)?.percent == 1)
    // Absent, 0, out of range or not a number: nothing (never «0 %»).
    for value: Any? in [nil, 0, -5, 101, 255, "81", true, NSNumber(value: true), 81.5, Data([81])] {
        #expect(RegistryBattery.parse(percent: value) == nil, "\(String(describing: value))")
    }
}

@Test func registryBatteryIsTheFirstInterfaceThatHasIt() {
    let registry = FakeRegistry([2: ["BatteryPercent": 64], 3: ["BatteryPercent": 12]])
    #expect(RegistryBattery.read(registryIDs: [1, 2, 3], from: registry)?.percent == 64)
    #expect(registry.reads == [1, 2])
    #expect(RegistryBattery.read(registryIDs: [1], from: FakeRegistry([:])) == nil)
    #expect(RegistryBattery.read(registryIDs: [], from: FakeRegistry([:])) == nil)
    #expect(RegistryBattery.percentKey == "BatteryPercent")
}

// MARK: - Text

@Test func batteryTextShowsWhatIsKnown() {
    #expect(RecognizedBattery(percent: 81, source: .system).text == "81 %")
    #expect(RecognizedBattery(percent: 40, isCharging: true, source: .system).text == "40 % · cargando")
    #expect(RecognizedBattery(percent: 100, isCharging: true, isFull: true, source: .system).text == "100 % · cargado")
    #expect(RecognizedBattery(percent: 87, source: .hidpp).text == "87 % (experimental)")
    #expect(RecognizedBattery(level: .low, source: .hidpp).text == "batería baja (experimental)")
    #expect(RecognizedBattery(level: .full, isCharging: true, source: .hidpp).text == "batería llena · cargando (experimental)")
    Localization.withLanguage(.en) {
        #expect(RecognizedBattery(percent: 87, isCharging: true, source: .hidpp).text == "87% · charging (experimental)")
        #expect(RecognizedBattery(level: .critical, source: .hidpp).text == "battery critical (experimental)")
    }
}
