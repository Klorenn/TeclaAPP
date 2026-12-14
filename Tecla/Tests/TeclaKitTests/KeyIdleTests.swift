import Foundation
import Synchronization
import Testing
@testable import TeclaKit
#if os(Windows)
import WinSDK
#endif

// The logic of `SystemKeyIdle` off macOS that does not depend on the system: how the sources
// are layered, the 30 s staleness rule, the window's own keys and the chain of idle sources.
// Compiled and run on every system, the Mac included; the system sources are injected.

/// A clock the test moves by hand.
private final class ManualClock: Sendable {
    private let value = Mutex(1_000.0)
    var now: Double { value.withLock { $0 } }
    func advance(_ seconds: Double) { value.withLock { $0 += seconds } }
    var read: @Sendable () -> Double { { self.now } }
}

private func layers(keyHeld: Bool = false, system: Double? = nil, window: WindowKeyActivity) -> KeyIdleLayers {
    KeyIdleLayers(keyHeld: { keyHeld }, systemSeconds: { system }, window: window)
}

// MARK: - Layering

/// No system source and no key in the window yet: sends go ahead (a large finite number, no key).
@Test func noSourceLetsSendsGo() {
    let idle = layers(window: WindowKeyActivity(now: ManualClock().read))
    #expect(!idle.anyKeyDown())
    #expect(idle.secondsSinceLastKeyEvent().isFinite)
    #expect(idle.secondsSinceLastKeyEvent() >= 3_600)
}

/// The time since the last key event is the smallest any source has.
@Test func secondsAreTheMinimumOverSources() {
    let clock = ManualClock()
    let window = WindowKeyActivity(now: clock.read)
    #expect(layers(system: 7, window: window).secondsSinceLastKeyEvent() == 7)
    window.record(down: false)
    clock.advance(2)
    #expect(layers(system: 7, window: window).secondsSinceLastKeyEvent() == 2)
    #expect(layers(system: 0.5, window: window).secondsSinceLastKeyEvent() == 0.5)
    #expect(layers(window: window).secondsSinceLastKeyEvent() == 2)
}

/// A key held in the window counts until the window says none is, and every call is a key event.
@Test func windowKeysCountAsHeldUntilReleased() {
    let clock = ManualClock()
    let window = WindowKeyActivity(now: clock.read)
    window.record(down: true)
    clock.advance(0.25)
    let idle = layers(window: window)
    #expect(idle.anyKeyDown())
    #expect(idle.secondsSinceLastKeyEvent() == 0.25)
    window.record(down: false)
    #expect(!idle.anyKeyDown())
    #expect(idle.secondsSinceLastKeyEvent() == 0)
}

/// A key held by the system source counts, like on the Mac, while key events are fresh.
@Test func systemKeyHeldCounts() {
    let window = WindowKeyActivity(now: ManualClock().read)
    #expect(layers(keyHeld: true, system: 1, window: window).anyKeyDown())
    #expect(layers(keyHeld: true, system: 30, window: window).anyKeyDown())
    #expect(!layers(keyHeld: false, system: 1, window: window).anyKeyDown())
}

/// A held state with no key event for more than 30 s is stale: a lost key-up must not hold every
/// send back for ever. Same rule, same limit as the Mac.
@Test func staleHeldStatesDoNotCount() {
    #expect(KeyIdleLayers.staleAfter == 30)
    let clock = ManualClock()
    let window = WindowKeyActivity(now: clock.read)
    #expect(!layers(keyHeld: true, system: 30.01, window: window).anyKeyDown())
    #expect(!layers(keyHeld: true, window: window).anyKeyDown())   // no key event known at all
    window.record(down: true)                                       // the release never came
    clock.advance(30)
    #expect(layers(window: window).anyKeyDown())
    clock.advance(0.01)
    #expect(!layers(window: window).anyKeyDown())
    // Another source's fresh key event keeps a held state fresh (the rule is on the last key event).
    #expect(layers(system: 1, window: window).anyKeyDown())
}

#if canImport(CoreGraphics)
/// Same limit as the Mac's own `SystemKeyIdle`.
@Test func staleLimitMatchesTheMac() {
    #expect(KeyIdleLayers.staleAfter == SystemKeyIdle.staleAfter)
}
#endif

/// Shared code calls these on every system; on the Mac they change nothing (it has the real source).
@Test func windowActivityAndPointerExistEverywhere() {
    SystemKeyIdle.windowKeyActivity(down: false)
    #if canImport(CoreGraphics)
    #expect(SystemKeyIdle.includesPointer == false)
    #endif
}

/// Off macOS, from any thread.
@Test func windowActivityFromManyThreads() async {
    let window = WindowKeyActivity()
    await withTaskGroup(of: Void.self) { group in
        for index in 0..<64 { group.addTask { window.record(down: index % 2 == 0) } }
    }
    #expect(window.secondsSinceLastEvent() != nil)
}

// MARK: - The chain of idle sources (Linux)

private final class Counter: Sendable {
    private let value = Mutex(0)
    var count: Int { value.withLock { $0 } }
    func bump() { value.withLock { $0 += 1 } }
}

/// The first source that answers is used, and from then on it is asked first.
@Test func chainUsesTheFirstSourceThatAnswers() {
    let clock = ManualClock()
    let first = Counter(), second = Counter(), third = Counter()
    let chain = IdleSourceChain(sources: [
        { first.bump(); return nil },
        { second.bump(); return 4 },
        { third.bump(); return 9 },
    ], now: clock.read)
    #expect(!chain.inUse)
    #expect(chain.secondsIdle() == 4)
    #expect(chain.inUse)
    #expect((first.count, second.count, third.count) == (1, 1, 0))
    clock.advance(1)
    #expect(chain.secondsIdle() == 4)
    #expect((first.count, second.count, third.count) == (1, 2, 0))
}

/// The session polls every 50 ms and asks twice per poll: a reading is reused for 100 ms.
@Test func chainReusesAReadingBriefly() {
    let clock = ManualClock()
    let reads = Counter()
    let chain = IdleSourceChain(sources: [{ reads.bump(); return 2 }], now: clock.read)
    #expect(chain.secondsIdle() == 2)
    clock.advance(0.05)
    #expect(chain.secondsIdle() == 2)
    #expect(reads.count == 1)
    clock.advance(0.06)
    #expect(chain.secondsIdle() == 2)
    #expect(reads.count == 2)
    #expect(IdleSourceChain.reuseFor == 0.1)
}

/// A source that fails is not asked again for a while; the next one takes over meanwhile.
@Test func chainSkipsAFailingSourceForAWhile() {
    let clock = ManualClock()
    let works = Mutex(true)
    let first = Counter(), second = Counter()
    let chain = IdleSourceChain(sources: [
        { first.bump(); return works.withLock { $0 } ? 1 : nil },
        { second.bump(); return 3 },
    ], now: clock.read)
    #expect(chain.secondsIdle() == 1)
    works.withLock { $0 = false }
    clock.advance(1)
    #expect(chain.secondsIdle() == 3)
    #expect((first.count, second.count) == (2, 1))
    for _ in 0..<20 {
        clock.advance(0.2)
        #expect(chain.secondsIdle() == 3)
    }
    #expect(first.count == 2)
    works.withLock { $0 = true }
    clock.advance(IdleSourceChain.retryAfter)
    #expect(chain.secondsIdle() == 3)          // the working source is asked first
    #expect(first.count == 2)
}

/// No source answers: no reading (only the window's keys count) and nothing is in use.
@Test func chainWithNoSourceAnswers() {
    let clock = ManualClock()
    let reads = Counter()
    let chain = IdleSourceChain(sources: [{ reads.bump(); return nil }, { reads.bump(); return nil }], now: clock.read)
    #expect(chain.secondsIdle() == nil)
    #expect(!chain.inUse)
    for _ in 0..<50 {
        clock.advance(0.05)
        #expect(chain.secondsIdle() == nil)
    }
    #expect(reads.count == 2)
    let empty = IdleSourceChain(sources: [], now: clock.read)
    #expect(empty.secondsIdle() == nil && !empty.inUse)
}

// MARK: - Texts off macOS

private let typingMac = "No se envió nada porque se estaba usando el teclado. Vuelve a intentarlo sin tocarlo."

@Test func typingMessageNamesThePointerWhenItCounts() {
    #expect(ErrorText.message(for: SessionError.userTyping) == typingMac)
    #expect(ErrorText.message(for: SessionError.userTyping, includesPointer: false) == typingMac)
    #expect(ErrorText.message(for: SessionError.userTyping, includesPointer: true)
        == "No se envió nada porque se estaba usando el teclado o el ratón. Vuelve a intentarlo sin tocarlo.")
    #expect(ErrorText.message(for: CableError.userTyping, includesPointer: true)
        == ErrorText.message(for: SessionError.userTyping, includesPointer: true))
    #expect(ErrorText.message(for: CableError.notSavedWhileTyping, includesPointer: false)
        == "No se guardó nada porque se estaba usando el teclado. Vuelve a intentarlo sin tocarlo.")
    #expect(ErrorText.message(for: CableError.notSavedWhileTyping, includesPointer: true)
        == "No se guardó nada porque se estaba usando el teclado o el ratón. Vuelve a intentarlo sin tocarlo.")
}

@Test func openFailuresPerSystem() {
    let other = IOKitError(code: 0x1234)
    // The Mac: unchanged.
    #expect(ErrorText.message(for: IOKitError.notPermitted, platform: .macOS)
        == "Falta permiso de Monitorización de entrada: Ajustes del Sistema › Privacidad y seguridad › Monitorización de entrada.")
    #expect(ErrorText.message(for: other, platform: .macOS) == "Error de IOKit 0x00001234 al hablar con el receptor.")
    // Linux.
    let udev = ErrorText.message(for: IOKitError.notPermitted, platform: .linux)
    #expect(udev == "Linux no dejó que Tecla abriera el teclado. Hay que instalar una regla una sola vez, en el archivo /etc/udev/rules.d/70-tecla.rules.")
    #expect(ErrorText.message(for: other, platform: .linux)
        == "No se pudo abrir el teclado. Desconéctalo, vuelve a conectarlo y prueba otra vez.")
    // Windows.
    let windows = "Otro programa tiene abierto el teclado. Cierra el programa del fabricante del teclado y cualquier otro configurador, y vuelve a intentarlo."
    #expect(ErrorText.message(for: IOKitError.notPermitted, platform: .windows) == windows)
    #expect(ErrorText.message(for: other, platform: .windows) == windows)
}

/// No jargon in what a person reads off macOS, in any language.
@Test func offMacTextsHaveNoJargon() {
    let jargon = ["hidraw", "HID", "D-Bus", "handle", "IOKit"]
    for language in AppLanguage.allCases {
        Localization.withLanguage(language) {
            let texts = [
                ErrorText.message(for: IOKitError.notPermitted, platform: .linux),
                ErrorText.message(for: IOKitError(code: 1), platform: .linux),
                ErrorText.message(for: IOKitError.notPermitted, platform: .windows),
                ErrorText.message(for: SessionError.userTyping, includesPointer: true),
                ErrorText.message(for: CableError.notSavedWhileTyping, includesPointer: true),
            ]
            for text in texts {
                #expect(!jargon.contains { text.contains($0) }, "\(language): «\(text)»")
                #expect(!text.replacingOccurrences(of: "/etc/udev/", with: "").contains("udev"), "\(language): «\(text)»")
            }
            #expect(texts[0].contains("/etc/udev/rules.d/70-tecla.rules"), "\(language)")
        }
    }
}

// MARK: - Permission off macOS

#if !canImport(IOKit)
@Test func inputMonitoringIsAlwaysGrantedOffMac() {
    #expect(InputMonitoringAccess.status() == .granted)
    #expect(InputMonitoringAccess.request())
}
#endif

// MARK: - The real sources

#if os(Linux)
/// With no desktop (no session bus, no display, as in a container) every source is skipped and
/// nothing crashes or waits: only the window's keys would count.
@Test func linuxSystemKeyIdleWithoutADesktop() {
    let start = ContinuousClock.now
    let idle = SystemKeyIdle()
    for _ in 0..<5 {
        _ = idle.anyKeyDown()
        _ = idle.secondsSinceLastKeyEvent()
    }
    #expect(ContinuousClock.now - start < .seconds(1))
    #expect(idle.secondsSinceLastKeyEvent().isFinite)
}
#endif

#if os(Windows)
/// CI only: a key injected with `SendInput` (F24, which does nothing) is seen as a key event.
/// A runner without an input desktop cannot inject keys: that is recorded and the test passes.
@Test func windowsInjectedKeyIsAKeyEvent() async throws {
    let idle = SystemKeyIdle()
    guard let desktop = OpenInputDesktop(0, false, ACCESS_MASK(0x0001)) else {
        print("Sin escritorio de entrada: no se puede inyectar una tecla (\(GetLastError())).")
        return
    }
    CloseDesktop(desktop)
    try await Task.sleep(for: .milliseconds(500))   // the listener's thread starts
    var inputs = [INPUT(), INPUT()]
    for index in inputs.indices {
        inputs[index].type = DWORD(1)                 // INPUT_KEYBOARD
        inputs[index].ki.wVk = WORD(0x87)             // VK_F24
    }
    inputs[1].ki.dwFlags = DWORD(0x0002)              // KEYEVENTF_KEYUP
    let sent = SendInput(UINT(inputs.count), &inputs, Int32(MemoryLayout<INPUT>.size))
    guard sent == UINT(inputs.count) else {
        print("SendInput no pudo inyectar la tecla (\(GetLastError())).")
        return
    }
    let start = ContinuousClock.now
    while idle.secondsSinceLastKeyEvent() >= 2, ContinuousClock.now - start < .seconds(2) {
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(idle.secondsSinceLastKeyEvent() < 2)
}
#endif
