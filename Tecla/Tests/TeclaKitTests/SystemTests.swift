import Foundation
import Testing
@testable import TeclaKit

private func normalized(_ bytes: [UInt8]) -> [UInt8]? {
    bytes.withUnsafeBufferPointer { InputReport.normalized($0) }
}

@Test func inputReportsBecomeTwentyBytesWithReportID() {
    let full = frame([0x13, 0x0A, 0x01, 0x00, 0x03, 0x00, 0x57, 0x00], sum: 0x78)
    #expect(normalized(full) == full)
    #expect(normalized(Array(full.dropFirst())) == full)          // 19 bytes: 0x13 put in front
    var keystroke = full
    keystroke[0] = 0x04
    #expect(normalized(keystroke) == nil)                         // 20 bytes not starting with 0x13
    #expect(normalized([]) == nil)
    #expect(normalized(Array(full.dropFirst(2))) == nil)          // 18
    #expect(normalized(full + [0]) == nil)                        // 21
    #expect(normalized([UInt8](repeating: 0x13, count: 64)) == nil)
}

#if canImport(IOKit)
@Test func matchingDictionaries() {
    #expect(DeviceMatching.dictionaries == [
        ["VendorID": 0x3554, "ProductID": 0xFA09, "DeviceUsagePage": 0xFF02, "DeviceUsage": 0x02],
        ["VendorID": 0x3554, "ProductID": 0xFA09, "DeviceUsagePage": 0xFF00, "DeviceUsage": 0x01],
        ["VendorID": 0x258A, "ProductID": 0x010C, "DeviceUsagePage": 0xFF00],
    ])
}
#endif

@Test func classifiesInterfaces() {
    // Receiver interface 1: vendor collection next to keyboard, consumer, system and mouse.
    let receiver = DeviceMatching.classify(vendorID: 0x3554, productID: 0xFA09, usagePairs: [
        (0x01, 0x06), (0x0C, 0x01), (0x01, 0x80), (0x01, 0x02), (0xFF02, 0x02), (0xFF04, 0x01)])
    #expect(receiver?.kind == .receiver && receiver?.usagePage == 0xFF02 && receiver?.usage == 0x02)
    let alternative = DeviceMatching.classify(vendorID: 0x3554, productID: 0xFA09, usagePairs: [(0xFF00, 0x01)])
    #expect(alternative?.kind == .receiver && alternative?.usagePage == 0xFF00 && alternative?.usage == 0x01)
    // Both pairs on one interface: 0xFF02 wins.
    let both = DeviceMatching.classify(vendorID: 0x3554, productID: 0xFA09, usagePairs: [(0xFF00, 0x01), (0xFF02, 0x02)])
    #expect(both?.usagePage == 0xFF02)
    // Cable as seen in ioreg: 0xFF00 is not the primary usage.
    let cable = DeviceMatching.classify(vendorID: 0x258A, productID: 0x010C, usagePairs: [
        (0x01, 0x80), (0x0C, 0x01), (0xFF00, 0x01), (0x01, 0x06), (0x01, 0x02), (0x01, 0x01)])
    #expect(cable?.kind == .cable && cable?.usagePage == 0xFF00 && cable?.usage == 0x01)

    #expect(DeviceMatching.classify(vendorID: 0x3554, productID: 0xFA09, usagePairs: [(0x01, 0x06)]) == nil)
    #expect(DeviceMatching.classify(vendorID: 0x3554, productID: 0xFA09, usagePairs: [(0xFF02, 0x01)]) == nil)
    #expect(DeviceMatching.classify(vendorID: 0x3554, productID: 0xFA09, usagePairs: [(0xFF04, 0x02)]) == nil)
    #expect(DeviceMatching.classify(vendorID: 0x3554, productID: 0xF517, usagePairs: [(0xFF02, 0x02)]) == nil)
    #expect(DeviceMatching.classify(vendorID: 0x04D9, productID: 0xFC7A, usagePairs: [(0xFF00, 0x01)]) == nil)
    #expect(DeviceMatching.classify(vendorID: 0x258A, productID: 0x010C, usagePairs: [(0x01, 0x06)]) == nil)
}

@Test func deviceListLine() {
    let receiver = DeviceInfo(kind: .receiver, vendorID: 0x3554, productID: 0xFA09, usagePage: 0xFF02, usage: 0x02,
                              product: "2.4G Wireless Receiver", registryID: 42)
    #expect(receiver.description == "receiver 3554:FA09 page FF02 usage 02 \"2.4G Wireless Receiver\"")
    let cable = DeviceInfo(kind: .cable, vendorID: 0x258A, productID: 0x010C, usagePage: 0xFF00, usage: 0x01,
                           product: "Gaming Keyboard", registryID: 7)
    #expect(cable.description == "cable 258A:010C page FF00 usage 01 \"Gaming Keyboard\"")
}

@Test func ioKitErrorHex() {
    #expect(IOKitError.notPermitted.code == Int32(bitPattern: 0xE00002E2))
    #expect(IOKitError.notPermitted.hex == "0xE00002E2")
    #expect(IOKitError(code: 5).hex == "0x00000005")
}

@Test func spanishErrorTexts() {
    #expect(ErrorText.message(for: SessionError.noResponse)
            == "El teclado no responde: puede estar dormido o apagado. Pulsa una tecla y vuelve a intentarlo.")
    #expect(ErrorText.message(for: SessionError.deviceError) == "El teclado contestó con un error.")
    #expect(ErrorText.message(for: SessionError.disconnected) == "El receptor se ha desconectado.")
    #expect(ErrorText.message(for: SessionError.userTyping)
            == "No se envió nada porque se estaba usando el teclado. Vuelve a intentarlo sin tocarlo.")
    #expect(ErrorText.message(for: SessionError.blocked(.malformedFrame))
            == "Bloqueado por seguridad: la trama no tiene 20 bytes con 0x13 delante y la suma correcta.")
    #expect(ErrorText.message(for: SessionError.blocked(.commandNotAllowed(command: 0x06, channel: .receiver)))
            == "Bloqueado por seguridad: el comando 0x06 no está permitido por el receptor.")
    #expect(ErrorText.message(for: SafetyError.commandNotAllowed(command: 0x88, channel: .cable))
            == "Bloqueado por seguridad: el comando 0x88 no está permitido por el cable.")
    #expect(ErrorText.message(for: SessionError.blocked(.frameShapeNotAllowed(command: 0x41)))
            == "Bloqueado por seguridad: la trama del comando 0x41 no tiene la forma permitida.")
    #expect(ErrorText.message(for: IOKitError.notPermitted, platform: .macOS)
            == "Falta permiso de Monitorización de entrada: Ajustes del Sistema › Privacidad y seguridad › Monitorización de entrada.")
    #expect(ErrorText.message(for: IOKitError(code: Int32(bitPattern: 0xE00002D9)), platform: .macOS)
            == "Error de IOKit 0xE00002D9 al hablar con el receptor.")
    #expect(ErrorText.message(for: CancellationError()) == "Operación cancelada.")
}

@Test func spanishReceiverSaveErrorTexts() {
    let backup = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Tecla/Backups/2026-12-12_180000-f99Pro-receptor")
    let path = shownPath("~/Library/Application Support/Tecla/Backups/2026-12-12_180000-f99Pro-receptor", of: backup)
    let tail = " No se ha reintentado ni restaurado nada. La copia de lo que tenía antes está en «\(path)»."
    // Nothing is ever sent again over the radio, so «no se ha reintentado» is always true; the
    // echoes do not change the text (they go to the diagnostics).
    let echoes = [ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 0, deviceError: true)]
    #expect(ErrorText.message(for: ReceiverSaveError.writeNotConfirmed(backup: backup, reason: .mismatch, reread: nil, echoes: echoes))
            == "No confirmado: al volver a leerlo, el teclado no tiene exactamente lo que se envió por radio." + tail)
    #expect(ErrorText.message(for: ReceiverSaveError.writeNotConfirmed(backup: backup, reason: .interrupted, reread: nil, echoes: []))
            == "No confirmado: el guardado por radio se interrumpió y no se pudo comprobar." + tail)
    #expect(ErrorText.message(for: ReceiverSaveError.notIdentified)
            == "Todavía no se ha identificado el teclado por el receptor. No se ha escrito nada.")
    #expect(ErrorText.message(for: ReceiverSaveError.modelNotSupported)
            == "Este modelo no admite guardar la iluminación por el receptor. No se ha escrito nada.")
    #expect(ErrorText.message(for: ReceiverSaveError.effectNotAllowed(6))
            == "El efecto 6 no está en la lista del F99 Pro. No se ha escrito nada.")
    #expect(ErrorText.message(for: ReceiverSaveError.settingsOutOfRange)
            == "El brillo va de 0 a 9 y la velocidad de 0 a 4. No se ha escrito nada.")
    #expect(ErrorText.message(for: ReceiverSaveError.badBlock)
            == "El bloque de iluminación leído por el receptor no tiene la forma esperada. No se ha escrito nada.")
    #expect(ErrorText.message(for: ReceiverSaveError.badPalette)
            == "La paleta de colores leída por el receptor está vacía o no tiene la forma esperada. No se ha escrito nada.")
    #expect(ErrorText.message(for: ReceiverSaveError.notSavedWhileTyping)
            == "No se guardó nada porque se estaba usando el teclado. Vuelve a intentarlo sin tocarlo.")
    #expect(ErrorText.message(for: ReceiverSaveError.badPerKey)
            == "Los colores por tecla leídos por el receptor no tienen la forma esperada. No se ha escrito nada.")
}

@Test func spanishCableErrorTexts() {
    #expect(ErrorText.message(for: CableError.noResponse) == "El teclado no contestó por el cable en 3 s.")
    #expect(ErrorText.message(for: CableError.unexpectedReply(command: 0x84))
            == "El teclado contestó por el cable algo inesperado al comando 0x84.")
    #expect(ErrorText.message(for: CableError.userTyping)
            == "No se envió nada porque se estaba usando el teclado. Vuelve a intentarlo sin tocarlo.")
    #expect(ErrorText.message(for: CableError.disconnected) == "El cable se ha desconectado.")
    #expect(ErrorText.message(for: CableError.transport(code: Int32(bitPattern: 0xE00002D9)), includesPointer: false, platform: .macOS)
            == "Error de IOKit 0xE00002D9 al hablar con el teclado por el cable.")
    #expect(ErrorText.message(for: CableError.blocked(.cableCommandNotAllowed(command: 0x11)))
            == "Bloqueado por seguridad: el comando 0x11 no está permitido por el cable.")
    #expect(ErrorText.message(for: CableError.blocked(.malformedFrame))
            == "Bloqueado por seguridad: la trama por cable no tiene 520 bytes con 0x06 delante.")
    #expect(ErrorText.message(for: CableSafetyError.frameShapeNotAllowed(command: 0x0A))
            == "Bloqueado por seguridad: la trama del comando 0x0A no tiene la forma permitida.")
    #expect(ErrorText.message(for: CableSafetyError.modelNotAllowed(command: 0x04))
            == "Bloqueado por seguridad: el comando 0x04 solo se permite con un modelo de la lista identificado por cable.")
    let backup = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Tecla/Backups/2026-12-12_180000-f99Pro-cable")
    #expect(ErrorText.message(for: CableError.writeNotConfirmed(backup: backup, mismatch: true))
            == "Al volver a leerlo, el teclado no tiene exactamente lo que se envió. No se ha reintentado. La copia de lo que tenía antes está en «\(shownPath("~/Library/Application Support/Tecla/Backups/2026-12-12_180000-f99Pro-cable", of: backup))».")
    let other = URL(fileURLWithPath: "/tmp/copia")
    #expect(ErrorText.message(for: CableError.writeNotConfirmed(backup: other, mismatch: false))
            == "El guardado se interrumpió y no se pudo comprobar. No se ha reintentado. La copia de lo que tenía antes está en «\(shownPath("/tmp/copia", of: other))».")
    #expect(ErrorText.message(for: CableError.badBlock)
            == "El bloque de iluminación leído no tiene la forma esperada. No se ha escrito nada.")
    #expect(ErrorText.message(for: CableError.notSavedWhileTyping)
            == "No se guardó nada porque se estaba usando el teclado. Vuelve a intentarlo sin tocarlo.")
    #expect(ErrorText.message(for: CableError.badPalette)
            == "La paleta de colores leída está vacía o no tiene la forma esperada. No se ha escrito nada.")
    #expect(ErrorText.message(for: CableError.settingsOutOfRange)
            == "El brillo va de 0 a 9 y la velocidad de 0 a 4. No se ha escrito nada.")
}

/// Only the cable's 0xFF00 usage 1 interface may be opened; the receiver never counts as one.
@Test func onlyTheCableControlInterfaceIsOpened() {
    func info(_ kind: ConnectionKind, _ vid: Int, _ pid: Int, _ page: Int, _ usage: Int) -> DeviceInfo {
        DeviceInfo(kind: kind, vendorID: vid, productID: pid, usagePage: page, usage: usage, product: "", registryID: 1)
    }
    #expect(DeviceMatching.isCableControl(info(.cable, 0x258A, 0x010C, 0xFF00, 0x01)))
    #expect(!DeviceMatching.isCableControl(info(.cable, 0x258A, 0x010C, 0xFF00, 0x02)))
    #expect(!DeviceMatching.isCableControl(info(.cable, 0x258A, 0x010C, 0xFF01, 0x01)))
    #expect(!DeviceMatching.isCableControl(info(.cable, 0x258A, 0x010D, 0xFF00, 0x01)))
    #expect(!DeviceMatching.isCableControl(info(.receiver, 0x3554, 0xFA09, 0xFF00, 0x01)))
    #expect(!DeviceMatching.isCableControl(info(.receiver, 0x258A, 0x010C, 0xFF00, 0x01)))
}

#if canImport(CoreGraphics)
/// Caps Lock's key state is the lock itself: it must never count as a key held.
@Test func capsLockIsNotAKeyHeld() {
    #expect(SystemKeyIdle.ignoredKeyCodes.contains(0x39))
    let capsOn = SystemKeyIdle(keyState: { $0 == 0x39 }, secondsSinceLastKeyEvent: { 0.1 })
    #expect(!capsOn.anyKeyDown())
}

/// A key held with a key event in the last 30 s is a key held.
@Test func freshHeldKeyIsBusy() {
    for seconds in [0.0, 1, 29.9, 30] {
        let idle = SystemKeyIdle(keyState: { $0 == 0x00 }, secondsSinceLastKeyEvent: { seconds })
        #expect(idle.anyKeyDown(), "\(seconds) s")
        #expect(idle.secondsSinceLastKeyEvent() == seconds)
    }
    #expect(!SystemKeyIdle(keyState: { _ in false }, secondsSinceLastKeyEvent: { 0 }).anyKeyDown())
}

/// A key state held with no key event for more than 30 s is stale (a key-up lost across sleep
/// or a re-plug, a Sticky Keys latch, a virtual key, a key held at launch): it does not count,
/// so sends are not blocked for ever.
@Test func staleHeldKeyIsIdle() {
    for seconds in [30.01, 31, 600, 86_400] {
        let idle = SystemKeyIdle(keyState: { $0 == 0x38 || $0 == 0x7F }, secondsSinceLastKeyEvent: { seconds })
        #expect(!idle.anyKeyDown(), "\(seconds) s")
    }
    #expect(SystemKeyIdle.staleAfter == 30)
}
#endif

/// «Eco del teclado» for the diagnostics and `estado.txt`: per block written, how many of the
/// chunks sent came back, and whether the keyboard answered any with an error.
@Test func receiverEchoSummary() {
    let led = ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 10, deviceError: false)
    #expect(ReceiverBlockEcho.summary([led]) == "10 de 10 trozos de 0x04")
    #expect(ReceiverBlockEcho.summary([led, ReceiverBlockEcho(command: 0x09, sent: 37, echoed: 37, deviceError: false)])
            == "10 de 10 trozos de 0x04 · 37 de 37 trozos de 0x09")
    #expect(ReceiverBlockEcho.summary([ReceiverBlockEcho(command: 0x04, sent: 10, echoed: 0, deviceError: false),
                                       ReceiverBlockEcho(command: 0x02, sent: 30, echoed: 29, deviceError: true)])
            == "0 de 10 trozos de 0x04 · 29 de 30 trozos de 0x02 (el teclado contestó con un error)")
    #expect(ReceiverBlockEcho.summary([]) == nil)  // nothing was written
    Localization.withLanguage(.en) {
        #expect(ReceiverBlockEcho.summary([led]) == "10 of 10 pieces of 0x04")
    }
}
