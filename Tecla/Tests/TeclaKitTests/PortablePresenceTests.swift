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

/// A list at once, then only on a change; never an open, never a battery.
@Test func hidapiFeedReportsChangesAndOpensNothing() async throws {
    let backend = FakeHidBackend()
    backend.set([entry("/dev/hidraw7", 0x046D, 0xC336, 0x01, 0x06, "G213")])
    let feed = HidapiRecognizedKeyboardsFeed(backend: backend, interval: .milliseconds(20))
    var iterator = feed.keyboards().makeAsyncIterator()

    let first = try #require(await iterator.next())
    #expect(first.map(\.keyboard.productID) == [0xC336] && first.allSatisfy { $0.battery == nil })

    backend.set([])
    let second = try #require(await iterator.next())
    #expect(second.isEmpty)
    #expect(backend.opened.isEmpty)
    #expect(backend.enumerations >= 2)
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
