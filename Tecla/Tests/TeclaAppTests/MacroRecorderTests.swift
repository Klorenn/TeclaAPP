import Testing
@testable import TeclaApp
import TeclaKit

// macOS virtual key codes (kVK_*) used below.
private let kA: UInt16 = 0x00, kB: UInt16 = 0x0B, kShift: UInt16 = 0x38, kRightShift: UInt16 = 0x3C
private let kCommand: UInt16 = 0x37, kRightCommand: UInt16 = 0x36, kCapsLock: UInt16 = 0x39
private let kGrave: UInt16 = 0x32, kSection: UInt16 = 0x0A
// Device-dependent modifier flags (IOLLEvent.h) and the generic ones (NSEvent.ModifierFlags).
private let leftShiftBit: UInt = 0x02, rightShiftBit: UInt = 0x04, shiftFlag: UInt = 1 << 17

private func key(_ code: UInt8, _ down: Bool, _ delay: UInt32) -> MacroEvent {
    MacroEvent(kind: .key, down: down, code: code, delay: delay)
}

private func modifier(_ code: UInt8, _ down: Bool, _ delay: UInt32) -> MacroEvent {
    MacroEvent(kind: .modifier, down: down, code: code, delay: delay)
}

@Test func eachDelayIsTheGapToTheNextEventAndTheLastIsTen() {
    var recorder = MacroRecorder(physical: .ansi, capacity: 126)
    #expect(recorder.key(kA, down: true, at: 1.000) == .recorded)
    #expect(recorder.key(kA, down: false, at: 1.080) == .recorded)
    #expect(recorder.key(kB, down: true, at: 1.200) == .recorded)
    #expect(recorder.key(kB, down: false, at: 1.203) == .recorded)
    #expect(recorder.events(endingAt: 5) == [key(0x04, true, 80), key(0x04, false, 120),
                                             key(0x05, true, 10), key(0x05, false, 10)])
}

@Test func longGapsAreClampedToTheLibrarysMaximum() {
    var recorder = MacroRecorder(physical: .ansi, capacity: 126)
    _ = recorder.key(kA, down: true, at: 0)
    _ = recorder.key(kA, down: false, at: 5000)
    #expect(recorder.events(endingAt: 5000).first?.delay == MacroEvent.maxDelay)
}

@Test func modifiersComeFromFlagsChangedLeftAndRightApart() {
    var recorder = MacroRecorder(physical: .ansi, capacity: 126)
    #expect(recorder.flagsChanged(kShift, flags: shiftFlag | leftShiftBit, at: 0) == .recorded)
    #expect(recorder.flagsChanged(kRightShift, flags: shiftFlag | leftShiftBit | rightShiftBit, at: 0.1) == .recorded)
    // The left one goes up while the right one is still held: the generic flag stays.
    #expect(recorder.flagsChanged(kShift, flags: shiftFlag | rightShiftBit, at: 0.2) == .recorded)
    #expect(recorder.flagsChanged(kRightShift, flags: 0, at: 0.3) == .recorded)
    #expect(recorder.events(endingAt: 1) == [modifier(0xE1, true, 100), modifier(0xE5, true, 100),
                                             modifier(0xE1, false, 100), modifier(0xE5, false, 10)])
}

@Test func withoutDeviceBitsTheGenericFlagDecides() {
    #expect(MacroRecorder.modifierIsDown(kShift, flags: shiftFlag) == true)
    #expect(MacroRecorder.modifierIsDown(kShift, flags: 0) == false)
    #expect(MacroRecorder.modifierIsDown(kA, flags: shiftFlag) == nil)
}

@Test func capsLockIsOnePressAndRelease() {
    var recorder = MacroRecorder(physical: .ansi, capacity: 126)
    #expect(recorder.flagsChanged(kCapsLock, flags: 1 << 16, at: 0) == .recorded)
    #expect(recorder.events(endingAt: 1) == [key(0x39, true, 10), key(0x39, false, 10)])
}

/// Keys the library cannot write go as a pair, and the recorder says so once.
@Test func keysTheLibraryCannotWriteAreLeftOut() {
    var recorder = MacroRecorder(physical: .iso, capacity: 126)
    // On ISO, kVK_ANSI_Grave is the key beside the left ⇧: HID 0x64, not written.
    #expect(recorder.key(kGrave, down: true, at: 0) == .leftOut)
    #expect(recorder.key(kGrave, down: false, at: 0.1) == .ignored)
    // Right Command has no modifier code.
    #expect(recorder.flagsChanged(kRightCommand, flags: 0x10, at: 0.2) == .leftOut)
    #expect(recorder.flagsChanged(kRightCommand, flags: 0, at: 0.3) == .ignored)
    #expect(recorder.leftOut)
    #expect(recorder.events(endingAt: 1).isEmpty)
    // The key left of 1 is HID 0x35 on both layouts.
    var ansi = MacroRecorder(physical: .ansi, capacity: 126)
    #expect(ansi.key(kGrave, down: true, at: 0) == .recorded)
    var iso = MacroRecorder(physical: .iso, capacity: 126)
    #expect(iso.key(kSection, down: true, at: 0) == .recorded)
    #expect(ansi.events(endingAt: 1).first?.code == 0x35 && iso.events(endingAt: 1).first?.code == 0x35)
}

@Test func strayReleasesAreIgnored() {
    var recorder = MacroRecorder(physical: .ansi, capacity: 126)
    #expect(recorder.key(kB, down: false, at: 0) == .ignored)
    _ = recorder.key(kA, down: true, at: 0)
    _ = recorder.key(kA, down: false, at: 1)
    #expect(recorder.key(kA, down: false, at: 1.5) == .ignored)
    #expect(recorder.events(endingAt: 2).count == 2)
}

/// A key pressed again while it is still held (its key-up never came, as can happen with ⌘
/// down) is released first, so both presses are kept and the macro stays balanced.
@Test func aSecondPressOfAHeldKeyReleasesItFirst() throws {
    let kC: UInt16 = 0x08
    let commandDown: UInt = 0x08 | 1 << 20
    var recorder = MacroRecorder(physical: .ansi, capacity: 126)
    _ = recorder.flagsChanged(kCommand, flags: commandDown, at: 0)
    _ = recorder.key(kC, down: true, at: 0.1)
    _ = recorder.flagsChanged(kCommand, flags: 0, at: 0.2)
    _ = recorder.flagsChanged(kCommand, flags: commandDown, at: 0.3)
    #expect(recorder.key(kC, down: true, at: 0.4) == .recorded)
    let events = recorder.events(endingAt: 0.5)
    #expect(events.map { "\($0.code)\($0.down ? "↓" : "↑")" }
            == ["227↓", "6↓", "227↑", "227↓", "6↑", "6↓", "6↑", "227↑"])
    _ = try Macro(name: "M1", events: events)
}

/// Without the device bits (synthetic or remote input) a modifier is judged by the generic flag,
/// which stays set while the other side is held: a flags change that reads as a second "down" of
/// a modifier already held is ignored, not taken as a release and a new press.
@Test func aRepeatedDownOfAHeldModifierWithoutDeviceBitsIsIgnored() throws {
    var recorder = MacroRecorder(physical: .ansi, capacity: 126)
    #expect(recorder.flagsChanged(kShift, flags: shiftFlag, at: 0) == .recorded)
    #expect(recorder.flagsChanged(kRightShift, flags: shiftFlag, at: 0.1) == .recorded)
    // Right ⇧ goes up while left ⇧ is held: the generic flag is still set.
    #expect(recorder.flagsChanged(kRightShift, flags: shiftFlag, at: 0.2) == .ignored)
    #expect(recorder.flagsChanged(kShift, flags: 0, at: 0.3) == .recorded)
    let events = recorder.events(endingAt: 0.4)
    #expect(events.map { "\($0.code)\($0.down ? "↓" : "↑")" } == ["225↓", "229↓", "225↑", "229↑"])
    _ = try Macro(name: "M1", events: events)
}

@Test func whatIsStillHeldIsReleasedAtTheEnd() throws {
    var recorder = MacroRecorder(physical: .ansi, capacity: 126)
    _ = recorder.flagsChanged(kCommand, flags: 0x08 | 1 << 20, at: 0)
    _ = recorder.key(kA, down: true, at: 0.05)
    let events = recorder.events(endingAt: 0.25)
    #expect(events == [modifier(0xE3, true, 50), key(0x04, true, 200), key(0x04, false, 10), modifier(0xE3, false, 10)])
    _ = try Macro(name: "M1", events: events)
}

/// A press is only taken if it and the release of everything held still fit.
@Test func recordingStopsWhenTheNextStepWouldNotFit() throws {
    // Room for 4 events: A down/up, then B down needs 8 more bytes with its release.
    var recorder = MacroRecorder(physical: .ansi, capacity: 20)
    _ = recorder.key(kA, down: true, at: 0)
    _ = recorder.key(kA, down: false, at: 0.1)
    _ = recorder.key(kB, down: true, at: 0.2)
    _ = recorder.key(kB, down: false, at: 0.3)
    #expect(recorder.key(kA, down: true, at: 0.4) == .full)
    #expect(recorder.isFull)
    #expect(recorder.key(kB, down: true, at: 0.5) == .ignored)
    let events = recorder.events(endingAt: 1)
    #expect(events.count == 4)
    _ = try Macro(name: "M1", events: events)
    // Holding a key reserves room for its release.
    var held = MacroRecorder(physical: .ansi, capacity: 12)
    _ = held.key(kA, down: true, at: 0)
    #expect(held.key(kB, down: true, at: 0.1) == .full)
    #expect(held.events(endingAt: 1) == [key(0x04, true, 1000), key(0x04, false, 10)])
}

/// Modifier codes are the library's HID order (E0 ⌃, E1 ⇧, E2 ⌥, E3 ⌘, E4…E6 the right ones),
/// not the order the protocol notes list them in.
@Test func modifiersGetTheLibrarysCodes() {
    let expected: [(UInt16, UInt8)] = [(0x3B, 0xE0), (0x38, 0xE1), (0x3A, 0xE2), (0x37, 0xE3),
                                       (0x3E, 0xE4), (0x3C, 0xE5), (0x3D, 0xE6)]
    for (keyCode, code) in expected {
        let mapped = MacroRecorder.code(forKeyCode: keyCode, physical: .ansi)
        #expect(mapped?.0 == .modifier && mapped?.1 == code, "\(keyCode)")
    }
    #expect(MacroRecorder.code(forKeyCode: 0x36, physical: .ansi) == nil)
}

/// Each modifier step is named as «Teclas» names the same key, through the library's codes.
@Test func modifierStepsAreNamedFromTheLibrarysTable() {
    #expect(MacroEvent.modifierCodes == [0xE0, 0xE1, 0xE2, 0xE3, 0xE4, 0xE5, 0xE6])
    for (bit, code) in MacroEvent.modifierCodes.enumerated() {
        #expect(MacrosView.keyName(.modifier, code: code) == KeyActionText.label(.modifier(bits: 1 << UInt8(bit))))
    }
    #expect(MacrosView.keyName(.modifier, code: 0xE1) == KeyActionText.label(.modifier(bits: 0x02)))
    #expect(MacrosView.keyName(.modifier, code: 0xE3) == KeyActionText.label(.modifier(bits: 0x08)))
    #expect(MacrosView.label(MacroEvent(kind: .key, down: true, code: 0x04, delay: 10)) == "Pulsar A")
}

/// «Añadir tecla» offers only what the library writes in a macro, each once.
@Test func addableKeysAreAllAcceptedByTheLibrary() {
    let offered = MacrosView.addableGroups.flatMap(\.keys)
    for key in offered {
        switch key.kind {
        case .key: #expect(MacroEvent.keyCodes.contains(key.code), "\(key.code)")
        case .modifier: #expect(MacroEvent.modifierCodes.contains(key.code), "\(key.code)")
        }
    }
    let codes = offered.map { "\($0.kind)\($0.code)" }
    #expect(Set(codes).count == codes.count)
    #expect(Set(offered.filter { $0.kind == .modifier }.map(\.code)) == Set(MacroEvent.modifierCodes))
    #expect(!offered.contains { $0.kind == .key && [0x32, 0x64].contains($0.code) })
}
