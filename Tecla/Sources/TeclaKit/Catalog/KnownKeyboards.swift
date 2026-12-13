import Foundation

/// How a recognised keyboard reaches the Mac.
public enum KeyboardLink: Sendable, Hashable {
    /// Its own USB cable (a catalogued wired ID).
    case cable
    /// A 2.4 GHz receiver (a catalogued dongle ID).
    case receiver
    /// The system says Bluetooth (`Transport`).
    case bluetooth
    /// USB, but not catalogued: a cable or a receiver, Tecla cannot tell.
    case usb

    /// «Cable USB», «Receptor 2.4G», «Bluetooth», «USB».
    public var label: String {
        switch self {
        case .cable: tr("Cable USB")
        case .receiver: tr("Receptor 2.4G")
        case .bluetooth: tr("Bluetooth")
        case .usb: tr("USB")
        }
    }
}

/// A brand Tecla can name: by a catalogued ID, by its own vendor ID or by the product name.
public enum KeyboardBrand: String, Sendable, Hashable, CaseIterable {
    case aula = "AULA"
    case logitech = "Logitech"
    case razer = "Razer"
    case corsair = "Corsair"
    case steelSeries = "SteelSeries"
    case hyperX = "HyperX"
    case keychron = "Keychron"
    case redragon = "Redragon"
    case royalKludge = "Royal Kludge"
    case akko = "Akko"
    case epomaker = "Epomaker"
    case monsGeek = "MonsGeek"
    case apple = "Apple"

    /// The brand as it is written; never translated.
    public var name: String { rawValue }
}

/// One VID:PID of `KnownKeyboards`: keyboards and keyboard receivers only.
public struct KnownKeyboard: Sendable, Equatable {
    public enum Identity: Sendable, Equatable {
        /// One model of one brand.
        case model(KeyboardBrand, String)
        /// Several models of one brand share the ID: the brand is known, the model is not.
        case brand(KeyboardBrand, models: [String])
        /// A receiver that carries several keyboards: it names the receiver, never a keyboard.
        case receiver(KeyboardBrand?, String)
        /// A chip's ID that many brands share: no brand, only the chip or platform.
        case shared(String)
    }

    public let vid: UInt16
    public let pid: UInt16
    public let identity: Identity
    /// `.cable` or `.receiver`; Bluetooth comes from the registry at runtime.
    public let link: KeyboardLink
    /// Logitech's HID++ 2.0 battery may be read on its 0xFF00/2 interface (`HIDPPBatteryReader`).
    public let hidppBattery: Bool

    init(_ vid: UInt16, _ pid: UInt16, _ identity: Identity, _ link: KeyboardLink = .cable, hidppBattery: Bool = false) {
        self.vid = vid
        self.pid = pid
        self.identity = identity
        self.link = link
        self.hidppBattery = hidppBattery
    }

    public var brand: KeyboardBrand? {
        switch identity {
        case .model(let brand, _), .brand(let brand, _): brand
        case .receiver(let brand, _): brand
        case .shared: nil
        }
    }

    /// The name with no product name: «Logitech G915», «Receptor Logitech LIGHTSPEED»,
    /// «Teclado Redragon», «Teclado SinoWealth».
    public var displayName: String {
        switch identity {
        case .model(let brand, let model): "\(brand.name) \(model)"
        case .brand(let brand, _): tr("Teclado %@", brand.name)
        case .receiver(_, let name): tr("Receptor %@", name)
        case .shared(let platform): tr("Teclado %@", platform)
        }
    }
}

/// One HID interface as the registry describes it (`IOKitPresenceWatcher`); nothing is opened.
public struct HIDUsagePair: Sendable, Hashable {
    public let page: Int
    public let usage: Int

    public init(page: Int, usage: Int) {
        self.page = page
        self.usage = usage
    }
}

public struct HIDInterfaceInfo: Sendable, Equatable {
    public let vendorID: UInt16
    public let productID: UInt16
    public let product: String?
    public let primaryUsagePage: Int
    public let primaryUsage: Int
    /// Every top-level collection (`DeviceUsagePairs`).
    public let usagePairs: [HIDUsagePair]
    /// «USB», «Bluetooth», «Bluetooth Low Energy», «SPI», «FIFO»…
    public let transport: String?
    public let builtIn: Bool
    /// The interfaces of one physical device share it.
    public let locationID: Int?
    public let registryID: UInt64

    public init(vendorID: UInt16, productID: UInt16, product: String?, primaryUsagePage: Int, primaryUsage: Int,
                usagePairs: [HIDUsagePair], transport: String?, builtIn: Bool, locationID: Int?, registryID: UInt64) {
        self.vendorID = vendorID
        self.productID = productID
        self.product = product
        self.primaryUsagePage = primaryUsagePage
        self.primaryUsage = primaryUsage
        self.usagePairs = usagePairs
        self.transport = transport
        self.builtIn = builtIn
        self.locationID = locationID
        self.registryID = registryID
    }

    /// Generic Desktop / Keyboard as the primary usage.
    var isKeyboard: Bool { primaryUsagePage == 0x01 && primaryUsage == 0x06 }
    /// Generic Desktop / Mouse or Pointer as the primary usage.
    var isPointer: Bool { primaryUsagePage == 0x01 && (primaryUsage == 0x02 || primaryUsage == 0x01) }
    var isVendor: Bool { primaryUsagePage >= 0xFF00 }
}

/// Where a catalogued Logitech keyboard's HID++ battery can be asked: its 0xFF00/2 interface
/// and the device index (0xFF on its cable, 1 behind a LIGHTSPEED receiver).
public struct HIDPPTarget: Sendable, Hashable {
    public let registryID: UInt64
    public let deviceIndex: UInt8

    public init(registryID: UInt64, deviceIndex: UInt8) {
        self.registryID = registryID
        self.deviceIndex = deviceIndex
    }
}

/// A recognised keyboard with the interfaces it showed up as.
public struct KeyboardPresence: Sendable, Equatable {
    public let keyboard: RecognizedKeyboard
    /// Every matched interface, in order: where the registry may hold its battery.
    public let registryIDs: [UInt64]
    public let hidpp: HIDPPTarget?

    public init(keyboard: RecognizedKeyboard, registryIDs: [UInt64], hidpp: HIDPPTarget?) {
        self.keyboard = keyboard
        self.registryIDs = registryIDs
        self.hidpp = hidpp
    }
}

/// Keyboards of other brands, recognised from IOKit properties alone (never opened).
///
/// Sources (`docs/otras-marcas.md`): high and medium confidence entries of the research on
/// OpenRGB, OpenRazer, Solaar, ckb-next, dokutan/rgb_keyboard, sharkfin and keylume.
public enum KnownKeyboards {
    /// VID:PID → brand and model, or receiver, or shared chip.
    public static let entries: [KnownKeyboard] = logitech + razer + corsair + steelSeries + hyperX + redragon
        + royalKludge + shared

    /// A brand's own vendor ID: its keyboards are that brand's, whatever the model. Apple's
    /// 05AC:024F is borrowed by many keyboards in Mac mode, so it does not count
    /// (`borrowedPairs`); 0x004C is Apple's Bluetooth company ID.
    public static let vendorBrands: [UInt16: KeyboardBrand] = [
        0x046D: .logitech, 0x1532: .razer, 0x1B1C: .corsair, 0x1038: .steelSeries, 0x0951: .hyperX,
        0x3434: .keychron, 0x05AC: .apple, 0x004C: .apple,
    ]
    static let borrowedPairs: Set<UInt32> = [key(0x05AC, 0x024F)]

    /// Brands a product name may say: a whole word, any case.
    static let namedBrands: [KeyboardBrand] = [.aula, .logitech, .razer, .corsair, .steelSeries, .hyperX, .keychron,
                                                .redragon, .royalKludge, .akko, .epomaker, .monsGeek]

    private static let byPair: [UInt32: KnownKeyboard] = Dictionary(
        entries.map { (key($0.vid, $0.pid), $0) }, uniquingKeysWith: { first, _ in first })

    public static func entry(vid: UInt16, pid: UInt16) -> KnownKeyboard? { byPair[key(vid, pid)] }

    // MARK: - Recognising

    /// The keyboard `interface` belongs to, or `nil`. `all` are every interface present, for
    /// the mouse next to it. In order:
    /// 1. AULA's receiver and cable stay with `IOKitDeviceMonitor`: `nil`.
    /// 2. `AulaCatalog`, as before.
    /// 3. The Mac's own keyboard (built in, SPI/FIFO, «Apple Internal Keyboard»): `nil`.
    /// 4. A catalogued VID:PID, on its keyboard interface or a vendor one.
    /// 5. Otherwise only a keyboard interface that does not look like a mouse, a token or a
    ///    virtual device: by the brand's vendor ID, or any other with its product name.
    public static func recognize(_ interface: HIDInterfaceInfo, among all: [HIDInterfaceInfo]) -> RecognizedKeyboard? {
        let vid = interface.vendorID, pid = interface.productID
        guard !AulaCatalog.monitorPairs.contains(key(vid, pid)) else { return nil }
        if let aula = AulaCatalog.recognize(vid: vid, pid: pid, product: interface.product) { return aula }
        guard !isBuiltIn(interface) else { return nil }
        let product = cleaned(interface.product)
        let bluetooth = interface.transport?.localizedCaseInsensitiveContains("bluetooth") == true

        if let entry = entry(vid: vid, pid: pid) {
            guard interface.isKeyboard || interface.isVendor else { return nil }
            return keyboard(for: entry, interface, product: product, bluetooth: bluetooth)
        }
        guard interface.isKeyboard, !notKeyboardVendors.contains(vid), !looksLikeAnotherDevice(product),
              !hasMouseNextToIt(interface, all, product)
        else { return nil }
        let link: KeyboardLink = bluetooth ? .bluetooth : .usb
        if let brand = vendorBrands[vid], !borrowedPairs.contains(key(vid, pid)) {
            return RecognizedKeyboard(vendorID: vid, productID: pid, product: interface.product,
                                      name: name(product, brand: brand), link: link, brand: brand, source: .vendor)
        }
        let brand = namedBrand(in: product)
        let name = product.map { name($0, brand: brand) } ?? tr("Teclado (%@:%@)", hex(vid), hex(pid))
        return RecognizedKeyboard(vendorID: vid, productID: pid, product: interface.product, name: name, link: link,
                                  brand: brand, source: .generic)
    }

    /// One presence per keyboard, AULA's first (it stays the one the header shows), then in
    /// order of first appearance. HID++ targets only when `hidppBattery` (the user turned the
    /// experimental Logitech read on); otherwise none is built.
    public static func presences(in interfaces: [HIDInterfaceInfo], hidppBattery: Bool = false) -> [KeyboardPresence] {
        var order: [RecognizedKeyboard] = []
        var ids: [RecognizedKeyboard: [UInt64]] = [:]
        var targets: [RecognizedKeyboard: HIDPPTarget] = [:]
        for interface in interfaces {
            guard let keyboard = recognize(interface, among: interfaces) else { continue }
            if ids[keyboard] == nil { order.append(keyboard) }
            ids[keyboard, default: []].append(interface.registryID)
            if hidppBattery, targets[keyboard] == nil, let target = hidppTarget(interface, keyboard) {
                targets[keyboard] = target
            }
        }
        let sorted = order.filter(\.isAula) + order.filter { !$0.isAula }
        return sorted.map { KeyboardPresence(keyboard: $0, registryIDs: ids[$0] ?? [], hidpp: targets[$0]) }
    }

    /// The HID++ long-report interface (0xFF00, usage 2, as Solaar and OpenRGB use it) of a
    /// catalogued Logitech keyboard marked `hidppBattery`, by USB only.
    static func hidppTarget(_ interface: HIDInterfaceInfo, _ keyboard: RecognizedKeyboard) -> HIDPPTarget? {
        guard keyboard.source == .catalog, keyboard.link == .cable || keyboard.link == .receiver,
              let entry = entry(vid: interface.vendorID, pid: interface.productID),
              entry.hidppBattery, entry.brand == .logitech,
              interface.usagePairs.contains(HIDUsagePair(page: 0xFF00, usage: 0x02))
        else { return nil }
        return HIDPPTarget(registryID: interface.registryID, deviceIndex: entry.link == .receiver ? 0x01 : 0xFF)
    }

    private static func keyboard(for entry: KnownKeyboard, _ interface: HIDInterfaceInfo, product: String?,
                                 bluetooth: Bool) -> RecognizedKeyboard {
        var brand = entry.brand
        let name: String
        switch entry.identity {
        case .model, .receiver:
            name = entry.displayName
        case .brand(let owner, _):
            name = product.map { self.name($0, brand: owner) } ?? entry.displayName
        case .shared(let platform):
            brand = namedBrand(in: product)
            if let brand, let product {
                name = self.name(product, brand: brand)
            } else {
                name = product.map { tr("Teclado %@ (%@)", platform, $0) } ?? entry.displayName
            }
        }
        return RecognizedKeyboard(vendorID: entry.vid, productID: entry.pid, product: interface.product, name: name,
                                  link: bluetooth ? .bluetooth : entry.link, brand: brand, source: .catalog)
    }

    /// «Logitech MX Keys» from «MX Keys»; a product name that says the brand already stays.
    private static func name(_ product: String?, brand: KeyboardBrand?) -> String {
        guard let brand else { return product ?? "" }
        guard let product else { return tr("Teclado %@", brand.name) }
        return contains(product, word: brand.name) ? product : "\(brand.name) \(product)"
    }

    static func namedBrand(in product: String?) -> KeyboardBrand? {
        guard let product else { return nil }
        return namedBrands.first { contains(product, word: $0.name) }
    }

    // MARK: - What is not a peripheral keyboard

    static func isBuiltIn(_ interface: HIDInterfaceInfo) -> Bool {
        let transport = interface.transport?.uppercased()
        return interface.builtIn || transport == "SPI" || transport == "FIFO"
            || interface.product?.localizedCaseInsensitiveContains("Apple Internal Keyboard") == true
    }

    /// Words of devices that carry a keyboard interface without being keyboards, unless the
    /// name also says keyboard.
    static let otherDeviceWords = ["mouse", "mice", "maus", "souris", "ratón", "raton", "trackpad", "trackball",
                                   "touchpad", "presenter", "spotlight", "remote", "security key", "scanner",
                                   "headset", "gamepad", "joystick", "mx master", "mx anywhere", "mx ergo",
                                   "mx vertical"]
    /// Never a keyboard, whatever else the name says: virtual keyboards (Karabiner…) and tokens.
    static let notKeyboardWords = ["virtual", "yubikey"]
    static let keyboardWords = ["keyboard", "keypad", "kbd", "teclado", "tastatur", "clavier"]
    /// Yubico: security keys that type one-time codes.
    static let notKeyboardVendors: Set<UInt16> = [0x1050]

    private static func looksLikeAnotherDevice(_ product: String?) -> Bool {
        guard let product else { return false }
        if notKeyboardWords.contains(where: { product.localizedCaseInsensitiveContains($0) }) { return true }
        return otherDeviceWords.contains { product.localizedCaseInsensitiveContains($0) } && !namesKeyboard(product)
    }

    private static func namesKeyboard(_ product: String?) -> Bool {
        guard let product else { return false }
        return keyboardWords.contains { product.localizedCaseInsensitiveContains($0) }
    }

    /// Another interface of the same device (VID, PID and location) is a mouse, and the name
    /// does not say keyboard: a mouse with macro keys, or a receiver Tecla cannot place.
    private static func hasMouseNextToIt(_ interface: HIDInterfaceInfo, _ all: [HIDInterfaceInfo],
                                         _ product: String?) -> Bool {
        guard let location = interface.locationID, !namesKeyboard(product) else { return false }
        return all.contains {
            $0.registryID != interface.registryID && $0.vendorID == interface.vendorID
                && $0.productID == interface.productID && $0.locationID == location && $0.isPointer
        }
    }

    // MARK: - Helpers

    private static func cleaned(_ product: String?) -> String? {
        guard let text = product?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func contains(_ text: String, word: String) -> Bool {
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: word) + "(?![\\p{L}\\p{N}])"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func key(_ vid: UInt16, _ pid: UInt16) -> UInt32 { UInt32(vid) << 16 | UInt32(pid) }

    static func hex(_ value: UInt16) -> String {
        let digits = String(value, radix: 16, uppercase: true)
        return String(repeating: "0", count: 4 - digits.count) + digits
    }
}
