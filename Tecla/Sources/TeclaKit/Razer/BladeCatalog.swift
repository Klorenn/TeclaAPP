/// One of the effects a Blade's lighting can show, in the order of the window's list.
public enum BladeEffect: Int, CaseIterable, Sendable {
    case off = 0, staticColor, breathing, spectrum, waveRight, waveLeft, reactive, custom

    /// The name in `Localization.current`. The words the AULA effects have too share their translation.
    public var displayName: String {
        switch self {
        case .off: tr("Apagado")
        case .staticColor: tr("Estático")
        case .breathing: tr("Respiración")
        case .spectrum: tr("Espectro")
        case .waveRight: tr("Onda hacia la derecha")
        case .waveLeft: tr("Onda hacia la izquierda")
        case .reactive: tr("Reactivo")
        case .custom: tr("Personalizado")
        }
    }
}

/// A 2020 Razer Blade whose built-in keyboard Tecla configures (lighting only).
public struct BladeModel: Equatable, Sendable {
    public let productID: Int
    /// A per-key matrix of 6 × 16 lights (the 15 Advanced and the Pro 17); the others have one zone.
    public let perKey: Bool
    public let effects: [BladeEffect]

    /// «Razer», the name of the design's table, and the year, in `Localization.current`.
    public var displayName: String {
        switch productID {
        case 0x0253: "Razer Blade 15 Advanced (2020)"
        case 0x0256: "Razer Blade Pro 17 (2020)"
        case 0x0255: tr("Razer Blade 15 Base (principios de 2020)")
        case 0x0268: tr("Razer Blade 15 Base (finales de 2020)")
        case 0x0252: tr("Razer Blade Stealth 13 (principios de 2020)")
        case 0x0259: tr("Razer Blade Stealth 13 (finales de 2020)")
        case 0x026A: "Razer Book 13 (2020)"
        default: "Razer Blade (\(String(productID, radix: 16, uppercase: true)))"
        }
    }
}

/// The seven models of 2020 and their USB ids (design «Los siete modelos»): the single list of
/// ids the monitor, the Linux rule and the «recognised» exclusion come from.
public enum BladeCatalog {
    public static let vendorID = 0x1532

    private static let everyEffect = BladeEffect.allCases
    private static let proEffects: [BladeEffect] = [.off, .staticColor, .spectrum, .waveRight, .waveLeft, .reactive, .custom]
    private static let oneZoneEffects: [BladeEffect] = [.off, .staticColor, .breathing, .spectrum, .reactive]

    public static let models: [BladeModel] = [
        BladeModel(productID: 0x0253, perKey: true, effects: everyEffect),
        BladeModel(productID: 0x0256, perKey: true, effects: proEffects),
        BladeModel(productID: 0x0255, perKey: false, effects: oneZoneEffects),
        BladeModel(productID: 0x0268, perKey: false, effects: oneZoneEffects),
        BladeModel(productID: 0x0252, perKey: false, effects: oneZoneEffects),
        BladeModel(productID: 0x0259, perKey: false, effects: oneZoneEffects),
        BladeModel(productID: 0x026A, perKey: false, effects: oneZoneEffects),
    ]

    public static func model(productID: Int) -> BladeModel? { models.first { $0.productID == productID } }

    public static var productIDs: Set<Int> { Set(models.map(\.productID)) }
}
