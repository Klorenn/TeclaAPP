import Testing
@testable import TeclaKit

private let hero = RecognizedKeyboard(vendorID: 0x258A, productID: 0x010C, product: nil, name: "AULA HERO 68 HE", wireless: false)

/// T9b: a cable plugged in after the receiver failed to open shows the cable, whatever the
/// receiver's failure; the receiver wins only while it reaches the keyboard.
@Test func cableShowsAfterAFailedReceiverOpen() {
    for receiver in [KeyboardState.noPermission, .noReceiver, .keyboardAsleep, .connecting] {
        #expect(KeyboardState.combined(receiver: receiver, receiverSeen: true, cablePlugged: true, cableOpen: true,
                                       cablePermissionDenied: false, cableModel: .f99Pro, recognized: nil)
                == .cable(.f99Pro))
        #expect(KeyboardState.combined(receiver: receiver, receiverSeen: true, cablePlugged: true, cableOpen: true,
                                       cablePermissionDenied: false, cableModel: nil, recognized: hero)
                == .cable(nil))
    }
    #expect(KeyboardState.combined(receiver: .connected(.f99Pro), receiverSeen: true, cablePlugged: true, cableOpen: true,
                                   cablePermissionDenied: false, cableModel: .f75, recognized: nil)
            == .connected(.f99Pro))
    let unknown = KeyboardState.unknownModel(ModelCode(bytes: [3, 0, 0, 0, 9, 9]))
    #expect(KeyboardState.combined(receiver: unknown, receiverSeen: true, cablePlugged: true, cableOpen: true,
                                   cablePermissionDenied: false, cableModel: .f75, recognized: nil) == unknown)
    // The cable itself could not be opened for lack of permission.
    #expect(KeyboardState.combined(receiver: .noReceiver, receiverSeen: false, cablePlugged: true, cableOpen: false,
                                   cablePermissionDenied: true, cableModel: nil, recognized: nil) == .noPermission)
}

/// Without a cable: the receiver's state, or a recognised keyboard while there is no receiver
/// (or no permission and no receiver seen).
@Test func recognisedOnlyWithoutReceiverOrCable() {
    #expect(KeyboardState.combined(receiver: .noReceiver, receiverSeen: false, cablePlugged: false, cableOpen: false,
                                   cablePermissionDenied: false, cableModel: nil, recognized: hero)
            == .recognized(hero))
    #expect(KeyboardState.combined(receiver: .noPermission, receiverSeen: false, cablePlugged: false, cableOpen: false,
                                   cablePermissionDenied: false, cableModel: nil, recognized: hero)
            == .recognized(hero))
    #expect(KeyboardState.combined(receiver: .noPermission, receiverSeen: true, cablePlugged: false, cableOpen: false,
                                   cablePermissionDenied: false, cableModel: nil, recognized: hero) == .noPermission)
    #expect(KeyboardState.combined(receiver: .keyboardAsleep, receiverSeen: true, cablePlugged: false, cableOpen: false,
                                   cablePermissionDenied: false, cableModel: nil, recognized: hero) == .keyboardAsleep)
    #expect(KeyboardState.combined(receiver: .noReceiver, receiverSeen: false, cablePlugged: false, cableOpen: false,
                                   cablePermissionDenied: false, cableModel: nil, recognized: nil) == .noReceiver)
}

/// T9a: a message left by a failed battery read goes with the next good reading; other
/// messages stay until replaced.
@Test func batteryMessageClearsWithTheNextReading() {
    var message = LinkMessage()
    message.set("El teclado devolvió un error", fromBattery: true)
    #expect(message.text == "El teclado devolvió un error")
    message.batteryRead()
    #expect(message.text == nil)
    message.set("No se pudo hacer la copia")
    message.batteryRead()
    #expect(message.text == "No se pudo hacer la copia")
    // A later message that is not the battery's is not cleared by it.
    message.set("x", fromBattery: true)
    message.set("y")
    message.batteryRead()
    #expect(message.text == "y")
    message.set(nil)
    #expect(message.text == nil)
}

/// Another brand's keyboard shows like an AULA one Tecla only recognises: while there is no
/// receiver or cable. An AULA keyboard on the receiver or the cable stays first.
@Test func otherBrandShowsOnlyWithoutAnAulaLink() {
    let g915 = RecognizedKeyboard(vendorID: 0x046D, productID: 0xC33E, product: "G915", name: "Logitech G915",
                                  link: .bluetooth, brand: .logitech, source: .catalog)
    #expect(KeyboardState.combined(receiver: .noReceiver, receiverSeen: false, cablePlugged: false, cableOpen: false,
                                   cablePermissionDenied: false, cableModel: nil, recognized: g915) == .recognized(g915))
    #expect(KeyboardState.combined(receiver: .connected(.f75), receiverSeen: true, cablePlugged: false, cableOpen: false,
                                   cablePermissionDenied: false, cableModel: nil, recognized: g915) == .connected(.f75))
    #expect(KeyboardState.combined(receiver: .noReceiver, receiverSeen: false, cablePlugged: true, cableOpen: true,
                                   cablePermissionDenied: false, cableModel: .f99Pro, recognized: g915) == .cable(.f99Pro))
}

/// Without permission and before any receiver was seen, only a recognised AULA keyboard takes
/// the header: another brand's keyboard leaves the permission header (and its button) in place.
/// With no receiver at all, any recognised keyboard shows.
@Test func otherBrandNeverHidesTheMissingPermission() {
    let magic = RecognizedKeyboard(vendorID: 0x004C, productID: 0x029C, product: "Magic Keyboard",
                                   name: "Apple Magic Keyboard", link: .bluetooth, brand: .apple, source: .vendor)
    #expect(KeyboardState.combined(receiver: .noPermission, receiverSeen: false, cablePlugged: false, cableOpen: false,
                                   cablePermissionDenied: false, cableModel: nil, recognized: magic) == .noPermission)
    #expect(KeyboardState.combined(receiver: .noPermission, receiverSeen: true, cablePlugged: false, cableOpen: false,
                                   cablePermissionDenied: false, cableModel: nil, recognized: magic) == .noPermission)
    #expect(KeyboardState.combined(receiver: .noReceiver, receiverSeen: false, cablePlugged: false, cableOpen: false,
                                   cablePermissionDenied: false, cableModel: nil, recognized: magic) == .recognized(magic))
    #expect(KeyboardState.combined(receiver: .noReceiver, receiverSeen: true, cablePlugged: false, cableOpen: false,
                                   cablePermissionDenied: false, cableModel: nil, recognized: magic) == .recognized(magic))
    // The AULA keyboard keeps the old rule.
    #expect(KeyboardState.combined(receiver: .noPermission, receiverSeen: false, cablePlugged: false, cableOpen: false,
                                   cablePermissionDenied: false, cableModel: nil, recognized: hero) == .recognized(hero))
}
