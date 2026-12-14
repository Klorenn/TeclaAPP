# Tecla para Windows y Linux Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** La misma app Tecla en Windows y Linux (instaladores hechos por GitHub Actions), con el alcance de la 1.1.1 del Mac: reconocer el teclado, batería, iluminación, colores por tecla, copias, cinco idiomas, bandeja.

**Architecture:** El paquete SwiftPM `Tecla/` compila también en Linux y Windows: `TeclaKit` (protocolo, compuertas, sesiones) y el `AppModel` de `TeclaApp` son el **núcleo**, que en esos sistemas corre sin ventana y habla por un puente JSON de líneas (`desktop/PUENTE.md`). El acceso HID usa hidapi vendorizado. La ventana es HTML/CSS/JS dentro de una carcasa Tauri 2 (`desktop/`), que lanza el núcleo como proceso aparte.

**Tech Stack:** Swift 6.4 (macOS, Linux, Windows), swift-testing, hidapi 0.15 (C), Tauri 2 (Rust), HTML/CSS/JS sin dependencias, GitHub Actions (`ubuntu-22.04`, `windows-latest`), Docker `swift:6.4` para Linux en local.

**Spec:** `docs/superpowers/specs/2026-12-13-tecla-windows-linux-design.md`. Contrato del puente: `desktop/PUENTE.md` (binding for Tasks 6, 7 and 8).

## Global Constraints

- **Never run anything that opens a HID device on this Mac**: not the app, not the `tecla` CLI, not `TeclaApp` without `--demo`, not hidapi. `swift build` and `swift test` are safe (fakes only). The user's real keyboard is plugged in.
- **The Mac app must not change behaviour.** After every Swift task, on the Mac: `swift build --build-tests` with 0 warnings and `swift test` all green (baseline: 576 TeclaKit tests + 76 TeclaApp tests).
- Bytes sent to a keyboard come only from the existing writers. No new frame builder, no new command. Cable writes go through `CableSafetyGate.checkShape`; receiver writes through `SafetyGate`. Radio keeps forbidding 0x01, 0x03, 0x06, 0x07, 0x0B, 0x8E.
- Never open a device exclusively. Unknown keyboards are recognised only, never opened.
- Nothing is sent while a key is down or within 400 ms of the last key event (`KeyIdleProvider`).
- UI text: Spanish is the source; every string goes through `tr("…")` (Swift) or `t("…")` (JS) and has en, pt (Brazilian), zh-Hans and ja translations. Plain words, no jargon.
- No personal data in the repo: no user name, no e-mail, no absolute paths of this machine.
- Commits: conventional prefix, Spanish subject, ending with `Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>`. Work on branch `feat/windows-linux`. Never push; the controller pushes.
- Out of scope: key remapping, macros, restore, HID++ battery, live preview on the keyboard, auto-update, code signing.
- Linux commands run in Docker: `docker run --rm -v "$PWD":/src -w /src swift:6.4 <cmd>` from `Tecla/` with `--scratch-path /tmp/build` so the Mac's `.build` is untouched (wrapped by `Tecla/scripts/linux.sh`, Task 1).

## Review Focus

- A feature reply arrives without the report ID first, or one byte longer (Windows): `FeatureReport.normalized` must still yield the 0x06-first frame or reject it, never shift data.
- The keyboard is unplugged while a blocking hidapi call is running: the call ends within 3 s, the transport closes once, no crash, the monitor reports `disconnected`.
- Linux without the udev rule: opening fails with permission denied; the state says so with the command to fix it; nothing retries in a tight loop.
- The window is closed (tray only) or reloaded while a save is running: the save finishes and its result is in the next `state`.
- The core dies or prints a line that is not JSON: the shell shows an error state and does not crash or hang on quit.

---

### Task 1: TeclaKit compila y pasa sus pruebas en Linux

**Files:** `Tecla/Package.swift`; `Tecla/Sources/TeclaKit/System/*.swift` (wrap); new `Tecla/Sources/TeclaKit/Portable/HIDTypes.swift`, `Portable/AppDirectories.swift`, `Localization/TextFormat.swift`, `Localization/Strings+Desktop.swift`; `Localization/Localization.swift`; `Backup/BackupStore.swift`, `Battery/BatteryHistory.swift`, `Cable/KeymapReference.swift`, `Presentation/ErrorText.swift`; tests under `Tecla/Tests/TeclaKitTests/`; new `Tecla/scripts/linux.sh`.

**Produces:**
- Every IOKit/CoreGraphics file body inside `#if canImport(IOKit)` … `#endif`. The plain types they declared move, unchanged, to `Portable/HIDTypes.swift`: `IOKitError`, `InputReport`, `DeviceInfo`, `DeviceTransport`, `DeviceEvent`, `DeviceMatching` (all but `dictionaries`, which stays IOKit-only in an extension), `FeatureReport`, `BlockingCall`.
- `public enum AppDirectories { public static var data: URL }`: macOS `~/Library/Application Support/Tecla` (exactly today's path), Linux `$XDG_DATA_HOME/Tecla` or `~/.local/share/Tecla`, Windows `%APPDATA%\Tecla`. The four files above use it; the env reader is injectable for tests.
- `tr(_:_:)` keeps its call sites. Off Darwin the variadic takes `any TextArgument...` (`String`, `Int`, `UInt8`, `UInt16`, `Int32`, `Double` conform) and formats with `TextFormat.format(_:_:)`, which supports `%@`, `%ld`, `%d`, `%lld`, `%%`, positional `%1$@`/`%2$ld`, and `%02X`/`%04X`. `Localization.list` uses a per-language joiner off Darwin (es «a, b y c», en "a, b, and c", pt «a, b e c», zh «a、b和c», ja «a、b、c»). On Darwin a test checks `TextFormat` and the joiner give the same text as `String(format:)` and `ListFormatter` for every table entry (sample arguments) and for 1, 2 and 3 items.
- `Strings.desktop: [AppLanguage: [String: String]]` in `Strings+Desktop.swift` (four empty dictionaries for now), merged into `Strings.tables`; `LocalizationTests` covers the merged tables.
- `scripts/linux.sh <swift args…>`: the Docker command above.

- [ ] Step 1: make the changes; other `String(format:)` uses (`0x%02X`) go through `TextFormat` too.
- [ ] Step 2: Mac: `swift build --build-tests` (0 warnings), `swift test` (all green, same counts plus the new tests).
- [ ] Step 3: Linux: `scripts/linux.sh swift build --target TeclaKit` then `scripts/linux.sh swift test --filter TeclaKitTests`; tests that need IOKit/CoreGraphics are compiled out with the same `#if`; every other test passes. Wall-clock-tight tests that fail only under Docker load get a documented wider margin, not a skip.
- [ ] Step 4: commit.

### Task 2: CI mínima (Linux y Windows) para el paquete Swift

**Files:** `.github/workflows/desktop.yml`.

**Produces:** jobs `linux` (`ubuntu-22.04`) and `windows` (`windows-latest`): install Swift 6.4 (official method for each OS; check swift.org docs, do not guess), `swift build --build-tests`, `swift test`, in `Tecla/`. Triggers: push to `feat/windows-linux` and `main` touching `Tecla/**`, `desktop/**` or the workflow; `workflow_dispatch`. Later tasks extend this file.

- [ ] Step 1: write the workflow; the controller pushes and reads the runs (`gh run list`, `gh run view --log-failed`).
- [ ] Step 2: fix whatever Windows rejects in Task 1's code (same rules: no behaviour change on the Mac), until both jobs are green.

### Task 3: hidapi, transportes y monitor de dispositivos

**Files:** new `Tecla/Sources/CHidapi/` (vendored hidapi 0.15.0: `hidapi.h`, `windows/*`, `linux/hid.c`, one `hidapi_shim.c` that includes the right backend or nothing on Apple, `include/` + module map, `LICENSE-bsd.txt`, `VERSION`); `Tecla/Package.swift`; new `Tecla/Sources/TeclaKit/Portable/HidBackend.swift`, `HidapiBackend.swift`, `HidapiCableTransport.swift`, `HidapiReceiverTransport.swift`, `HidapiDeviceMonitor.swift`, `PlatformDeviceMonitor.swift`; tests `Tecla/Tests/TeclaKitTests/Hidapi*Tests.swift`.

**Produces:**
- `protocol HidBackend: Sendable` — `enumerate() -> [HidDeviceEntry]` (path, vendorID, productID, usagePage, usage, product, interfaceNumber), `open(path:) throws -> any HidHandle`; `protocol HidHandle: Sendable` — `sendFeature(_:)`, `getFeature(reportID:length:) -> [UInt8]`, `write(_:)`, `read(timeoutMs:) -> [UInt8]?`, `close()`. `HidapiBackend` implements it with CHidapi (compiled only where `canImport(CHidapi)` and not Darwin); tests use a fake backend, so everything else is tested on all three systems.
- `HidapiCableTransport: CableTransport` and `HidapiReceiverTransport: HIDTransport` with exactly the contracts documented on `IOKitCableTransport`/`IOKitTransport` (gate check before every SET, 520-byte frames 0x06 first, replies normalised by `FeatureReport.normalized`, 3 s `BlockingCall`, only 0x13 input reports normalised by `InputReport.normalized`, single consumer, close once).
- `HidapiDeviceMonitor`: `init(openCable: Bool = false, backend:, interval: Duration = .seconds(2))`, `events() -> AsyncStream<DeviceEvent>`, `static listMatching()`; classifies with `DeviceMatching.classify`, opens only the receiver interface and (with `openCable`) the cable's 0xFF00/1; `registryID` is a stable hash of the path; open failure with permission denied → `.openFailed(info, .notPermitted)`.
- `typealias PlatformDeviceMonitor` = `IOKitDeviceMonitor` on macOS, `HidapiDeviceMonitor` elsewhere (same `init(openCable:)`).

- [ ] Step 1: failing tests with the fake backend: arrival, removal, re-plug, permission denied, reply without ID first, reply one byte long/short, unplug during a blocked read, non-0x13 input dropped, a frame the gate refuses never reaches the backend.
- [ ] Step 2: implement; Mac `swift test` green; Linux `scripts/linux.sh swift test` green (apt `libudev-dev` inside the Docker command if hidapi needs it; then document it in `scripts/linux.sh`).
- [ ] Step 3: commit. Windows compiles in CI.

### Task 4: teclado quieto y servicios por sistema

**Files:** new `Tecla/Sources/TeclaKit/Portable/WindowsKeyIdle.swift`, `LinuxKeyIdle.swift`, `PortableAccess.swift`; `Tecla/Sources/TeclaKit/Presentation/ErrorText.swift`; tests.

**Produces:**
- `SystemKeyIdle: KeyIdleProvider` exists on every system with `init()`. Windows: `GetAsyncKeyState` over virtual keys 0x08…0xFE for `anyKeyDown` (same 30 s staleness rule as the Mac); a Raw Input listener (message-only window on its own thread, keyboards only, `RIDEV_INPUTSINK`, reads no key data) stamps the last key event; if registration fails, `GetLastInputInfo`. Linux: idle milliseconds from, in order, `org.gnome.Mutter.IdleMonitor.GetIdletime`, `org.freedesktop.ScreenSaver.GetSessionIdleTime` (both through GIO loaded with `dlopen`, no link-time dependency), `XScreenSaverQueryInfo` (libX11/libXss with `dlopen`); plus `SystemKeyIdle.windowKeyActivity(down: Bool)` fed by the bridge. With no source, only the window's own keys count.
- `SystemKeyIdle.includesPointer: Bool` (true on Linux sources): `ErrorText` then says «…porque se estaba usando el teclado o el ratón…».
- `InputMonitoringAccess` off macOS: `status()` → `.granted`, `request()` → `true`.
- `ErrorText.message(for: IOKitError)` off macOS: Linux `.notPermitted` → text naming the udev rule; Windows open failure → «Otro programa tiene abierto el teclado…».

- [ ] Step 1: tests for the layering and staleness logic with injected sources (all systems).
- [ ] Step 2: implement; Mac and Linux green; Windows in CI. A CI-only Windows test injects a key with `SendInput` and expects `secondsSinceLastKeyEvent() < 2`; if the runner has no input desktop it records that and passes.
- [ ] Step 3: commit.

### Task 5: TeclaApp compila en Linux y Windows; AppModel compartido

**Files:** every `Tecla/Sources/TeclaApp/*.swift`; new `Tecla/Sources/TeclaApp/Platform/*.swift`, `Tecla/Sources/TeclaApp/Bridge/BridgeMain.swift`; new `Tecla/Sources/TeclaKit/Presentation/ConnectionText.swift`, `Tecla/Sources/TeclaKit/Portable/PortablePresence.swift`; `Tecla/Tests/TeclaAppTests/*`.

**Produces:**
- SwiftUI/AppKit view files inside `#if canImport(SwiftUI)`. `AppModel`, `AppPreferences`, drafts, `StatusFile`, `PreviewController` compile everywhere with unchanged behaviour on the Mac.
- `AppModel` uses `PlatformDeviceMonitor`; the `NSApplication` observer is Mac-only; `Notifier` off macOS forwards to `Notifier.sink: (@Sendable (String, String) -> Void)?`; `LoginItem` Mac-only; `RecognizedKeyboardsFeed` off macOS lists recognised keyboards from `HidBackend.enumerate()` (never opens, battery always `nil`); `AppPreferences` stores in `UserDefaults` on macOS and in `AppDirectories.data/ajustes.json` elsewhere.
- `ConnectionText.title(_:)`/`detail(_:)`: the header texts now computed inside `SettingsWindow.swift`, moved so the bridge and the views share them.
- One entry point: macOS runs the SwiftUI app unless the arguments contain `--puente`; everywhere else, and with `--puente`, `BridgeMain.run()` (this task: handles `--version` → prints `1.2.0 (4)`; otherwise prints one line saying the bridge is not built yet and exits 0).
- `AppModel.init(demo: Bool = false)` hook is added in Task 6, not here.

- [ ] Step 1: make the changes. Mac: all tests green, `scripts/bundle-app.sh` exits 0 and `codesign --verify --deep --strict build/Tecla.app` passes (do not launch it).
- [ ] Step 2: Linux: `scripts/linux.sh swift build` (whole package) and `swift test`; `…/TeclaApp --version` prints the version.
- [ ] Step 3: commit.

### Task 6: teclado simulado y puente

**Files:** new `Tecla/Sources/TeclaKit/Simulation/SimulatedCableKeyboard.swift`, `SimulatedDeviceMonitor.swift`; new `Tecla/Sources/TeclaApp/Bridge/BridgeServer.swift`, `BridgeState.swift`, `BridgeCommands.swift`, `BridgeIO.swift`, `LightingSession.swift`; `Tecla/Sources/TeclaApp/AppModel.swift` (monitor injection only); tests `Tecla/Tests/TeclaKitTests/SimulatedKeyboardTests.swift`, `Tecla/Tests/TeclaAppTests/Bridge*Tests.swift`.

**Consumes:** `desktop/PUENTE.md` (every message and field, verbatim).

**Produces:**
- `SimulatedCableKeyboard: CableTransport`: a stateful AULA F99 Pro (identity, battery 87 %, lighting block, palette, per-key colours, key map, empty macro page) that answers the frames the real readers send and applies the writes the gate allows. Test: the real `CableConnection` and `CableLightingWriter` against it: identify, read all, save lighting, save per-key, reread equals what was saved.
- `AppModel(monitor:)` accepts any monitor with `events()`; `SimulatedDeviceMonitor` yields `.connected(info, .cable(simulated))`. Demo mode (`--demo` or `TECLA_DEMO=1`) uses it, a temporary data folder, and never touches hidapi.
- `BridgeServer` (`@MainActor`): owns `AppModel`, `AppPreferences`, `LightingSession` (the draft: `LightingDraft` + per-key colours, kept in sync with what is saved exactly as `LightingView` does on the Mac: read its `onChange` handlers and `apply(over:)`). Builds `state` from the model (observation tracking, at most one per 50 ms), runs the commands, mirrors the Mac's first-save confirmation through `state.confirm`, forwards `Notifier.sink` as `notify`, and on `quit` waits like the Mac does (`RunningSaves.waitToQuit`).
- `protocol BridgeIO` (async lines in, lines out): stdio in production, in-memory in tests.

- [ ] Step 1: failing bridge tests against the simulated keyboard: `hello` → `reply`, `strings`, `state` with `connection.kind == "cable"` and 126 per-key colours; `lighting.select`/`set`/`paint` change `draft` and `changed`; `lighting.save` → `confirm` → `confirm.accept` → `save.result` not an error, `changed == false`, and the simulated keyboard holds the new values; `confirm.cancel` sends nothing; `setLanguage` → new `strings` and translated texts in `state`; malformed line and unknown `cmd` → `ok:false`, nothing sent; `quit` → reply then end.
- [ ] Step 2: implement; Mac and Linux green.
- [ ] Step 3: manual check on Linux and Mac (demo only): pipe `{"id":1,"cmd":"hello"}` into `TeclaApp --puente --demo` and see the three messages.
- [ ] Step 4: commit.

### Task 7: la ventana (HTML/CSS/JS)

**Files:** new `desktop/src/index.html`, `styles.css`, `app.js`, `bridge.js`, `mock.js`, `i18n.js`, `views/*.js`, `icons/`; `Tecla/Sources/TeclaKit/Localization/Strings+Desktop.swift`; new `Tecla/Tests/TeclaKitTests/DesktopStringsTests.swift`; `.claude/launch.json` (static server for preview; git-ignored).

**Consumes:** `desktop/PUENTE.md`. The Mac screenshots in `docs/capturas/` show the product's look and section contents.

**Produces:**
- `bridge.js`: `send(cmd, data) → Promise`, `onState(fn)`, `onStrings(fn)`; uses Tauri (`window.__TAURI__`: `invoke('core_send', {line})`, event `core-line`, `invoke('core_snapshot')`) when present, else `mock.js`.
- `mock.js`: a fake core for the browser with scenes chosen by `?escena=`: `cable`, `receptor`, `sin-teclado`, `sin-permiso`, `dormido`, `guardando`, `confirmar`, `error`, `personalizado`, `otro-teclado`; it applies the commands to its own state so the window can be used end to end.
- Sections: Teclado, Iluminación, Copias, General, as the spec describes. Light and dark from `app.appearance`. Works from 760×520 up; usable with the keyboard alone; controls have accessible names.
- `t("…")` for every window string, Spanish as key, looked up in the `strings` table. The window's own strings are added to `Strings+Desktop.swift` in en, pt, zh-Hans and ja. `DesktopStringsTests` reads `desktop/src/**/*.{js,html}`, extracts every `t("…")`/`data-t="…"` literal and fails if one is missing from the tables.

- [ ] Step 1: build the window against `mock.js`.
- [ ] Step 2: check every scene in the browser, light and dark, at 760×520 and 1100×720, in Spanish and one other language; fix what looks wrong; no console errors.
- [ ] Step 3: Mac `swift test --filter 'Localization|DesktopStrings'` green; commit.

### Task 8: la carcasa Tauri

**Files:** new `desktop/package.json`, `desktop/src-tauri/Cargo.toml`, `tauri.conf.json`, `build.rs`, `src/main.rs`, `src/core.rs`, `src/tray.rs`, `capabilities/default.json`, `icons/*`; `.gitignore`.

**Produces:**
- Starts the core (sidecar `binaries/tecla-core`), passing `--demo` when `TECLA_DEMO=1`; relays lines: command `core_send(line)`, event `core-line`; keeps the last `strings` and `state` lines and returns them from `core_snapshot()` so a reloaded window is current at once.
- Tray: tooltip and menu texts from `state.tray`; left click shows the window; closing the window hides it; «Salir» sends `quit`, waits up to 20 s for the core to end, then exits. Single instance (a second launch shows the first window). Start-with-session on/off (commands `autostart_get`, `autostart_set`). `notify` lines become system notifications. `open_path(path)` opens a folder; only paths under `backups.folder` are accepted.
- Core ended unexpectedly or sent a non-JSON line: the window gets `{"type":"core-error","text":…}`, the shell restarts the core up to 3 times, then stays in the error state.
- `cargo test` covers the line relay and the path check with a fake core process.

- [ ] Step 1: write it; `cargo test` green; `cargo build` on the Mac (dev check only) with the Mac build of the core in demo mode as sidecar; the log shows `hello` answered and a `state` relayed. Do not run it without `TECLA_DEMO=1`.
- [ ] Step 2: commit (no build outputs, no `node_modules`, no `target`).

### Task 9: empaquetado, teclado virtual y CI completa

**Files:** `.github/workflows/desktop.yml`; `desktop/src-tauri/tauri.conf.json`; new `desktop/linux/70-tecla.rules`, `desktop/linux/postinst.sh`, `desktop/scripts/*`; new `Tecla/Sources/tecla-uhid/main.swift` (Linux only) and `Tecla/Package.swift`.

**Produces:**
- Linux job: release build of the core with the Swift runtime linked statically; `tecla-uhid` creates a virtual 258A:010C keyboard on `/dev/uhid` (report descriptor with page 0xFF00 usage 1 and feature report 0x06 of 519 bytes) answered by `SimulatedCableKeyboard`; an end-to-end test runs the real core (not demo) against it through hidraw: `state.connection.kind == "cable"`, battery read, lighting save and reread. If `/dev/uhid` cannot be had on the runner the step says so and does not fail the job. Then `.deb`, `.rpm` and AppImage; the udev rule (uaccess for 258A:010C and 3554:FA09 hidraw nodes) installed by `.deb`/`.rpm`; install the `.deb`, launch under Xvfb with `TECLA_DEMO=1`, screenshot, upload installers and screenshots as artifacts.
- Windows job: release build of the core; the Swift runtime DLLs it needs copied next to it; NSIS installer; silent install; launch with `TECLA_DEMO=1`; screenshot; upload.
- Nothing is published: artifacts only.

- [ ] Step 1: write; the controller pushes and iterates on the runs until both jobs are green and the screenshots show the window with the simulated keyboard.

### Task 10: documentación

**Files:** `README.md`, `README.es.md`, `desktop/README.md`.

- [ ] Step 1: a «Windows y Linux (beta)» section: what it does, what is missing compared with the Mac, how to install (SmartScreen notice, udev rule for AppImage), that nobody has yet tried it with a real keyboard on those systems and how to report a result; how to build from source. Plain words; same facts in both READMEs.
- [ ] Step 2: commit.
