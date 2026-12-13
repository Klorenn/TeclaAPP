import Foundation
import Testing
@testable import TeclaKit

private let minute: TimeInterval = 60
private let hour: TimeInterval = 3600
private let day: TimeInterval = 86_400

private let charging88 = BatteryStatus(percent: 88, isCharging: true)
private let discharging88 = BatteryStatus(percent: 88, isCharging: false)
private let full100 = BatteryStatus(percent: 100, isCharging: true, isFull: true)

@Test func durationTiers() {
    // Under 2 h: minutes, in fives.
    #expect(StatusFormatter.duration(40 * minute) == "unos 40 min")
    #expect(StatusFormatter.duration(42 * minute) == "unos 40 min")
    #expect(StatusFormatter.duration(43 * minute) == "unos 45 min")
    #expect(StatusFormatter.duration(1 * minute) == "unos 5 min")
    #expect(StatusFormatter.duration(0) == "unos 5 min")
    #expect(StatusFormatter.duration(115 * minute) == "unos 115 min")
    // Under 48 h: hours.
    #expect(StatusFormatter.duration(118 * minute) == "unas 2 h")
    #expect(StatusFormatter.duration(5 * hour) == "unas 5 h")
    #expect(StatusFormatter.duration(5 * hour + 20 * minute) == "unas 5 h")
    #expect(StatusFormatter.duration(47 * hour) == "unas 47 h")
    // From there: days.
    #expect(StatusFormatter.duration(47 * hour + 40 * minute) == "unos 2 días")
    #expect(StatusFormatter.duration(48 * hour) == "unos 2 días")
    #expect(StatusFormatter.duration(3 * day) == "unos 3 días")
    #expect(StatusFormatter.duration(14 * day) == "unos 14 días")
    // Over 30 days the estimate means little: no number.
    #expect(StatusFormatter.duration(30 * day) == "unos 30 días")
    #expect(StatusFormatter.duration(30 * day + 1) == "más de 30 días")
    #expect(StatusFormatter.duration(90 * day) == "más de 30 días")
    #expect(StatusFormatter.duration(90 * day, spoken: true) == "más de 30 días")
    #expect(StatusFormatter.batteryText(discharging88, estimate: .timeLeft(45 * day)) == "88 % · quedan más de 30 días")
}

@Test func spokenDurationSpellsTheUnitsOut() {
    #expect(StatusFormatter.duration(40 * minute, spoken: true) == "unos 40 minutos")
    #expect(StatusFormatter.duration(5 * hour, spoken: true) == "unas 5 horas")
    #expect(StatusFormatter.duration(3 * day, spoken: true) == "unos 3 días")
}

/// The four texts of `estado.txt` (and `—` with no reading yet).
@Test func batteryTexts() {
    #expect(StatusFormatter.batteryText(charging88, estimate: .timeToFull(40 * minute))
            == "88 % · cargando · lleno en unos 40 min")
    #expect(StatusFormatter.batteryText(full100, estimate: .full) == "100 % · cargado")
    #expect(StatusFormatter.batteryText(discharging88, estimate: .timeLeft(3 * day)) == "88 % · quedan unos 3 días")
    #expect(StatusFormatter.batteryText(discharging88, estimate: nil) == "88 % · calculando cuánto queda…")
    #expect(StatusFormatter.batteryText(charging88, estimate: nil) == "88 % · cargando · calculando cuánto falta…")
    let plugged = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(StatusFormatter.batteryText(charging88, estimate: .chargingNoProgress(since: plugged),
                                        now: plugged.addingTimeInterval(70 * minute))
            == "88 % · cargando desde hace 1 h 10 min; el teclado no actualiza el % hasta volver a enchufar el cable")
    // «Calculando» only once there is a reading.
    #expect(StatusFormatter.batteryText(nil, estimate: nil) == "—")
    #expect(StatusFormatter.batteryText(nil, estimate: .timeLeft(3 * day)) == "—")
    // Full without the estimate saying so: the reading's own flag, or 100 % while charging.
    #expect(StatusFormatter.batteryText(full100, estimate: nil) == "100 % · cargado")
    #expect(StatusFormatter.batteryText(BatteryStatus(percent: 100, isCharging: true), estimate: nil) == "100 % · cargado")
    // An estimate of the other direction is never shown.
    #expect(StatusFormatter.batteryText(discharging88, estimate: .timeToFull(40 * minute))
            == "88 % · calculando cuánto queda…")
}

/// The line under the percentage, in the settings header and in the menu.
@Test func batteryLines() {
    #expect(StatusFormatter.batteryLine(charging88, estimate: .timeToFull(40 * minute)) == "Cargando · lleno en unos 40 min")
    #expect(StatusFormatter.batteryLine(charging88, estimate: nil) == "Cargando · calculando cuánto falta…")
    let plugged = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(StatusFormatter.batteryLine(charging88, estimate: .chargingNoProgress(since: plugged),
                                        now: plugged.addingTimeInterval(70 * minute))
            == "Cargando desde hace 1 h 10 min · para ver el % real, desenchufa y vuelve a enchufar el cable")
    #expect(StatusFormatter.batteryLine(full100, estimate: .full) == "Cargado")
    #expect(StatusFormatter.batteryLine(discharging88, estimate: .timeLeft(3 * day)) == "Quedan unos 3 días")
    #expect(StatusFormatter.batteryLine(discharging88, estimate: nil) == "Calculando cuánto queda…")
    #expect(StatusFormatter.batteryLine(nil, estimate: nil) == nil)
}

@Test func batteryAccessibilityLabels() {
    #expect(StatusFormatter.batteryAccessibilityLabel(charging88, estimate: .timeToFull(40 * minute))
            == "Batería 88 %, cargando, lleno en unos 40 minutos")
    let plugged = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(StatusFormatter.batteryAccessibilityLabel(charging88, estimate: .chargingNoProgress(since: plugged),
                                                      now: plugged.addingTimeInterval(9 * minute))
            == "Batería 88 %, cargando desde hace 9 min; el teclado no actualiza el % hasta volver a enchufar el cable")
    #expect(StatusFormatter.batteryAccessibilityLabel(charging88, estimate: .chargingUntil(plugged.addingTimeInterval(25 * minute)),
                                                      now: plugged)
            == "Batería 88 %, cargando, lleno en unos 25 min, aproximadamente")
    #expect(StatusFormatter.batteryAccessibilityLabel(charging88, estimate: .chargingUntil(plugged), now: plugged)
            == "Batería 88 %, cargando, ya debería estar lleno")
    #expect(StatusFormatter.batteryAccessibilityLabel(charging88, estimate: nil) == "Batería 88 %, cargando")
    #expect(StatusFormatter.batteryAccessibilityLabel(full100, estimate: .full) == "Batería 100 %, cargada")
    #expect(StatusFormatter.batteryAccessibilityLabel(discharging88, estimate: .timeLeft(3 * day))
            == "Batería 88 %, quedan unos 3 días")
    #expect(StatusFormatter.batteryAccessibilityLabel(discharging88, estimate: nil) == "Batería 88 %")
}

@Test func menuTitleLeavesTheBoltToTheIcon() {
    #expect(StatusFormatter.menuTitle(nil) == "—")
    #expect(StatusFormatter.menuTitle(charging88) == "88 %")
    #expect(StatusFormatter.menuTitle(discharging88) == "88 %")
}

@Test func recognizedKeyboardDetail() {
    let hero = RecognizedKeyboard(vendorID: 0x372E, productID: 0x103E, product: nil, name: "AULA HERO 68 HE",
                                  wireless: false)
    #expect(StatusFormatter.detail(.recognized(hero), battery: nil)
            == "AULA HERO 68 HE · reconocido · Tecla aún no puede configurarlo")
    let dongle = RecognizedKeyboard(vendorID: 0x0C45, productID: 0xFEFE, product: nil,
                                    name: "Teclado AULA (0C45:FEFE)", wireless: true)
    #expect(StatusFormatter.detail(.recognized(dongle), battery: nil)
            == "Teclado AULA (0C45:FEFE) · reconocido · Tecla aún no puede configurarlo")
}

/// Another brand: its name and how it is connected.
@Test func otherBrandDetail() {
    let g915 = RecognizedKeyboard(vendorID: 0x046D, productID: 0xC33E, product: "G915", name: "Logitech G915",
                                  link: .bluetooth, brand: .logitech, source: .catalog)
    #expect(StatusFormatter.detail(.recognized(g915), battery: nil) == "Logitech G915 · Bluetooth")
    // Its battery, when the system or HID++ gave one; the AULA battery is not its.
    #expect(StatusFormatter.detail(.recognized(g915), battery: BatteryStatus(percent: 50, isCharging: false),
                                   recognizedBattery: RecognizedBattery(percent: 81, source: .hidpp))
            == "Logitech G915 · Bluetooth · 81 % (experimental)")
    let other = RecognizedKeyboard(vendorID: 0x1234, productID: 0x5678, product: "USB Keyboard", name: "USB Keyboard",
                                   link: .usb, brand: nil, source: .generic)
    #expect(StatusFormatter.detail(.recognized(other), battery: nil) == "USB Keyboard · USB")
    Localization.withLanguage(.en) {
        let receiver = RecognizedKeyboard(vendorID: 0x046D, productID: 0xC545, product: nil,
                                          name: "Receptor Logitech LIGHTSPEED", link: .receiver, brand: .logitech,
                                          source: .catalog)
        #expect(StatusFormatter.detail(.recognized(receiver), battery: nil)
                == "Receptor Logitech LIGHTSPEED · 2.4G receiver")
    }
}

/// Cable 0x87 flags: charging 0x10, full 0x01.
@Test func cableBatteryCarriesTheFullFlag() {
    #expect(BatteryStatus.fromCable([100, 0x11]) == BatteryStatus(percent: 100, isCharging: true, isFull: true))
    #expect(BatteryStatus.fromCable([88, 0x10])?.isFull == false)
    // Readings without the flag (receiver, older call sites) default to not full.
    #expect(BatteryStatus(percent: 88, isCharging: true).isFull == false)
}

/// «X min» under an hour, «X h Y min» from there; whole minutes elapsed.
@Test func hoursAndMinutes() {
    #expect(StatusFormatter.hoursAndMinutes(9 * minute) == "9 min")
    #expect(StatusFormatter.hoursAndMinutes(9 * minute + 59) == "9 min")
    #expect(StatusFormatter.hoursAndMinutes(70 * minute) == "1 h 10 min")
    #expect(StatusFormatter.hoursAndMinutes(3 * hour) == "3 h 0 min")
    #expect(StatusFormatter.hoursAndMinutes(0) == "0 min")
    #expect(StatusFormatter.hoursAndMinutes(-5) == "0 min")
}

/// The countdown from a charge rate: «lleno en unos 25 min (aprox.)», counting down to «ya
/// debería estar lleno»; a full reading is still «Cargado».
@Test func approximateChargeTexts() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let charging97 = BatteryStatus(percent: 97, isCharging: true)
    let soon = BatteryEstimate.chargingUntil(now.addingTimeInterval(25 * minute))
    #expect(StatusFormatter.batteryLine(charging97, estimate: soon, now: now) == "Cargando · lleno en unos 25 min (aprox.)")
    #expect(StatusFormatter.batteryText(charging97, estimate: soon, now: now) == "97 % · cargando · lleno en unos 25 min (aprox.)")
    let later = BatteryEstimate.chargingUntil(now.addingTimeInterval(72 * minute))
    #expect(StatusFormatter.batteryLine(charging88, estimate: later, now: now) == "Cargando · lleno en unos 1 h 12 min (aprox.)")
    // Whole minutes, rounded up: never «0 min» before the time is up.
    #expect(StatusFormatter.batteryLine(charging97, estimate: soon, now: now.addingTimeInterval(20 * minute + 30))
            == "Cargando · lleno en unos 5 min (aprox.)")
    #expect(StatusFormatter.batteryLine(charging97, estimate: soon, now: now.addingTimeInterval(24 * minute + 50))
            == "Cargando · lleno en 1 min (aprox.)")
    for past in [25 * minute, 25 * minute + 1, 3 * hour] {
        #expect(StatusFormatter.batteryLine(charging97, estimate: soon, now: now.addingTimeInterval(past))
                == "Cargando · ya debería estar lleno; desenchufa y vuelve a enchufar el cable para comprobarlo")
    }
    #expect(StatusFormatter.batteryText(charging97, estimate: soon, now: now.addingTimeInterval(26 * minute))
            == "97 % · cargando · ya debería estar lleno; desenchufa y vuelve a enchufar el cable para comprobarlo")
    #expect(StatusFormatter.batteryLine(full100, estimate: soon, now: now) == "Cargado")
    // Not charging: never shown.
    #expect(StatusFormatter.batteryLine(discharging88, estimate: soon, now: now) == "Calculando cuánto queda…")
}

/// The nominal time left (`DischargeModel`): the usual duration plus « (aprox.)». 53 h is past
/// the 48 h where the duration turns to days.
@Test func approximateTimeLeftTexts() {
    let hundred = BatteryStatus(percent: 100, isCharging: false)
    #expect(StatusFormatter.batteryLine(hundred, estimate: .timeLeftApprox(53 * hour)) == "Quedan unos 2 días (aprox.)")
    #expect(StatusFormatter.batteryLine(hundred, estimate: .timeLeftApprox(400 * hour)) == "Quedan unos 17 días (aprox.)")
    #expect(StatusFormatter.batteryText(hundred, estimate: .timeLeftApprox(53 * hour))
            == "100 % · quedan unos 2 días (aprox.)")
    #expect(StatusFormatter.batteryText(hundred, estimate: .timeLeftApprox(400 * hour))
            == "100 % · quedan unos 17 días (aprox.)")
    #expect(StatusFormatter.batteryLine(discharging88, estimate: .timeLeftApprox(8.75 * hour)) == "Quedan unas 9 h (aprox.)")
    #expect(StatusFormatter.batteryAccessibilityLabel(hundred, estimate: .timeLeftApprox(400 * hour))
            == "Batería 100 %, quedan unos 17 días, aproximadamente")
    // Under an hour, 0 % included: no count of minutes for a figure this rough.
    let zero = BatteryStatus(percent: 0, isCharging: false)
    #expect(StatusFormatter.batteryLine(zero, estimate: .timeLeftApprox(0)) == "Quedan menos de 1 h (aprox.)")
    #expect(StatusFormatter.batteryText(zero, estimate: .timeLeftApprox(0)) == "0 % · quedan menos de 1 h (aprox.)")
    #expect(StatusFormatter.batteryLine(discharging88, estimate: .timeLeftApprox(50 * minute)) == "Quedan menos de 1 h (aprox.)")
    #expect(StatusFormatter.batteryAccessibilityLabel(zero, estimate: .timeLeftApprox(0))
            == "Batería 0 %, quedan menos de 1 hora, aproximadamente")
    // Never while charging.
    #expect(StatusFormatter.batteryLine(charging88, estimate: .timeLeftApprox(53 * hour)) == "Cargando · calculando cuánto falta…")
}
