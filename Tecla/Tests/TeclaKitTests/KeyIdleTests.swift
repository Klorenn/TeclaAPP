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

private func layers(keyHeld: Bool = false, system: Double? = nil, window: WindowSignals) -> KeyIdleLayers {
    KeyIdleLayers(system: SystemKeySource(keyHeld: { keyHeld }, secondsSinceLastEvent: { system }), window: window)
}

/// Window-focus mode (Linux without X11): no system source.
private func focusOnly(_ window: WindowSignals) -> KeyIdleLayers {
    KeyIdleLayers(system: nil, window: window)
}

// MARK: - Layering with a system source (Windows, Linux on X11)

/// The system cannot answer (a failed read, e.g. XScreenSaver): busy, whatever the window says.
/// Where Tecla cannot know, it does not send.
@Test func systemWithoutAnAnswerIsBusy() {
    let clock = ManualClock()
    let window = WindowSignals(now: clock.read)
    #expect(layers(window: window).secondsSinceLastKeyEvent() == 0)
    window.keyActivity(down: false)
    clock.advance(60)
    #expect(layers(window: window).secondsSinceLastKeyEvent() == 0)
    #expect(layers(system: 5, window: window).secondsSinceLastKeyEvent() == 5)
    // A read that fails between two that work: busy for that read only.
    let answers = Mutex<[Double?]>([2, nil, 3])
    let flaky = KeyIdleLayers(system: SystemKeySource(keyHeld: { false },
                                                      secondsSinceLastEvent: { answers.withLock { $0.removeFirst() } }),
                              window: window)
    #expect(flaky.secondsSinceLastKeyEvent() == 2)
    #expect(flaky.secondsSinceLastKeyEvent() == 0)
    #expect(flaky.secondsSinceLastKeyEvent() == 3)
}

/// The time since the last key event is the smallest any source has.
@Test func secondsAreTheMinimumOverSources() {
    let clock = ManualClock()
    let window = WindowSignals(now: clock.read)
    #expect(layers(system: 7, window: window).secondsSinceLastKeyEvent() == 7)
    window.keyActivity(down: false)
    clock.advance(2)
    #expect(layers(system: 7, window: window).secondsSinceLastKeyEvent() == 2)
    #expect(layers(system: 0.5, window: window).secondsSinceLastKeyEvent() == 0.5)
}

/// A key held in the window counts until the window says none is, and every call is a key event.
@Test func windowKeysCountAsHeldUntilReleased() {
    let clock = ManualClock()
    let window = WindowSignals(now: clock.read)
    window.keyActivity(down: true)
    clock.advance(0.25)
    let idle = layers(system: 100, window: window)
    #expect(idle.anyKeyDown())
    #expect(idle.secondsSinceLastKeyEvent() == 0.25)
    window.keyActivity(down: false)
    #expect(!idle.anyKeyDown())
    #expect(idle.secondsSinceLastKeyEvent() == 0)
}

/// A key held by the system source counts, like on the Mac, while its own events are fresh.
@Test func systemKeyHeldCounts() {
    let window = WindowSignals(now: ManualClock().read)
    #expect(layers(keyHeld: true, system: 1, window: window).anyKeyDown())
    #expect(layers(keyHeld: true, system: 30, window: window).anyKeyDown())
    #expect(!layers(keyHeld: false, system: 1, window: window).anyKeyDown())
}

/// Each held state is judged against its own source's last event (the Mac's rule): a lost key-up
/// in the window, or a key the system reports stuck, must not hold every send back for ever.
@Test func staleHeldStatesDoNotCount() {
    #expect(KeyIdleLayers.staleAfter == 30)
    let clock = ManualClock()
    let window = WindowSignals(now: clock.read)
    #expect(!layers(keyHeld: true, system: 30.01, window: window).anyKeyDown())
    #expect(!layers(keyHeld: true, window: window).anyKeyDown())   // the system has no time at all
    window.keyActivity(down: true)                                  // the release never came
    clock.advance(30)
    #expect(layers(window: window).anyKeyDown())
    clock.advance(0.01)
    #expect(!layers(window: window).anyKeyDown())
}

/// Per source: the mouse moving (a fresh pointer-inclusive system time) does not keep a lost
/// window key-up alive, and a fresh window key does not keep a stuck system key alive.
@Test func stalenessIsPerSource() {
    let clock = ManualClock()
    let window = WindowSignals(now: clock.read)
    window.keyActivity(down: true)
    clock.advance(31)
    #expect(!layers(keyHeld: false, system: 0, window: window).anyKeyDown())
    window.keyActivity(down: false)
    #expect(!layers(keyHeld: true, system: 31, window: window).anyKeyDown())
    #expect(layers(keyHeld: true, system: 29, window: window).anyKeyDown())
}

#if canImport(CoreGraphics)
/// Same limit as the Mac's own `SystemKeyIdle`.
@Test func staleLimitMatchesTheMac() {
    #expect(KeyIdleLayers.staleAfter == SystemKeyIdle.staleAfter)
}
#endif

/// Shared code calls these on every system; on the Mac they change nothing (it has the real source).
@Test func windowSignalsAndModesExistEverywhere() {
    SystemKeyIdle.windowKeyActivity(down: false)
    SystemKeyIdle.windowFocus(false)
    #if canImport(CoreGraphics) || os(Windows)
    #expect(!SystemKeyIdle.needsWindowFocus)
    #expect(!SystemKeyIdle.waitingForWindowFocus)
    #endif
    #if canImport(CoreGraphics)
    #expect(!SystemKeyIdle.includesPointer)
    #endif
}

/// From any thread.
@Test func windowSignalsFromManyThreads() async {
    let window = WindowSignals()
    await withTaskGroup(of: Void.self) { group in
        for index in 0..<64 {
            group.addTask {
                window.keyActivity(down: index % 2 == 0)
                window.focus(index % 3 != 0)
            }
        }
    }
    #expect(window.secondsSinceKeyEvent() != nil)
}

// MARK: - Window-focus mode (Linux on Wayland or without X11)

/// Not in front: someone may be typing elsewhere, so the time is 0 and nothing is sent.
@Test func unfocusedWindowSendsNothing() {
    let clock = ManualClock()
    let window = WindowSignals(now: clock.read)
    let idle = focusOnly(window)
    #expect(idle.secondsSinceLastKeyEvent() == 0)
    #expect(!idle.anyKeyDown())
    window.keyActivity(down: true)
    clock.advance(10)
    #expect(idle.secondsSinceLastKeyEvent() == 0)
    #expect(!idle.anyKeyDown())
}

/// Coming to the front is a key event (keys already held are unknown): the 400 ms start there.
@Test func gainingFocusStampsAKeyEvent() {
    let clock = ManualClock()
    let window = WindowSignals(now: clock.read)
    let idle = focusOnly(window)
    window.focus(true)
    #expect(idle.secondsSinceLastKeyEvent() == 0)
    clock.advance(0.25)
    #expect(idle.secondsSinceLastKeyEvent() == 0.25)
    clock.advance(0.25)
    #expect(idle.secondsSinceLastKeyEvent() == 0.5)
    #expect(!idle.anyKeyDown())
    // The repeat every 2 s while in front is not a new gain.
    clock.advance(1.5)
    window.focus(true)
    #expect(idle.secondsSinceLastKeyEvent() == 2)
    // Behind and back: a new gain.
    window.focus(false)
    #expect(idle.secondsSinceLastKeyEvent() == 0)
    clock.advance(1)
    window.focus(true)
    #expect(idle.secondsSinceLastKeyEvent() == 0)
}

/// Focus not repeated for more than 5 s (a lost blur, a dead window) is no focus: fails closed.
@Test func focusExpiresAfterFiveSeconds() {
    #expect(WindowSignals.focusExpiresAfter == 5)
    let clock = ManualClock()
    let window = WindowSignals(now: clock.read)
    let idle = focusOnly(window)
    window.focus(true)
    clock.advance(5)
    #expect(window.isFocused())
    #expect(idle.secondsSinceLastKeyEvent() == 5)
    clock.advance(0.01)
    #expect(!window.isFocused())
    #expect(idle.secondsSinceLastKeyEvent() == 0)
    // Back after expiry: a new gain.
    window.focus(true)
    #expect(idle.secondsSinceLastKeyEvent() == 0)
}

/// In front, the window's own keys are the only source, with the same per-source staleness.
@Test func focusedWindowUsesItsOwnKeys() {
    let clock = ManualClock()
    let window = WindowSignals(now: clock.read)
    let idle = focusOnly(window)
    window.focus(true)
    clock.advance(1)
    window.keyActivity(down: true)
    clock.advance(0.25)
    #expect(idle.anyKeyDown())
    #expect(idle.secondsSinceLastKeyEvent() == 0.25)
    window.keyActivity(down: false)
    clock.advance(0.5)
    #expect(!idle.anyKeyDown())
    #expect(idle.secondsSinceLastKeyEvent() == 0.5)
    // A lost key-up goes stale after 30 s, focus kept alive meanwhile.
    window.keyActivity(down: true)
    for _ in 0..<15 {
        clock.advance(2)
        window.focus(true)
    }
    #expect(idle.anyKeyDown())
    clock.advance(0.5)
    window.focus(true)
    #expect(!idle.anyKeyDown())
}

// MARK: - Linux: choosing the mode

@Test func linuxModeFromTheEnvironment() {
    func mode(_ variables: [String: String], x11: Bool = true) -> (LinuxKeyIdleMode, asked: Bool) {
        var asked = false
        let chosen = LinuxKeyIdleMode.choose(environment: { variables[$0] }, x11Available: { asked = true; return x11 })
        return (chosen, asked)
    }
    #expect(mode(["DISPLAY": ":0"]) == (.x11, true))
    #expect(mode(["DISPLAY": ":0", "WAYLAND_DISPLAY": ""]) == (.x11, true))
    #expect(mode(["DISPLAY": ":0"], x11: false) == (.windowFocus, true))
    // Wayland (even with XWayland's DISPLAY), no display: X is not even tried.
    #expect(mode(["DISPLAY": ":0", "WAYLAND_DISPLAY": "wayland-0"]) == (.windowFocus, false))
    #expect(mode(["WAYLAND_DISPLAY": "wayland-0"]) == (.windowFocus, false))
    #expect(mode([:]) == (.windowFocus, false))
    #expect(mode(["DISPLAY": ""]) == (.windowFocus, false))
    // The session type: `wayland` (any case, any spaces) means XWayland, even without
    // WAYLAND_DISPLAY in Tecla's environment; X is not even tried.
    for wayland in ["wayland", "Wayland", " WAYLAND\n"] {
        #expect(mode(["DISPLAY": ":0", "XDG_SESSION_TYPE": wayland]) == (.windowFocus, false), "\(wayland)")
    }
    for other in ["x11", "tty", "", "mir"] {
        #expect(mode(["DISPLAY": ":0", "XDG_SESSION_TYPE": other]) == (.x11, true), "\(other)")
    }
    #expect(mode(["DISPLAY": ":0", "XDG_SESSION_TYPE": "x11"], x11: false) == (.windowFocus, true))
}

/// Window-focus mode with the window not in front: sends would only wait and give up.
@Test func waitingForWindowFocusFollowsFocus() {
    let clock = ManualClock()
    let window = WindowSignals(now: clock.read)
    let mode = LinuxKeyIdleMode.windowFocus
    #expect(mode.waitingForWindowFocus(window))           // never focused
    window.focus(true)
    #expect(!mode.waitingForWindowFocus(window))
    clock.advance(5)
    #expect(!mode.waitingForWindowFocus(window))
    clock.advance(0.01)
    #expect(mode.waitingForWindowFocus(window))           // 5 s without news
    window.focus(true)
    #expect(!mode.waitingForWindowFocus(window))
    window.focus(false)
    #expect(mode.waitingForWindowFocus(window))           // said false
    // X11 never waits for the window.
    let fresh = WindowSignals(now: clock.read)
    #expect(!LinuxKeyIdleMode.x11.waitingForWindowFocus(fresh))
    fresh.focus(true)
    #expect(!LinuxKeyIdleMode.x11.waitingForWindowFocus(fresh))
}

// MARK: - Reusing a reading

private final class Counter: Sendable {
    private let value = Mutex(0)
    var count: Int { value.withLock { $0 } }
    func bump() { value.withLock { $0 += 1 } }
}

/// The two calls of one poll cost one query; a key pressed just after is seen at the next poll.
@Test func readingReusedOnlyWithinAPoll() {
    #expect(ShortReuse<Double>.reuseFor == 0.02)
    let clock = ManualClock()
    let reads = Counter()
    let value = Mutex(0.45)
    let reuse = ShortReuse(now: clock.read) { reads.bump(); return value.withLock { $0 } }
    #expect(reuse.value() == 0.45)
    clock.advance(0.01)
    value.withLock { $0 = 0 }                 // a key pressed now
    #expect(reuse.value() == 0.45)            // same poll
    #expect(reads.count == 1)
    clock.advance(0.015)
    #expect(reuse.value() == 0)               // next poll sees it
    #expect(reads.count == 2)
}

// MARK: - Texts off macOS

private let typingMac = "No se envió nada porque se estaba usando el teclado. Vuelve a intentarlo sin tocarlo."

private let typingWithPointer = "No se envió nada porque se estaba usando el teclado o el ratón. Vuelve a intentarlo sin tocarlos."

@Test func typingMessageNamesThePointerWhenItCounts() {
    // Without an explicit value the text follows this system's own source: on Windows that is
    // the pointer-inclusive fallback until the first Raw Input event arrives.
    #expect(ErrorText.message(for: SessionError.userTyping)
        == (SystemKeyIdle.includesPointer ? typingWithPointer : typingMac))
    #expect(ErrorText.message(for: SessionError.userTyping, includesPointer: false) == typingMac)
    #expect(ErrorText.message(for: SessionError.userTyping, includesPointer: true) == typingWithPointer)
    for platform in [AppDirectories.Platform.macOS, .linux, .windows] {
        #expect(ErrorText.message(for: CableError.userTyping, includesPointer: true, platform: platform)
            == ErrorText.message(for: SessionError.userTyping, includesPointer: true))
        #expect(ErrorText.message(for: CableError.notSavedWhileTyping, includesPointer: false, platform: platform)
            == "No se guardó nada porque se estaba usando el teclado. Vuelve a intentarlo sin tocarlo.")
        #expect(ErrorText.message(for: CableError.notSavedWhileTyping, includesPointer: true, platform: platform)
            == "No se guardó nada porque se estaba usando el teclado o el ratón. Vuelve a intentarlo sin tocarlos.")
    }
}

private let macPermission = "Falta permiso de Monitorización de entrada: Ajustes del Sistema › Privacidad y seguridad › Monitorización de entrada."
private let talkFailed = "No se pudo hablar con el teclado. Desconéctalo, vuelve a conectarlo y prueba otra vez."
private let offMacCodes: [IOKitError] = [.notPermitted, .notOpen, .hidOpenFailed, .hidIOFailed, IOKitError(code: 0x1234)]

/// Opening the keyboard failed (`DeviceEvent.openFailed`): one text per system.
@Test func openFailuresPerSystem() {
    let other = IOKitError(code: 0x1234)
    // The Mac: exactly what `message(for: IOKitError)` says, unchanged.
    #expect(ErrorText.openFailureMessage(for: .notPermitted, platform: .macOS) == macPermission)
    #expect(ErrorText.openFailureMessage(for: other, platform: .macOS) == "Error de IOKit 0x00001234 al hablar con el receptor.")
    for error in offMacCodes {
        #expect(ErrorText.openFailureMessage(for: error, platform: .macOS) == ErrorText.message(for: error, platform: .macOS))
    }
    // Linux.
    #expect(ErrorText.openFailureMessage(for: .notPermitted, platform: .linux)
        == "Linux no dejó que Tecla abriera el teclado. Hay que instalar una regla una sola vez, en el archivo /etc/udev/rules.d/70-tecla.rules.")
    for error in [IOKitError.hidOpenFailed, other] {
        #expect(ErrorText.openFailureMessage(for: error, platform: .linux)
            == "No se pudo abrir el teclado. Desconéctalo, vuelve a conectarlo y prueba otra vez.")
    }
    // Windows.
    let windows = "Otro programa tiene abierto el teclado. Cierra el programa del fabricante del teclado y cualquier otro configurador, y vuelve a intentarlo."
    for error in offMacCodes {
        #expect(ErrorText.openFailureMessage(for: error, platform: .windows) == windows)
    }
}

/// Talking to an open keyboard failed: off macOS one plain text for every code, never an open
/// text (a write refused is not «another program has it»), and never «IOKit».
@Test func ioFailuresOffMacAreOnePlainText() {
    #expect(ErrorText.message(for: IOKitError.notPermitted, platform: .macOS) == macPermission)
    #expect(ErrorText.message(for: CableError.transport(code: 0x1234), includesPointer: false, platform: .macOS)
        == "Error de IOKit 0x00001234 al hablar con el teclado por el cable.")
    for platform in [AppDirectories.Platform.linux, .windows] {
        for error in offMacCodes {
            #expect(ErrorText.message(for: error, platform: platform) == talkFailed, "\(platform) \(error.hex)")
            #expect(ErrorText.message(for: CableError.transport(code: error.code), includesPointer: false, platform: platform)
                == talkFailed, "\(platform) \(error.hex)")
        }
    }
}

/// No jargon in what a person reads off macOS, in any language.
@Test func offMacTextsHaveNoJargon() {
    let jargon = ["hidraw", "HID", "D-Bus", "handle", "IOKit"]
    for language in AppLanguage.allCases {
        Localization.withLanguage(language) {
            var texts = [
                ErrorText.openFailureMessage(for: .notPermitted, platform: .linux),
                ErrorText.openFailureMessage(for: .hidOpenFailed, platform: .linux),
                ErrorText.openFailureMessage(for: .notPermitted, platform: .windows),
                ErrorText.message(for: SessionError.userTyping, includesPointer: true),
            ]
            for platform in [AppDirectories.Platform.linux, .windows] {
                texts.append(ErrorText.message(for: IOKitError.hidIOFailed, platform: platform))
                texts.append(ErrorText.message(for: CableError.transport(code: 1), includesPointer: false, platform: platform))
                texts.append(ErrorText.message(for: CableError.notSavedWhileTyping, includesPointer: true, platform: platform))
            }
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

/// What each Linux mode tells the app.
@Test func linuxModesTellPointerAndFocus() {
    #expect(LinuxKeyIdleMode.x11.includesPointer && !LinuxKeyIdleMode.x11.needsWindowFocus)
    #expect(!LinuxKeyIdleMode.windowFocus.includesPointer && LinuxKeyIdleMode.windowFocus.needsWindowFocus)
}

#if os(Linux)
/// The real object, in whatever environment the tests run: nothing crashes or waits, and it
/// tells the mode it chose. In a container (no display) that is window-focus mode: with the window
/// not in front nothing is sent. With a display (Xvfb and libXss on a CI) it may be X11.
@Test func linuxSystemKeyIdleInThisEnvironment() {
    let start = ContinuousClock.now
    let idle = SystemKeyIdle()
    for _ in 0..<5 {
        _ = idle.anyKeyDown()
        _ = idle.secondsSinceLastKeyEvent()
    }
    #expect(ContinuousClock.now - start < .seconds(1))
    let mode = LinuxIdleTime.mode
    #expect(SystemKeyIdle.needsWindowFocus == mode.needsWindowFocus)
    #expect(SystemKeyIdle.includesPointer == mode.includesPointer)
    if mode == .windowFocus {
        #expect(SystemKeyIdle.waitingForWindowFocus)
        #expect(idle.secondsSinceLastKeyEvent() == 0)
        #expect(!idle.anyKeyDown())
    } else {
        #expect(!SystemKeyIdle.waitingForWindowFocus)
    }
}
#endif

#if os(Windows)
/// CI only: a key injected with `SendInput` (F24, which does nothing) reaches the listener. If the
/// runner's session delivers no Raw Input to a process without a visible window, the output says
/// so and the test checks that the documented fallback, `GetLastInputInfo`, is what answered.
/// A runner without an input desktop cannot inject keys: that is printed and the test passes.
@Test func windowsInjectedKeyReachesTheListener() async throws {
    _ = SystemKeyIdle()
    guard let desktop = OpenInputDesktop(0, false, ACCESS_MASK(0x0001)) else {
        print("Sin escritorio de entrada: no se puede inyectar una tecla (\(GetLastError())).")
        return
    }
    CloseDesktop(desktop)
    let setup = ContinuousClock.now
    while WindowsKeyListener.modeDescription == "starting", ContinuousClock.now - setup < .seconds(2) {
        try await Task.sleep(for: .milliseconds(50))
    }
    print("Modo del oyente antes de la tecla: \(WindowsKeyListener.modeDescription)")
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
    while !WindowsKeyListener.receivedRawInput, ContinuousClock.now - start < .seconds(2) {
        try await Task.sleep(for: .milliseconds(50))
    }
    print("Modo del oyente después de la tecla: \(WindowsKeyListener.modeDescription)")
    let seconds = try #require(WindowsKeyListener.secondsSinceLastEvent())
    if WindowsKeyListener.receivedRawInput {
        #expect(!WindowsKeyListener.usesLastInputInfo && !SystemKeyIdle.includesPointer)
    } else {
        // Acceptable only with the listener registered and simply silent: a failed
        // registration (mode `lastInputInfo`) fails the test.
        #expect(WindowsKeyListener.modeDescription == "rawInput (no event yet)",
                "Raw Input no se pudo registrar: \(WindowsKeyListener.modeDescription)")
        print("Esta sesión no entregó Raw Input al proceso: responde GetLastInputInfo.")
        #expect(WindowsKeyListener.usesLastInputInfo && SystemKeyIdle.includesPointer)
        #expect(abs(seconds - (WindowsKeyListener.secondsSinceLastInput() ?? -100)) < 0.1)
    }
    #expect(seconds < 2)
}
#endif
