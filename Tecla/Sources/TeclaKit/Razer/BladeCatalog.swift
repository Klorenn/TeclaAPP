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

/// A Razer Blade laptop whose built-in keyboard Tecla configures (lighting only).
public struct BladeModel: Equatable, Sendable {
    public let productID: Int
    /// A per-key matrix of 6 × 16 lights. The others have one zone.
    public let perKey: Bool
    public let effects: [BladeEffect]
    /// Shown as-is, except the four 2020 names whose `displayName` uses `tr`.
    let title: String

    /// «Razer» and the model. The four 2020 names with «principios» or «finales» go through `tr`.
    public var displayName: String {
        switch productID {
        case 0x0255: tr("Razer Blade 15 Base (principios de 2020)")
        case 0x0268: tr("Razer Blade 15 Base (finales de 2020)")
        case 0x0252: tr("Razer Blade Stealth 13 (principios de 2020)")
        case 0x0259: tr("Razer Blade Stealth 13 (finales de 2020)")
        default: title
        }
    }
}

/// Every Blade laptop OpenRazer drives as a built-in keyboard (`is_blade_laptop` in
/// `razerkbd_driver.c`), USB vendor `1532`. The monitor, the Linux rule and the «recognised»
/// exclusion all read this list. Lighting follows that driver's probe: a matrix where it creates
/// `matrix_custom_frame`, one zone where it only creates static, spectrum, breathing and reactive.
/// The Pro 17 (2020) is the one matrix without breathing. Fans, power and the logo stay out.
public enum BladeCatalog {
    public static let vendorID = 0x1532

    private static let everyEffect = BladeEffect.allCases
    private static let proEffects: [BladeEffect] = [.off, .staticColor, .spectrum, .waveRight, .waveLeft, .reactive, .custom]
    private static let oneZoneEffects: [BladeEffect] = [.off, .staticColor, .breathing, .spectrum, .reactive]

    /// `(product id, title, per-key)`. One zone and the Pro 17's effect list are applied below.
    private static let entries: [(Int, String, Bool)] = [
        (0x0205, "Razer Blade Stealth", true),
        (0x020F, "Razer Blade QHD", true),
        (0x0210, "Razer Blade Pro (Late 2016)", true),
        (0x0220, "Razer Blade Stealth (Late 2016)", true),
        (0x0224, "Razer Blade (Late 2016)", true),
        (0x0225, "Razer Blade Pro (2017)", true),
        (0x022D, "Razer Blade Stealth (Mid 2017)", true),
        (0x022F, "Razer Blade Pro (2017 Full HD)", true),
        (0x0232, "Razer Blade Stealth (Late 2017)", true),
        (0x0233, "Razer Blade (2018)", true),
        (0x0234, "Razer Blade Pro (2019)", true),
        (0x0239, "Razer Blade Stealth (2019)", false),
        (0x023A, "Razer Blade 15 Advanced (2019)", true),
        (0x023B, "Razer Blade 15 Base (2018)", false),
        (0x0240, "Razer Blade (2018 Mercury)", true),
        (0x0245, "Razer Blade (Mid 2019 Mercury)", true),
        (0x0246, "Razer Blade 15 Base (2019)", false),
        (0x024A, "Razer Blade Stealth (Late 2019)", false),
        (0x024B, "Razer Blade 15 Advanced (Late 2019)", true),
        (0x024C, "Razer Blade Pro (Late 2019)", true),
        (0x024D, "Razer Blade 15 Studio Edition (2019)", true),
        (0x0252, "Razer Blade Stealth 13 (Early 2020)", false),
        (0x0253, "Razer Blade 15 Advanced (2020)", true),
        (0x0255, "Razer Blade 15 Base (Early 2020)", false),
        (0x0256, "Razer Blade Pro 17 (2020)", true),
        (0x0259, "Razer Blade Stealth 13 (Late 2020)", false),
        (0x0268, "Razer Blade 15 Base (Late 2020)", false),
        (0x026A, "Razer Book 13 (2020)", false),
        (0x026D, "Razer Blade 15 Advanced (Early 2021)", true),
        (0x026E, "Razer Blade 17 Pro (Early 2021)", true),
        (0x026F, "Razer Blade 15 Base (Early 2021)", false),
        (0x0270, "Razer Blade 14 (2021)", true),
        (0x0276, "Razer Blade 15 Advanced (Mid 2021)", true),
        (0x0279, "Razer Blade 17 Pro (Mid 2021)", true),
        (0x027A, "Razer Blade 15 Base (2022)", false),
        (0x028A, "Razer Blade 15 Advanced (Early 2022)", true),
        (0x028B, "Razer Blade 17 (2022)", true),
        (0x028C, "Razer Blade 14 (2022)", true),
        (0x029D, "Razer Blade 14 (2023)", true),
        (0x029E, "Razer Blade 15 (2023)", true),
        (0x029F, "Razer Blade 16 (2023)", true),
        (0x02A0, "Razer Blade 18 (2023)", true),
        (0x02B6, "Razer Blade 14 (2024)", true),
        (0x02B8, "Razer Blade 18 (2024)", true),
        (0x02C5, "Razer Blade 14 (2025)", true),
        (0x02C6, "Razer Blade 16 (2025)", true),
        (0x02C7, "Razer Blade 18 (2025)", true),
        (0x02E0, "Razer Blade 16 (2026)", true),
        (0x02E1, "Razer Blade 18 (2026)", true),
    ]

    public static let models: [BladeModel] = entries.map { id, title, perKey in
        let effects = !perKey ? oneZoneEffects : (id == 0x0256 ? proEffects : everyEffect)
        return BladeModel(productID: id, perKey: perKey, effects: effects, title: title)
    }

    public static func model(productID: Int) -> BladeModel? { models.first { $0.productID == productID } }

    public static var productIDs: Set<Int> { Set(models.map(\.productID)) }
}
