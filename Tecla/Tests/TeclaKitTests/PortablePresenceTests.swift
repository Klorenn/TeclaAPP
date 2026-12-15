import Foundation
import Testing
@testable import TeclaKit

// `HidapiRecognizedKeyboardsFeed` (the recognised keyboards on Linux and Windows), `ErrorText.displayPath`
// per system and `ConnectionText`: built and tested on every system.

private func entry(_ path: String, _ vid: Int, _ pid: Int, _ page: Int, _ usage: Int, _ product: String) -> HidDeviceEntry {
    HidDeviceEntry(path: path, vendorID: vid, productID: pid, usagePage: page, usage: usage, product: product,
                   interfaceNumber: 0)
}

/// Another brand's keyboard by its catalogued VID:PID, a generic one by its name; the AULA
/// receiver and cable stay with the device monitor; a mouse is not a keyboard.
@Test func hidapiEntriesAreRecognisedAsOnTheMac() {
    let entries = HidDeviceEntry.linuxReceiver() + HidDeviceEntry.linuxCable() + [
        entry("/dev/hidraw7", 0x046D, 0xC336, 0x01, 0x06, "G213 Prodigy Gaming Keyboard"),
        entry("/dev/hidraw8", 0x1234, 0x5678, 0x01, 0x06, "Teclado Genérico"),
        entry("/dev/hidraw9", 0x1234, 0x9999, 0x01, 0x02, "Optical Mouse"),
    ]
    let presences = HidapiRecognizedKeyboardsFeed.presences(in: entries)
    #expect(presences.map(\.keyboard.vendorID) == [0x046D, 0x1234])
    #expect(presences.first?.keyboard.source == .catalog)
    #expect(presences.last?.keyboard.source == .generic && presences.last?.keyboard.link == .usb)
    #expect(presences.allSatisfy { $0.hidpp == nil })
}

/// Windows lists each collection of one interface with its own path: still one keyboard.
@Test func hidapiWindowsCollectionsAreOneInterface() {
    let base = #"\\?\hid#vid_046d&pid_c336&mi_00&col0"#
    let entries = [
        entry(base + #"1#8&2b7d4a6&0&0000#{4d1e55b2-f16f-11cf-88cb-001111000030}"#, 0x046D, 0xC336, 0x01, 0x06, "G213"),
        entry(base + #"2#8&2b7d4a6&0&0001#{4d1e55b2-f16f-11cf-88cb-001111000030}"#, 0x046D, 0xC336, 0x0C, 0x01, "G213"),
    ]
    let interfaces = HidapiRecognizedKeyboardsFeed.interfaces(in: entries)
    #expect(interfaces.count == 1)
    #expect(interfaces.first?.usagePairs.count == 2 && interfaces.first?.primaryUsage == 0x06)
    #expect(HidapiRecognizedKeyboardsFeed.presences(in: entries).count == 1)
}

/// A list at once, then only on a change; never an open, never a battery. The feed asks the
/// backend for every other device (`enumerateOthers`), never for the monitor's list.
@Test func hidapiFeedReportsChangesAndOpensNothing() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxReceiver())
    backend.setOthers([entry("/dev/hidraw7", 0x046D, 0xC336, 0x01, 0x06, "G213")])
    let feed = HidapiRecognizedKeyboardsFeed(backend: backend, interval: .milliseconds(20))
    var iterator = feed.keyboards().makeAsyncIterator()

    let first = try #require(await iterator.next())
    #expect(first.map(\.keyboard.productID) == [0xC336] && first.allSatisfy { $0.battery == nil })
    #expect(backend.otherListings == 1)

    backend.setOthers([])
    let second = try #require(await iterator.next())
    #expect(second.isEmpty)
    #expect(backend.opened.isEmpty)
    #expect(backend.otherListings >= 2)
    #expect(backend.enumerations == 0)
}

/// One full listing per period, whether the monitor's presence snapshot changes or not: it covers
/// only the receiver and the cable, so the feed never reads it.
@Test func hidapiFeedListsOncePerPeriodWhateverThePresence() async throws {
    let backend = FakeHidBackend()
    let feed = HidapiRecognizedKeyboardsFeed(backend: backend, interval: .milliseconds(30))
    let task = Task { for await _ in feed.keyboards() {} }
    defer { task.cancel() }

    try await hidWaitUntil { backend.otherListings >= 3 }
    backend.state.withLock { $0.presence = ["a"] }
    let before = backend.otherListings
    try await hidWaitUntil { backend.otherListings >= before + 3 }
    backend.state.withLock { $0.presence = ["a", "b"] }
    try await hidWaitUntil { backend.otherListings >= before + 6 }
    #expect(backend.presenceCalls == 0 && backend.enumerations == 0 && backend.opened.isEmpty)

    // Never faster than the period: 3 listings take at least two periods.
    let clock = ContinuousClock()
    let start = clock.now
    let from = backend.otherListings
    try await hidWaitUntil { backend.otherListings >= from + 3 }
    #expect(clock.now - start >= .milliseconds(55))
}

/// The bus type: Bluetooth reads as Bluetooth; I2C and SPI (a laptop's own keyboard) are built in
/// and left out, as the Mac leaves out its own; USB and unknown read as USB, as before.
@Test func hidapiBusTypeGivesTheLinkAndBuiltIn() {
    func recognised(_ bus: HidBus) -> RecognizedKeyboard? {
        let entry = HidDeviceEntry(path: "/dev/hidraw4", vendorID: 0x1234, productID: 0x5678, usagePage: 0x01,
                                   usage: 0x06, product: "Keyboard K", interfaceNumber: 0, bus: bus)
        let interfaces = HidapiRecognizedKeyboardsFeed.interfaces(in: [entry])
        #expect(interfaces.first?.builtIn == (bus == .i2c || bus == .spi))
        return HidapiRecognizedKeyboardsFeed.presences(in: [entry]).first?.keyboard
    }
    #expect(recognised(.bluetooth)?.link == .bluetooth)
    #expect(recognised(.usb)?.link == .usb)
    #expect(recognised(.unknown)?.link == .usb)
    #expect(recognised(.i2c) == nil)
    #expect(recognised(.spi) == nil)
    #expect(HidDeviceEntry(path: "p", vendorID: 1, productID: 2, usagePage: 1, usage: 6, product: "",
                           interfaceNumber: 0).bus == .unknown)
}

@Test func displayPathPerSystem() {
    let mac = ErrorText.displayPath("/Users/ana/Library/Application Support/Tecla/Backups", home: "/Users/ana",
                                    platform: .macOS)
    #expect(mac == "~/Library/Application Support/Tecla/Backups")
    #expect(ErrorText.displayPath("/home/ana/.local/share/Tecla", home: "/home/ana", platform: .linux)
        == "~/.local/share/Tecla")
    #expect(ErrorText.displayPath("/srv/Tecla", home: "/home/ana", platform: .linux) == "/srv/Tecla")
    #expect(ErrorText.displayPath("C:/Users/ana/AppData/Roaming/Tecla/Backups", home: "C:/Users/ana",
                                  platform: .windows) == #"C:\Users\ana\AppData\Roaming\Tecla\Backups"#)
    #expect(ErrorText.displayPath("/C:/Users/ana/AppData/Roaming/Tecla", home: "/C:/Users/ana", platform: .windows)
        == #"C:\Users\ana\AppData\Roaming\Tecla"#)
}

@Test func connectionTextNamesTheLink() {
    Localization.withLanguage(.es) {
        #expect(ConnectionText.title(.noReceiver) == "Sin receptor")
        #expect(ConnectionText.detail(.noReceiver) == "Conecta el receptor 2.4G del teclado")
        #expect(ConnectionText.title(.cable(nil)) == "Conectado por cable")
        #expect(ConnectionText.detail(.cable(nil)) == "Cable USB · identificando el teclado…")
        #expect(ConnectionText.detail(.connecting) == "Receptor 2.4G")
    }
}
