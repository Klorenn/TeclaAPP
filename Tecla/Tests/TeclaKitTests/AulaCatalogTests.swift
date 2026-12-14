import Foundation
import Testing
@testable import TeclaKit

/// `docs/aula-dispositivos.json`, found from this file: Tecla/Tests/TeclaKitTests/ → repo root.
private let catalogJSON = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("docs/aula-dispositivos.json")

private func hex<T: FixedWidthInteger>(_ value: Any?) -> T? {
    guard let text = value as? String, text.hasPrefix("0x") else { return nil }
    return T(text.dropFirst(2), radix: 16)
}

/// The generated catalog holds every `deviceType 1` entry of the JSON, in order, and nothing else.
@Test func generatedCatalogMatchesTheJSON() throws {
    let data = try Data(contentsOf: catalogJSON)
    let entries = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    #expect(entries.count == 177)
    let keyboards = entries.filter { $0["deviceType"] as? Int == 1 }
    #expect(keyboards.count == 110)
    #expect(AulaCatalog.keyboards.count == keyboards.count)
    for (entry, device) in zip(keyboards, AulaCatalog.keyboards) {
        #expect(device.name == entry["name"] as? String)
        #expect(device.vid == hex(entry["vid"]))
        #expect(device.pid == hex(entry["pid"]))
        #expect(device.usagePage == hex(entry["usagePage"]))
        #expect(device.usage == hex(entry["usage"]))
        #expect(device.wireless == (entry["wireless"] as? Int == 1))
        #expect(device.uuid == hex(entry["uuid"]))
        #expect(device.productNames == entry["pName"] as? [String])
        #expect(device.productName == (entry["pName"] as? [String])?.first)
        #expect(device.family == entry["family"] as? String)
        #expect(device.configurable == (entry["family"] as? String == "Bytech mecánico"))
    }
}

@Test func onlyTheBytechMechanicalFamilyIsConfigurable() {
    let configurable = AulaCatalog.keyboards.filter(\.configurable)
    #expect(configurable.count == 12)
    #expect(Set(configurable.map(\.family)) == ["Bytech mecánico"])
    let f99Pro = AulaCatalog.keyboards.first { $0.name == "F99 Pro" && $0.vid == 0x258A }
    #expect(f99Pro?.uuid == 0x030000000158)
    #expect(f99Pro?.pid == 0x010C)
    #expect(f99Pro?.wireless == false)
}

@Test func identifyAUniquePairIsExact() throws {
    // 2E3C:C365 is shared; 1CA5:0407 has a single keyboard entry.
    guard case .exact(let device) = AulaCatalog.identify(vid: 0x1CA5, pid: 0x0407, product: nil) else {
        Issue.record("expected an exact match")
        return
    }
    #expect(device.name == "HERO 68 HE ULTRA")
    #expect(device.usagePage == 0xFFA0)
    #expect(device.usage == 0x01)
    // A single entry needs no product name, and another one does not change the answer.
    #expect(AulaCatalog.identify(vid: 0x1CA5, pid: 0x0407, product: "Otro nombre") == .exact(device))
}

@Test func identifyBreaksTiesByProductName() throws {
    let shared = AulaCatalog.keyboards.filter { $0.vid == 0x372E && $0.pid == 0x103E }
    #expect(shared.count == 14)
    guard case .exact(let hero) = AulaCatalog.identify(vid: 0x372E, pid: 0x103E, product: "HERO 68 HE") else {
        Issue.record("expected an exact match")
        return
    }
    #expect(hero.name == "HERO 68 HE")
    #expect(hero.displayName == "AULA HERO 68 HE")
    // An alternative pName of an entry also counts.
    guard case .exact(let hero108) = AulaCatalog.identify(vid: 0x372E, pid: 0x103E, product: "AULA HERO108 HE") else {
        Issue.record("expected an exact match")
        return
    }
    #expect(hero108.name == "HERO 108")
    // No name, or a name nobody has: every candidate.
    #expect(AulaCatalog.identify(vid: 0x372E, pid: 0x103E, product: nil) == .ambiguous(shared))
    #expect(AulaCatalog.identify(vid: 0x372E, pid: 0x103E, product: "HERO 999") == .ambiguous(shared))
}

@Test func identifyLeavesTheUuidFamilyAmbiguous() {
    // 258A:010C and 3554:FA09: one product name for five models, only the uuid tells them apart.
    guard case .ambiguous(let models) = AulaCatalog.identify(vid: 0x258A, pid: 0x010C, product: "Gaming Keyboard") else {
        Issue.record("expected an ambiguous match")
        return
    }
    #expect(models.map(\.name) == ["F75", "F87", "F87Pro", "F99", "F99 Pro"])
}

@Test func identifyUnknownPair() {
    #expect(AulaCatalog.identify(vid: 0x05AC, pid: 0x0250, product: "Apple Keyboard") == .unknown)
    #expect(AulaCatalog.identify(vid: 0x046D, pid: 0xC52B, product: nil) == .unknown)
    // Mice are not in the catalog of keyboards (320F:22BA is a Vision mouse).
    #expect(AulaCatalog.identify(vid: 0x320F, pid: 0x22BA, product: nil) == .unknown)
}

/// 05AC:024F is Apple's own ID, borrowed by many keyboards: only AULA's product names count.
@Test func identifyAppleBorrowedIDNeedsTheProductName() {
    #expect(AulaCatalog.identify(vid: 0x05AC, pid: 0x024F, product: "Keychron K2") == .unknown)
    #expect(AulaCatalog.identify(vid: 0x05AC, pid: 0x024F, product: nil) == .unknown)
    guard case .exact(let device) = AulaCatalog.identify(vid: 0x05AC, pid: 0x024F, product: "2.4G Dongle") else {
        Issue.record("expected an exact match")
        return
    }
    #expect(device.name == "AULA F75Max")
}

@Test func recognizeNamesKeyboardsTeclaCannotConfigure() {
    #expect(AulaCatalog.recognize(vid: 0x372E, pid: 0x103E, product: "HERO 68 HE")
            == RecognizedKeyboard(vendorID: 0x372E, productID: 0x103E, product: "HERO 68 HE",
                                  name: "AULA HERO 68 HE", wireless: false))
    #expect(AulaCatalog.recognize(vid: 0x372E, pid: 0x103E, product: "Desconocido")?.name
            == "Teclado AULA (372E:103E)")
    // Dongles shared by several wireless models stay wireless when ambiguous.
    #expect(AulaCatalog.recognize(vid: 0x0C45, pid: 0xFEFE, product: nil)
            == RecognizedKeyboard(vendorID: 0x0C45, productID: 0xFEFE, product: nil,
                                  name: "Teclado AULA (0C45:FEFE)", wireless: true))
    // Names that already say AULA are kept.
    #expect(AulaCatalog.recognize(vid: 0x1EA7, pid: 0x4884, product: "AULA-Neos75")?.name == "AULA-Neos75")
    // The F68 is Bytech mechanical, but no Tecla path talks to it.
    #expect(AulaCatalog.recognize(vid: 0x258A, pid: 0x019D, product: "AULA-F68")?.name == "AULA F68")
    // The receiver and the cable belong to `IOKitDeviceMonitor`, and unknown pairs to nobody.
    #expect(AulaCatalog.recognize(vid: 0x3554, pid: 0xFA09, product: "2.4G Wireless Receiver") == nil)
    #expect(AulaCatalog.recognize(vid: 0x258A, pid: 0x010C, product: "Gaming Keyboard") == nil)
    #expect(AulaCatalog.recognize(vid: 0x046D, pid: 0xC52B, product: nil) == nil)
}

@Test func presenceMatchingCoversEveryOtherKeyboardPair() {
    let pairs = AulaCatalog.presencePairs
    #expect(pairs.count == 74)
    #expect(!pairs.contains { $0.vid == 0x3554 && $0.pid == 0xFA09 })
    #expect(!pairs.contains { $0.vid == 0x258A && $0.pid == 0x010C })
    #expect(pairs.contains { $0.vid == 0x372E && $0.pid == 0x103E })
}

@Test func recognizedKeyboardsAreListedOncePerModel() {
    let hero = RecognizedKeyboard(vendorID: 0x372E, productID: 0x103E, product: "HERO 68 HE",
                                  name: "AULA HERO 68 HE", wireless: false)
    let dongle = RecognizedKeyboard(vendorID: 0x0C45, productID: 0xFEFE, product: nil,
                                    name: "Teclado AULA (0C45:FEFE)", wireless: true)
    // A keyboard shows up as several HID interfaces.
    #expect(RecognizedKeyboard.unique([hero, dongle, hero, hero]) == [hero, dongle])
    #expect(RecognizedKeyboard.unique([]) == [])
}

#if canImport(IOKit)
@Test func presenceWatcherMatchesByIDsAndNeverOpens() throws {
    let matching = IOKitPresenceWatcher.matching
    // Keyboard and mouse collections, AULA's 74 pairs and the 113 of `KnownKeyboards`.
    #expect(matching.count == 2 + 74 + 113)
    #expect(Array(matching.prefix(3)) == [["DeviceUsagePage": 0x01, "DeviceUsage": 0x06],
                                          ["DeviceUsagePage": 0x01, "DeviceUsage": 0x02],
                                          ["VendorID": 0x1CA5, "ProductID": 0x0407]])
    #expect(matching.contains(["VendorID": 0x046D, "ProductID": 0xC33E]))
    #expect(!matching.contains { $0["VendorID"] == 0x3554 && $0["ProductID"] == 0xFA09 })
    #expect(!matching.contains { $0["VendorID"] == 0x258A && $0["ProductID"] == 0x010C })
    // Recognition only: the watcher has no call that opens a device or the manager.
    let source = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/TeclaKit/System/IOKitPresenceWatcher.swift")
    let text = try String(contentsOf: source, encoding: .utf8)
    for call in ["IOHIDDeviceOpen(", "IOHIDManagerOpen(", "IOHIDDeviceSetReport(", "IOHIDDeviceGetReport("] {
        #expect(!text.contains(call), "\(call) in IOKitPresenceWatcher")
    }
}
#endif
