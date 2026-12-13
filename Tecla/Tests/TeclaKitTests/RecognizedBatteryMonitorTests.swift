import Foundation
import Synchronization
import Testing
@testable import TeclaKit

/// Hands out the scripted link for each registry ID (none: it cannot be opened), counting opens.
private final class FakeOpener: HIDPPOpening {
    private let links: Mutex<[UInt64: FakeHIDPPLink]>
    private let opened = Mutex<[UInt64]>([])

    init(_ links: [UInt64: FakeHIDPPLink]) {
        self.links = Mutex(links)
    }

    func open(registryID: UInt64) -> (any HIDPPLink)? {
        opened.withLock { $0.append(registryID) }
        return links.withLock { $0[registryID] }
    }

    /// From now on, `registryID` does not open.
    func breakLink(_ registryID: UInt64) {
        _ = links.withLock { $0.removeValue(forKey: registryID) }
    }

    var opens: [UInt64] { opened.withLock { $0 } }
}

/// What the monitor reports, every time.
private final class Reports: Sendable {
    private let lists = Mutex<[[PresentKeyboard]]>([])
    func append(_ list: [PresentKeyboard]) { lists.withLock { $0.append(list) } }
    var last: [PresentKeyboard]? { lists.withLock { $0.last } }
    var count: Int { lists.withLock { $0.count } }
}

private func long(_ head: [UInt8]) -> [UInt8] { head + Array(repeating: 0, count: 20 - head.count) }

private let magic = KeyboardPresence(
    keyboard: RecognizedKeyboard(vendorID: 0x004C, productID: 0x029C, product: "Magic Keyboard",
                                 name: "Apple Magic Keyboard", link: .bluetooth, brand: .apple, source: .vendor),
    registryIDs: [100], hidpp: nil)

private func g915(_ hidppID: UInt64) -> KeyboardPresence {
    KeyboardPresence(
        keyboard: RecognizedKeyboard(vendorID: 0x046D, productID: 0xC545, product: "USB Receiver",
                                     name: "Receptor Logitech LIGHTSPEED", link: .receiver, brand: .logitech,
                                     source: .catalog),
        registryIDs: [hidppID - 1, hidppID], hidpp: HIDPPTarget(registryID: hidppID, deviceIndex: 0x01))
}

/// A LIGHTSPEED keyboard at index 1 with UNIFIED_BATTERY at index 6 and `percent`.
private func lightspeedLink(percent: UInt8) -> FakeHIDPPLink {
    FakeHIDPPLink([
        HIDPPRequest.getFeature(.unifiedBattery, device: 0x01).bytes: [long([0x11, 0x01, 0x00, 0x0E, 0x06])],
        HIDPPRequest.readBattery(.unifiedBattery, index: 0x06, device: 0x01).bytes:
            [long([0x11, 0x01, 0x06, 0x1E, percent, 0x04, 0x00])],
    ])
}

@Test func attachReadsTheRegistryAndHIDPPAtOnce() async {
    let reports = Reports()
    let link = lightspeedLink(percent: 0x40)
    let opener = FakeOpener([11: link])
    let monitor = RecognizedBatteryMonitor(registry: FakeRegistry([100: ["BatteryPercent": 81]]), hidpp: opener,
                                           hidppBattery: true, sink: reports.append)
    await monitor.update([magic, g915(11)])
    let keyboards = await monitor.keyboards
    #expect(keyboards.map(\.battery) == [RecognizedBattery(percent: 81, source: .system),
                                         RecognizedBattery(percent: 64, source: .hidpp)])
    #expect(reports.last == keyboards)
    // Opened for the poll and closed after it.
    #expect(opener.opens == [11] && link.closed)
}

@Test func pollAllReadsAgainWithTheKnownIndex() async {
    let link = lightspeedLink(percent: 0x40)
    let registry = FakeRegistry([100: ["BatteryPercent": 81]])
    let monitor = RecognizedBatteryMonitor(registry: registry, hidpp: FakeOpener([11: link]),
                                           hidppBattery: true, sink: { _ in })
    await monitor.update([magic, g915(11)])
    await monitor.pollAll()
    #expect(link.sent == [HIDPPRequest.getFeature(.unifiedBattery, device: 0x01).bytes,
                          HIDPPRequest.getFeature(.unifiedBattery, device: 0x01).bytes,
                          HIDPPRequest.readBattery(.unifiedBattery, index: 0x06, device: 0x01).bytes,
                          HIDPPRequest.readBattery(.unifiedBattery, index: 0x06, device: 0x01).bytes])
    #expect(registry.reads.filter { $0 == 100 }.count == 2)
}

/// An error stops HID++ for that device; attached again (new registry ID), it is tried anew.
@Test func errorStopsHIDPPUntilTheDeviceIsAttachedAgain() async {
    let failing = FakeHIDPPLink([
        HIDPPRequest.getFeature(.unifiedBattery, device: 0x01).bytes: [[0x10, 0x01, 0x8F, 0x00, 0x0E, 0x09, 0x00]],
    ])
    let opener = FakeOpener([11: failing, 21: lightspeedLink(percent: 0x30)])
    let monitor = RecognizedBatteryMonitor(registry: FakeRegistry([:]), hidpp: opener, hidppBattery: true,
                                           sink: { _ in })
    await monitor.update([g915(11)])
    await monitor.pollAll()
    await monitor.pollAll()
    #expect(failing.sent.count == 1)
    #expect(opener.opens == [11])
    #expect(await monitor.keyboards.first?.battery == nil)
    await monitor.update([])
    await monitor.update([g915(21)])
    #expect(await monitor.keyboards.first?.battery?.percent == 48)
    #expect(opener.opens == [11, 21])
}

/// Without Input Monitoring (or any other reason) the interface does not open: given up
/// quietly, never tried again in this attachment.
@Test func anInterfaceThatDoesNotOpenIsLeftAlone() async {
    let opener = FakeOpener([:])
    let monitor = RecognizedBatteryMonitor(registry: FakeRegistry([:]), hidpp: opener, hidppBattery: true,
                                           sink: { _ in })
    await monitor.update([g915(11)])
    await monitor.pollAll()
    #expect(opener.opens == [11])
    #expect(await monitor.keyboards.map(\.battery) == [nil])
}

@Test func goneKeyboardsAreForgotten() async {
    let reports = Reports()
    let monitor = RecognizedBatteryMonitor(registry: FakeRegistry([100: ["BatteryPercent": 81]]),
                                           hidpp: FakeOpener([:]), sink: reports.append)
    await monitor.update([magic])
    await monitor.update([])
    #expect(await monitor.keyboards.isEmpty)
    #expect(reports.last == [])
}

/// No battery anywhere: the keyboard is listed with none (never «0 %»).
@Test func noBatteryIsNoBattery() async {
    let monitor = RecognizedBatteryMonitor(registry: FakeRegistry([100: ["BatteryPercent": 0]]),
                                           hidpp: FakeOpener([:]), sink: { _ in })
    await monitor.update([magic])
    #expect(await monitor.keyboards == [PresentKeyboard(keyboard: magic.keyboard, battery: nil)])
}

/// Off (the default): no interface is ever opened, on attach or at any poll; the system
/// battery still shows.
@Test func hidppOffNeverOpensAnything() async {
    let opener = FakeOpener([11: lightspeedLink(percent: 0x40)])
    let monitor = RecognizedBatteryMonitor(registry: FakeRegistry([100: ["BatteryPercent": 81]]), hidpp: opener,
                                           sink: { _ in })
    await monitor.update([magic, g915(11)])
    await monitor.pollAll()
    await monitor.pollAll()
    await monitor.update([g915(21)])
    await monitor.pollAll()
    #expect(opener.opens.isEmpty)
    #expect(await monitor.keyboards.map(\.battery) == [nil])
    let explicit = RecognizedBatteryMonitor(registry: FakeRegistry([100: ["BatteryPercent": 81]]), hidpp: opener,
                                            hidppBattery: false, sink: { _ in })
    await explicit.update([magic, g915(11)])
    await explicit.pollAll()
    #expect(opener.opens.isEmpty)
    #expect(await explicit.keyboards.map(\.battery) == [RecognizedBattery(percent: 81, source: .system), nil])
}

/// A later poll whose open fails gives up and takes the old reading off the screen at once.
@Test func aLaterFailedOpenClearsTheBattery() async {
    let reports = Reports()
    let opener = FakeOpener([11: lightspeedLink(percent: 0x40)])
    let monitor = RecognizedBatteryMonitor(registry: FakeRegistry([:]), hidpp: opener, hidppBattery: true,
                                           sink: reports.append)
    await monitor.update([g915(11)])
    #expect(await monitor.keyboards.first?.battery?.percent == 64)
    opener.breakLink(11)
    let before = reports.count
    await monitor.pollAll()
    #expect(await monitor.keyboards.first?.battery == nil)
    #expect(reports.count > before)
    #expect(reports.last?.first?.battery == nil)
    // Given up: not opened again.
    await monitor.pollAll()
    #expect(opener.opens == [11, 11])
}
