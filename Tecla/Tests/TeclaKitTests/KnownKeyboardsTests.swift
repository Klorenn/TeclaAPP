import Foundation
import Testing
@testable import TeclaKit

/// One HID interface as the presence watcher reads it from the registry (nothing is opened).
private func hid(_ vid: UInt16, _ pid: UInt16, _ product: String?, page: Int = 0x01, usage: Int = 0x06,
                 pairs: [HIDUsagePair] = [], transport: String? = "USB", builtIn: Bool = false,
                 location: Int? = 0x0110_0000, id: UInt64 = 1) -> HIDInterfaceInfo {
    HIDInterfaceInfo(vendorID: vid, productID: pid, product: product, primaryUsagePage: page, primaryUsage: usage,
                     usagePairs: pairs.isEmpty ? [HIDUsagePair(page: page, usage: usage)] : pairs,
                     transport: transport, builtIn: builtIn, locationID: location, registryID: id)
}

private func recognize(_ interface: HIDInterfaceInfo, among others: [HIDInterfaceInfo] = []) -> RecognizedKeyboard? {
    KnownKeyboards.recognize(interface, among: [interface] + others)
}

// MARK: - The catalog

@Test func catalogSizePerBrand() {
    func count(_ brand: KeyboardBrand?) -> Int { KnownKeyboards.entries.filter { $0.brand == brand }.count }
    #expect(count(.logitech) == 7)
    #expect(count(.razer) == 40)
    #expect(count(.corsair) == 31)
    #expect(count(.steelSeries) == 19)
    #expect(count(.hyperX) == 5)
    #expect(count(.redragon) == 3)
    #expect(count(.royalKludge) == 2)
    // SinoWealth 258A:0049 and the Rongyuan (Akko, Epomaker…) IDs: no single brand.
    #expect(count(nil) == 6)
    #expect(KnownKeyboards.entries.count == 113)
}

@Test func catalogPairsAreUniqueAndLeaveAulaAlone() {
    let pairs = KnownKeyboards.entries.map { UInt32($0.vid) << 16 | UInt32($0.pid) }
    #expect(Set(pairs).count == pairs.count)
    let aula = Set(AulaCatalog.keyboards.map { UInt32($0.vid) << 16 | UInt32($0.pid) })
    #expect(aula.isDisjoint(with: pairs))
    #expect(!pairs.contains(0x3554_FA09) && !pairs.contains(0x258A_010C))
}

/// Keyboards and keyboard receivers only: no mouse, headset or other device in the table.
@Test func catalogIsKeyboardsOnly() {
    for entry in KnownKeyboards.entries {
        let text = entry.displayName.lowercased()
        for word in ["mouse", "headset", "mice", "pad", "controller"] {
            #expect(!text.contains(word), "\(entry.displayName)")
        }
    }
}

// MARK: - Catalogued keyboards

@Test func catalogModelWithItsBrandAndConnection() throws {
    let g915 = try #require(recognize(hid(0x046D, 0xC33E, "G915 RGB MECHANICAL GAMING KEYBOARD")))
    #expect(g915.name == "Logitech G915")
    #expect(g915.brand == .logitech && g915.link == .cable && g915.source == .catalog)
    let razer = try #require(recognize(hid(0x1532, 0x025C, "Razer BlackWidow V3 Pro")))
    #expect(razer.name == "Razer BlackWidow V3 Pro" && razer.link == .receiver)
    #expect(recognize(hid(0x1B1C, 0x1B13, nil))?.name == "Corsair K70 RGB")
    #expect(recognize(hid(0x1038, 0x1614, nil))?.name == "SteelSeries Apex Pro TKL")
    #expect(recognize(hid(0x03F0, 0x0591, nil))?.name == "HyperX Alloy Origins")
    #expect(recognize(hid(0x0C45, 0x5104, nil))?.name == "Redragon K552 Kumara")
    #expect(recognize(hid(0x258A, 0x00C8, nil))?.name == "Royal Kludge RK84")
}

@Test func bluetoothComesFromTheTransport() throws {
    let keyboard = try #require(recognize(hid(0x046D, 0xC33E, "G915", transport: "Bluetooth Low Energy")))
    #expect(keyboard.link == .bluetooth)
    #expect(recognize(hid(0x046D, 0xB35F, "G915 TKL", transport: "Bluetooth"))?.link == .bluetooth)
}

/// LIGHTSPEED receivers serve several keyboards (and mice): their name is the receiver's.
@Test func receiversNameTheReceiverNotTheKeyboard() throws {
    for pid: UInt16 in [0xC541, 0xC545] {
        let receiver = try #require(recognize(hid(0x046D, pid, "USB Receiver")))
        #expect(receiver.name == "Receptor Logitech LIGHTSPEED")
        #expect(receiver.brand == .logitech && receiver.link == .receiver)
    }
    #expect(recognize(hid(0x3151, 0x4011, "2.4G Wireless Receiver"))?.name == "Receptor Rongyuan 2.4G")
}

/// 046D:C547 is a shared LIGHTSPEED receiver that can come with mice: not catalogued, so it goes
/// through the generic checks, and with its mouse collection next to it is no keyboard.
@Test func sharedLightspeedReceiverC547IsNoCataloguedKeyboard() {
    #expect(KnownKeyboards.entry(vid: 0x046D, pid: 0xC547) == nil)
    let interfaces = [
        hid(0x046D, 0xC547, "USB Receiver", id: 1),
        hid(0x046D, 0xC547, "USB Receiver", page: 0x01, usage: 0x02, id: 2),
        hid(0x046D, 0xC547, "USB Receiver", page: 0xFF00, usage: 0x01,
            pairs: [HIDUsagePair(page: 0xFF00, usage: 0x01), HIDUsagePair(page: 0xFF00, usage: 0x02)], id: 3),
    ]
    #expect(recognize(interfaces[0], among: Array(interfaces.dropFirst())) == nil)
    #expect(KnownKeyboards.presences(in: interfaces, hidppBattery: true).isEmpty)
    // Even alone, with HID++ on, it is never a HID++ target.
    let alone = [interfaces[0], interfaces[2]]
    #expect(KnownKeyboards.presences(in: alone, hidppBattery: true).allSatisfy { $0.hidpp == nil })
    #expect(KnownKeyboards.presences(in: alone, hidppBattery: true).first?.keyboard.source == .vendor)
}

/// One Redragon ID for several models: the brand, and the product name for the rest.
@Test func severalModelsOfOneBrandShowTheBrand() {
    #expect(recognize(hid(0x0C45, 0x5004, "USB KEYBOARD"))?.name == "Redragon USB KEYBOARD")
    #expect(recognize(hid(0x0C45, 0x5004, "Redragon K556"))?.name == "Redragon K556")
    #expect(recognize(hid(0x0C45, 0x5004, nil))?.name == "Teclado Redragon")
    #expect(recognize(hid(0x0C45, 0x5004, nil))?.brand == .redragon)
}

/// 258A:0049 belongs to 20+ keyboards of 10+ brands: never a brand the device does not name.
@Test func sharedChipIDsClaimNoBrand() throws {
    let generic = try #require(recognize(hid(0x258A, 0x0049, "Gaming Keyboard")))
    #expect(generic.name == "Teclado SinoWealth (Gaming Keyboard)")
    #expect(generic.brand == nil && generic.source == .catalog)
    #expect(recognize(hid(0x258A, 0x0049, nil))?.name == "Teclado SinoWealth")
    #expect(recognize(hid(0x258A, 0x0049, "   "))?.name == "Teclado SinoWealth")
    // The product name itself says the brand.
    let named = try #require(recognize(hid(0x258A, 0x0049, "Redragon K617 FIZZ")))
    #expect(named.name == "Redragon K617 FIZZ" && named.brand == .redragon)
    #expect(recognize(hid(0x3151, 0x4002, "AKKO 3098B"))?.brand == .akko)
    #expect(recognize(hid(0x3151, 0x4002, "USB Keyboard"))?.name == "Teclado Rongyuan (USB Keyboard)")
    // A brand inside another word does not count.
    #expect(recognize(hid(0x258A, 0x0049, "Bakkoo"))?.brand == nil)
}

/// The Compx receiver and the 258A:010C cable stay with `IOKitDeviceMonitor`, AULA's path.
@Test func aulaReceiverAndCableAreNotRecognisedHere() {
    #expect(recognize(hid(0x3554, 0xFA09, "2.4G Wireless Receiver")) == nil)
    #expect(recognize(hid(0x258A, 0x010C, "Gaming Keyboard")) == nil)
    #expect(recognize(hid(0x258A, 0x010C, "Gaming Keyboard", page: 0xFF00, usage: 0x01)) == nil)
}

@Test func aulaCatalogComesFirst() throws {
    let hero = try #require(recognize(hid(0x372E, 0x103E, "HERO 68 HE", page: 0xFF60, usage: 0x61)))
    #expect(hero.name == "AULA HERO 68 HE" && hero.source == .aula && hero.brand == .aula && hero.isAula)
    let dongle = try #require(recognize(hid(0x05AC, 0x024F, "2.4G Dongle")))
    #expect(dongle.name == "AULA F75Max" && dongle.isAula)
}

/// A catalogued pair counts on its keyboard interface or a vendor one; never its mouse or
/// consumer interface alone.
@Test func catalogMatchesKeyboardOrVendorInterfaces() {
    #expect(recognize(hid(0x046D, 0xC33E, "G915", page: 0xFF00, usage: 0x01)) != nil)
    #expect(recognize(hid(0x046D, 0xC33E, "G915", page: 0x01, usage: 0x02)) == nil)
    #expect(recognize(hid(0x046D, 0xC33E, "G915", page: 0x0C, usage: 0x01)) == nil)
    #expect(recognize(hid(0x1532, 0x024E, nil, page: 0x01, usage: 0x80)) == nil)
}

// MARK: - Brands by vendor ID, and any other keyboard

@Test func brandVendorIDsNameTheBrandWithTheProduct() throws {
    #expect(recognize(hid(0x046D, 0xB35B, "MX Keys", transport: "Bluetooth Low Energy"))?.name == "Logitech MX Keys")
    #expect(recognize(hid(0x3434, 0x0281, "Keychron Q1 Pro"))?.name == "Keychron Q1 Pro")
    let keychron = try #require(recognize(hid(0x3434, 0x0281, nil)))
    #expect(keychron.name == "Teclado Keychron" && keychron.brand == .keychron && keychron.source == .vendor)
    let magic = try #require(recognize(hid(0x004C, 0x029C, "Magic Keyboard", transport: "Bluetooth")))
    #expect(magic.name == "Apple Magic Keyboard" && magic.brand == .apple && magic.link == .bluetooth)
    // A brand's vendor ID only counts on a keyboard interface.
    #expect(recognize(hid(0x046D, 0xB35B, "MX Keys", page: 0xFF00, usage: 0x01)) == nil)
}

/// 05AC:024F is Apple's ID, borrowed by many keyboards in Mac mode: never «Apple».
@Test func borrowedAppleIDIsNoAppleKeyboard() throws {
    let keychron = try #require(recognize(hid(0x05AC, 0x024F, "Keychron K2")))
    #expect(keychron.brand == .keychron && keychron.name == "Keychron K2" && keychron.source == .generic)
    let unnamed = try #require(recognize(hid(0x05AC, 0x024F, "Bluetooth Keyboard")))
    #expect(unnamed.brand == nil && unnamed.name == "Bluetooth Keyboard")
}

@Test func anyOtherKeyboardGetsItsProductName() throws {
    let other = try #require(recognize(hid(0x1234, 0x5678, "USB Keyboard")))
    #expect(other.name == "USB Keyboard" && other.brand == nil && other.source == .generic && other.link == .usb)
    #expect(recognize(hid(0x1234, 0x5678, nil))?.name == "Teclado (1234:5678)")
    #expect(recognize(hid(0x1234, 0x5678, "BT Keyboard", transport: "Bluetooth"))?.link == .bluetooth)
    // Not a keyboard interface: nothing.
    #expect(recognize(hid(0x1234, 0x5678, "USB Keyboard", page: 0x0C, usage: 0x01)) == nil)
    #expect(recognize(hid(0x1234, 0x5678, "USB Keyboard", page: 0xFF00, usage: 0x01)) == nil)
}

/// The Mac's own keyboard is no peripheral.
@Test func builtInKeyboardIsLeftOut() {
    #expect(recognize(hid(0x05AC, 0x0343, "Apple Internal Keyboard / Trackpad", transport: "FIFO")) == nil)
    #expect(recognize(hid(0x05AC, 0x027E, "Apple Internal Keyboard / Trackpad", transport: "SPI")) == nil)
    #expect(recognize(hid(0x05AC, 0x0262, "Apple Internal Keyboard / Trackpad", transport: "USB")) == nil)
    #expect(recognize(hid(0x05AC, 0x0343, "Keyboard", transport: "USB", builtIn: true)) == nil)
}

/// Mice, tokens and virtual devices that also carry a keyboard interface are no keyboards.
@Test func miceAndOtherKeyboardLookalikesAreLeftOut() {
    #expect(recognize(hid(0x046D, 0xC08B, "G502 HERO Gaming Mouse")) == nil)
    #expect(recognize(hid(0x1234, 0x0001, "Wireless Mouse")) == nil)
    #expect(recognize(hid(0x046D, 0xB023, "MX Master 3", transport: "Bluetooth Low Energy")) == nil)
    #expect(recognize(hid(0x1050, 0x0407, "YubiKey OTP+FIDO+CCID")) == nil)
    #expect(recognize(hid(0x16C0, 0x27DB, "Karabiner DriverKit VirtualHIDKeyboard 1.8.0")) == nil)
    #expect(recognize(hid(0x046D, 0xC53F, "USB Receiver", page: 0x01, usage: 0x02)) == nil)
    // A device whose other interface is a mouse, and whose name does not say keyboard.
    let mouse = hid(0x1532, 0x0084, "Razer DeathAdder V2", page: 0x01, usage: 0x02, id: 2)
    #expect(recognize(hid(0x1532, 0x0084, "Razer DeathAdder V2", id: 1), among: [mouse]) == nil)
    let receiver = hid(0x046D, 0xC52B, "USB Receiver", page: 0x01, usage: 0x02, id: 2)
    #expect(recognize(hid(0x046D, 0xC52B, "USB Receiver", id: 1), among: [receiver]) == nil)
    // The same, named as a keyboard, stays.
    let pad = hid(0x1532, 0x0999, "Razer Keyboard X", page: 0x01, usage: 0x02, id: 2)
    #expect(recognize(hid(0x1532, 0x0999, "Razer Keyboard X", id: 1), among: [pad])?.name == "Razer Keyboard X")
    // A mouse elsewhere (another location) does not count.
    let elsewhere = hid(0x1532, 0x0084, "Razer DeathAdder V2", page: 0x01, usage: 0x02, location: 0x0200_0000, id: 2)
    #expect(recognize(hid(0x1532, 0x0084, "Razer DeathAdder V2", id: 1), among: [elsewhere]) != nil)
    // Catalogued keyboards keep their mouse interface (macro keys) without losing their name.
    let macro = hid(0x1532, 0x024E, nil, page: 0x01, usage: 0x02, id: 2)
    #expect(recognize(hid(0x1532, 0x024E, nil, id: 1), among: [macro])?.name == "Razer BlackWidow V3")
}

// MARK: - Several interfaces, one keyboard

@Test func interfacesOfOneKeyboardAreOnePresence() {
    let interfaces = [
        hid(0x046D, 0xC33E, "G915", id: 10),
        hid(0x046D, 0xC33E, "G915", page: 0x0C, usage: 0x01, id: 11),
        hid(0x046D, 0xC33E, "G915", page: 0xFF00, usage: 0x01,
            pairs: [HIDUsagePair(page: 0xFF00, usage: 0x01), HIDUsagePair(page: 0xFF00, usage: 0x02)], id: 12),
        hid(0x1234, 0x5678, "USB Keyboard", location: 0x0200_0000, id: 20),
        hid(0x372E, 0x103E, "HERO 68 HE", page: 0xFF60, usage: 0x61, location: 0x0300_0000, id: 30),
    ]
    let presences = KnownKeyboards.presences(in: interfaces, hidppBattery: true)
    // AULA first: it stays the keyboard the header shows.
    #expect(presences.map(\.keyboard.name) == ["AULA HERO 68 HE", "Logitech G915", "USB Keyboard"])
    #expect(presences[1].registryIDs == [10, 12])
    #expect(presences[1].hidpp == HIDPPTarget(registryID: 12, deviceIndex: 0xFF))
    #expect(presences[0].hidpp == nil && presences[2].hidpp == nil)
}

/// HID++ only on the vendor interface with the long report (0xFF00, usage 2) of the
/// catalogued G915 family: 0xFF wired, 1 behind a LIGHTSPEED receiver, nothing else.
@Test func hidppTargetsOnlyCataloguedLogitechLongInterfaces() {
    func target(_ pid: UInt16, pairs: [HIDUsagePair], transport: String = "USB") -> HIDPPTarget? {
        let page = pairs.first?.page ?? 1, usage = pairs.first?.usage ?? 6
        return KnownKeyboards.presences(in: [hid(0x046D, pid, "G915", page: page, usage: usage, pairs: pairs,
                                                 transport: transport, id: 7)], hidppBattery: true).first?.hidpp
    }
    let long = [HIDUsagePair(page: 0xFF00, usage: 0x01), HIDUsagePair(page: 0xFF00, usage: 0x02)]
    #expect(target(0xC33E, pairs: long) == HIDPPTarget(registryID: 7, deviceIndex: 0xFF))
    #expect(target(0xC343, pairs: long) == HIDPPTarget(registryID: 7, deviceIndex: 0xFF))
    for receiver: UInt16 in [0xC541, 0xC545] {
        #expect(target(receiver, pairs: long) == HIDPPTarget(registryID: 7, deviceIndex: 0x01))
    }
    #expect(target(0xC547, pairs: long) == nil)                       // shared with mice
    #expect(target(0xC33E, pairs: [HIDUsagePair(page: 0xFF00, usage: 0x01)]) == nil)
    #expect(target(0xC33F, pairs: long) == nil)                       // G815: wired only, 0xFF43
    #expect(target(0xC33E, pairs: long, transport: "Bluetooth") == nil)
    #expect(target(0xB35B, pairs: long) == nil)                       // not in the catalog
}

/// The Logitech HID++ read is off unless the user turned it on: no target at all.
@Test func hidppTargetsOnlyWhenTurnedOn() {
    let interfaces = [
        hid(0x046D, 0xC33E, "G915", id: 10),
        hid(0x046D, 0xC33E, "G915", page: 0xFF00, usage: 0x01,
            pairs: [HIDUsagePair(page: 0xFF00, usage: 0x01), HIDUsagePair(page: 0xFF00, usage: 0x02)], id: 12),
    ]
    #expect(KnownKeyboards.presences(in: interfaces).map(\.hidpp) == [nil])
    #expect(KnownKeyboards.presences(in: interfaces, hidppBattery: false).map(\.hidpp) == [nil])
    #expect(KnownKeyboards.presences(in: interfaces, hidppBattery: true).map(\.hidpp)
            == [HIDPPTarget(registryID: 12, deviceIndex: 0xFF)])
    // Recognition is the same either way.
    #expect(KnownKeyboards.presences(in: interfaces).map(\.keyboard)
            == KnownKeyboards.presences(in: interfaces, hidppBattery: true).map(\.keyboard))
}

@Test func recognizedKeyboardsKeepTheOldAulaShape() {
    let hero = RecognizedKeyboard(vendorID: 0x372E, productID: 0x103E, product: "HERO 68 HE",
                                  name: "AULA HERO 68 HE", wireless: false)
    #expect(hero.link == .cable && hero.brand == .aula && hero.source == .aula && !hero.wireless)
    let dongle = RecognizedKeyboard(vendorID: 0x0C45, productID: 0xFEFE, product: nil,
                                    name: "Teclado AULA (0C45:FEFE)", wireless: true)
    #expect(dongle.link == .receiver && dongle.wireless)
}
