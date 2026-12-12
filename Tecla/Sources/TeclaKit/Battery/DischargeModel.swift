import Foundation

/// How long a full charge lasts, in hours, with the lighting on and with every light off.
public struct BatteryLife: Equatable, Sendable {
    public let lightsOn: Double
    public let lightsOff: Double

    public init(lightsOn: Double, lightsOff: Double) {
        self.lightsOn = lightsOn
        self.lightsOff = lightsOff
    }

    /// Hours on a full charge with `lightingFraction` (0 off … 1 on) of the lighting's draw:
    /// the current is interpolated, `1 / (1/off + f × (1/on − 1/off))`.
    public func hours(lightingFraction f: Double) -> Double {
        let f = min(max(f, 0), 1)
        return 1 / (1 / lightsOff + f * (1 / lightsOn - 1 / lightsOff))
    }
}

/// A nominal time left from the first reading, while the history has no measured discharge
/// slope yet (`ChargeEstimator`): the hours a full charge lasts by the manuals, scaled by the
/// lighting shown and the percent. Approximate figures, not measured by Tecla.
public enum DischargeModel {
    /// The AULA F75 manual: 4000 mAh, about 230 mA with the default effect and 15 mA with the
    /// lights off.
    static let f75 = BatteryLife(lightsOn: 17.5, lightsOff: 266.5)
    /// The AULA F99 Pro manual: 8000 mAh (the F99 is taken to be the same).
    static let f99 = BatteryLife(lightsOn: 53, lightsOff: 400)
    /// Every other model, and an unknown one: a generic, conservative assumption with the
    /// F75's figures (its battery is the smallest known).
    static let generic = f75

    /// Keys in «Personalizado» (`PerKeyColors.count`).
    static let keyCount = Double(PerKeyColors.count)

    public static func fullChargeHours(_ model: KeyboardModel?) -> BatteryLife {
        switch model {
        case .f75: f75
        case .f99, .f99Pro: f99
        case .f87, .f87Pro, .h108, nil: generic
        }
    }

    /// The share of the lighting's draw, 0…1, for the lighting Tecla shows: 0 with the lights
    /// off (effect 0, or brightness 0); in «Personalizado» the keys lit out of 126 when this
    /// keyboard's per-key colours are known (`litKeys`), else 0.5; brightness / 9 on any other
    /// effect. 1 when the lighting is unknown, and on the other effects without a brightness
    /// of their own (19 and 275): the conservative choice.
    public static func lightingFraction(_ lighting: LightingSummary?, litKeys: Int?) -> Double {
        guard let lighting else { return 1 }
        switch lighting.effect {
        case 0: return 0
        case LightingSettings.customMode:
            guard let litKeys else { return 0.5 }
            return min(max(Double(litKeys) / keyCount, 0), 1)
        case let effect where LightingSettings.modesWithoutLevels.contains(effect): return 1
        default:
            return min(max(Double(lighting.brightness) / Double(LightingSettings.maxBrightness), 0), 1)
        }
    }

    /// Hours a full charge of `model` lasts with `lighting` (see `lightingFraction`).
    public static func hoursOnFullCharge(_ model: KeyboardModel?, lighting: LightingSummary?, litKeys: Int?) -> Double {
        fullChargeHours(model).hours(lightingFraction: lightingFraction(lighting, litKeys: litKeys))
    }
}
