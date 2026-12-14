#if canImport(CoreFoundation)
import CoreFoundation
#endif
import Foundation

/// The battery of a recognised keyboard of another brand, as the system (IORegistry) or
/// Logitech's HID++ gives it. Only shown: never fed to `BatteryHistory`, `ChargeEstimator` or the
/// alerts, which are AULA's.
public struct RecognizedBattery: Sendable, Equatable {
    public enum Source: Sendable, Equatable {
        /// `BatteryPercent` in the IORegistry, as macOS reads it (`RegistryBattery`).
        case system
        /// Logitech HID++ 2.0, read by Tecla (`HIDPPBatteryReader`): experimental.
        case hidpp
    }

    /// Solaar's approximate levels, for a device that gives no percent.
    public enum Level: Sendable, Equatable {
        case full, good, low, critical

        /// «batería llena», «batería media», «batería baja», «batería crítica».
        public var text: String {
            switch self {
            case .full: tr("batería llena")
            case .good: tr("batería media")
            case .low: tr("batería baja")
            case .critical: tr("batería crítica")
            }
        }
    }

    /// 1 to 100; `nil` when only `level` is known.
    public let percent: Int?
    public let level: Level?
    public let isCharging: Bool
    public let isFull: Bool
    public let source: Source

    public init(percent: Int? = nil, level: Level? = nil, isCharging: Bool = false, isFull: Bool = false,
                source: Source) {
        self.percent = percent
        self.level = level
        self.isCharging = isCharging
        self.isFull = isFull
        self.source = source
    }

    /// «81 %», «40 % · cargando», «100 % · cargado», «batería baja», and « (experimental)» after a
    /// Logitech reading.
    public var text: String {
        var parts = [percent.map(StatusFormatter.percent) ?? level?.text ?? ""]
        if isFull {
            parts.append(tr("cargado"))
        } else if isCharging {
            parts.append(tr("cargando"))
        }
        let text = parts.filter { !$0.isEmpty }.joined(separator: " · ")
        return source == .hidpp ? tr("%@ (experimental)", text) : text
    }
}

/// A recognised keyboard as `RecognizedBatteryMonitor` reports it.
public struct PresentKeyboard: Sendable, Equatable {
    public let keyboard: RecognizedKeyboard
    public let battery: RecognizedBattery?

    public init(keyboard: RecognizedKeyboard, battery: RecognizedBattery?) {
        self.keyboard = keyboard
        self.battery = battery
    }
}

/// Registry properties, by registry entry ID. The real one (`IORegistryBatteryProperties`) looks
/// at the entry, what hangs from it and its parents; tests use a dictionary.
public protocol RegistryPropertyReading: Sendable {
    func value(forKey key: String, registryID: UInt64) -> Any?
}

/// The battery macOS itself knows (Apple keyboards, and some Bluetooth keyboards of other
/// brands): `BatteryPercent` on the HID service, below it or above it. Nothing is opened.
public enum RegistryBattery {
    public static let percentKey = "BatteryPercent"

    /// The first of `registryIDs` (a keyboard's interfaces) that has a percent.
    public static func read(registryIDs: [UInt64], from registry: any RegistryPropertyReading) -> RecognizedBattery? {
        for id in registryIDs {
            if let battery = parse(percent: registry.value(forKey: percentKey, registryID: id)) { return battery }
        }
        return nil
    }

    /// A whole number from 1 to 100. Absent, 0, out of range, a flag or not a number: `nil`, so
    /// nothing is shown (never «0 %»). The charging flag is not read: no source says which
    /// property carries it.
    public static func parse(percent value: Any?) -> RecognizedBattery? {
        guard let number = value as? NSNumber, !isFlag(number),
              let percent = Int(exactly: number.doubleValue), (1...100).contains(percent)
        else { return nil }
        return RecognizedBattery(percent: percent, source: .system)
    }

    /// A boolean `NSNumber` (a CFBoolean): a flag, not a level.
    private static func isFlag(_ number: NSNumber) -> Bool {
        #if canImport(CoreFoundation)
        CFGetTypeID(number) == CFBooleanGetTypeID()
        #else
        // Windows' Foundation has no CoreFoundation module; there a boolean NSNumber has a class of its own.
        type(of: number) == type(of: NSNumber(value: true))
        #endif
    }
}
