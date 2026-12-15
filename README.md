<p align="center">
  <img src="Tecla/Resources/AppIcon-1024.png" width="128" alt="Tecla icon">
</p>

<h1 align="center">Tecla</h1>

<p align="center">
  <b>A native Mac app for your keyboard.</b><br>
  Battery, lighting and per-key colors for AULA keyboards, from the menu bar.<br>
  It also recognizes keyboards from Logitech, Razer, Corsair, Redragon and more.
</p>

<p align="center">
  <a href="../../releases/latest"><img src="https://img.shields.io/github/v/release/Klorenn/TeclaAPP?label=version&color=6f42c1" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-000000?logo=apple" alt="macOS 15 or later">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/SwiftUI-native-0A84FF" alt="SwiftUI">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT License"></a>
</p>

<p align="center">
  <b>English</b> · <a href="README.es.md">Español</a>
</p>

<p align="center">
  <img src="docs/capturas/personalizado.png" width="760" alt="Painting keys in “Custom”">
</p>

Tecla lives in the menu bar. It recognizes the keyboard you plug in. With AULA keyboards it tells you how much battery is left and how long until it's fully charged, and lets you change the lighting and paint each key a different color. Keyboards from other brands are recognized by name, and show their battery when macOS reports it.

For AULA keyboards it's an alternative to the official software (AULA HUB): no browser, no accounts and no network. It's written in Swift and SwiftUI.

> [!NOTE]
> **Unofficial project.** It is not affiliated with or endorsed by AULA, Ajazz or any other keyboard maker. Brand names are trademarks of their owners and are used here only to say which keyboards it works with. Use it at your own risk.

## Windows and Linux beta

The desktop beta supports battery, lighting, per-key colors and backups on the AULA F99 Pro.
Key remapping, macros and backup restoration are unavailable. **No physical keyboard has been
tested on either platform yet.** The rest of this README describes the Mac app.

On Linux and Windows, Tecla detects the built-in keyboard of the Razer Blade laptops OpenRazer
already drives (2016 through 2026, not only the 2020 ones) and lets you choose it alongside an
AULA. **Lighting only.** It opens the control interface, never the one you type on. Close Synapse
first. Tecla can read back brightness, but cannot back up the previous effect or colors. The
per-key map is still the approximate 2020 layout.

| Model | USB ID | Lighting |
|---|---|---|
| Blade 15 Advanced | 1532:0253 | Per key |
| Blade Pro 17 | 1532:0256 | Per key |
| Blade 15 Base (early) | 1532:0255 | Single zone |
| Blade 15 Base (late) | 1532:0268 | Single zone |
| Blade Stealth 13 (early) | 1532:0252 | Single zone |
| Blade Stealth 13 (late) | 1532:0259 | Single zone |
| Book 13 | 1532:026A | Single zone |

[Build from source](desktop/README.md) or use the installer from a successful desktop workflow.
Windows installers are unsigned and may trigger SmartScreen. Linux .deb and .rpm packages
install the permissions rule. For AppImage, use the command in the app or follow the
[udev instructions](desktop/linux/README.md). To report an issue, copy diagnostics from General,
review them and include them with the model, OS version and steps to reproduce.

## What it does

- **Recognizes the keyboard on its own**, through the 2.4G receiver or the USB cable. It shows the model and how it's connected.
  - It recognizes about 70 models from the official AULA catalog (110 device IDs: the cable and the receiver count separately); the ones it can't handle it only names, without opening them.
  - It also names 91 models from Logitech G, Razer, Corsair, SteelSeries, HyperX, Redragon and Royal Kludge, and Keychron and Apple keyboards by brand, without opening them.
- **Battery, always with a time:**
  - **Discharging:** "About 53 h left (approx.)" from the very first moment, using the battery life from each model's manual and adjusted to how you have the lights set. Once it sees the battery drop, it uses what it measures.
  - **Charging:** "Full in about 25 min (approx.)" from the moment you plug in, with a countdown. It learns each model's charging speed.
  - **Alerts:** at 20% and 10%, and "Keyboard charged" when it's full.
  - It keeps a separate history for each keyboard.
- **Lighting** (over the cable or the receiver):
  - all of the keyboard's effects, with their brightness, speed and color, and an on-screen animation of how they'll look;
  - in "Custom", you **paint each key**: click or drag over the drawing, erase, paint all or turn all off;
  - "Apply" saves to the keyboard: over the cable if it's plugged in and, if not, wirelessly through the receiver (**experimental**: it has not been tested on a real keyboard yet). The first time it saves wirelessly, Tecla asks first.
- **Key remapping** (over the cable, base layer only; **experimental**: it has not been tested on a real keyboard yet):
  - **Not in the download yet:** key remapping, macros and restoring a backup are in the source on `main`, but **not** in the current download (1.1.1). They will ship in 1.2, once they have been tested on a real keyboard.
  - click a key on the drawing and choose what it does: another key, a modifier, a media key or a shortcut, with Mac names (⌃ Control, ⌥ Option, ⌘ Command…);
  - changed keys show in blue; "Restore This Key" and "Restore All" bring back what each key did at first;
  - "Apply" makes a backup first, changes only the keys you changed (the base layer is sent whole, with the other keys as just read) and reads them back to check. Fn is never changed. The first time, Tecla asks first.
  - a key can also run one of the keyboard's macros, 1 to 20 times.
- **Macros** (over the cable only; **experimental**: not tested on a real keyboard yet):
  - up to 4 macros, each with a name of 1 to 8 characters and its steps (press and release a key, with the wait after each one in ms);
  - add keys from a list, or **record** them from your Mac's keyboard (Tecla only listens while "Record" is on, and only in its own window);
  - for now the macros take at most **126 bytes** in all, until a real keyboard shows the rest of its macro memory is safe to use;
  - only the last macro can be removed, and not while a key uses it. "Apply" makes a backup first and reads the macros back to check. The first time, Tecla asks first.
- **5 languages:** English, Español, Português, 简体中文 and 日本語.
- **Appearance:** System, Light or Dark.
- Language and appearance are chosen the first time you open the app, and can be changed later in Settings › General.
- **Backups** of the keyboard's configuration: automatic over the receiver, and before every save. They are never deleted.
- **Restore** a backup's keys and macros over the cable ("Restore…" in Backups; **experimental**: not tested on a real keyboard yet). It says how many keys would change, makes a backup first, and lists the keys it left as they were. Lighting is not restored.
- **Diagnostics:** shows every frame sent (→) and received (←).

## Screenshots

<table>
  <tr>
    <td align="center"><img src="docs/capturas/iluminacion-iso.png" width="420" alt="Lighting, light mode"><br><sub>Animated effects on the keyboard drawing</sub></td>
    <td align="center"><img src="docs/capturas/iluminacion-iso-oscuro.png" width="420" alt="Lighting, dark mode"><br><sub>Dark mode</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/capturas/iluminacion-cable.png" width="420" alt="Saving over the cable"><br><sub>"Apply" saves over the cable, with a backup and verification</sub></td>
    <td align="center"><img src="docs/capturas/iluminacion-ansi.png" width="420" alt="ANSI layout"><br><sub>ANSI or ISO drawing, with your Mac's letters</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/capturas/teclas.png" width="420" alt="Remapping keys"><br><sub>Remapping a key over the cable (experimental)</sub></td>
    <td align="center"><img src="docs/capturas/macros.png" width="420" alt="Editing a macro"><br><sub>Editing a macro over the cable (experimental)</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/capturas/bateria-cargando.png" width="240" alt="Battery charging"><br><sub>Charging countdown</sub></td>
    <td align="center"><img src="docs/capturas/bateria-descargando.png" width="240" alt="Battery discharging"><br><sub>Time remaining</sub></td>
  </tr>
</table>

## Install

> [!IMPORTANT]
> The download is version **1.1.1**. It does **not** include key remapping, macros or restoring a backup: those are only in the source on `main` (see [Build](#build)) and will ship in **1.2**, once they have been tested on a real keyboard.

1. Download `Tecla.zip` from the [latest release](../../releases/latest), unzip it and drag **Tecla.app** to **Applications**.
2. The first time, open the app with **right-click → Open**, because it isn't notarized by Apple. If macOS won't let you, run:
   ```sh
   xattr -dr com.apple.quarantine /Applications/Tecla.app
   ```
3. Grant Tecla **Input Monitoring** in System Settings › Privacy & Security › Input Monitoring. The menu has a button that takes you there.

It requires **macOS 15** or later.

## Keyboards

Tecla does the most with AULA keyboards. Keyboards from other brands are recognized and show their battery when macOS reports it; their lighting is not supported yet.

### AULA

| What | Models |
|---|---|
| Recognizes the name (through IOKit, without opening it) | About 70 models from the AULA catalog (110 device IDs) |
| Reads model, battery and lighting (2.4G receiver and cable) | AULA F75, F87, F87 Pro, F99, F99 Pro, H108 |
| Saves lighting and paints keys (over the cable; over the receiver, **experimental**) | AULA F75, F87, F87 Pro, F99, F99 Pro |
| Remaps keys, base layer only (over the cable only; **experimental**, not tested on a real keyboard yet) | AULA F75, F87, F87 Pro, F99, F99 Pro |
| Macros: up to 4, 126 bytes for now (over the cable only; **experimental**, not tested on a real keyboard yet) | AULA F75, F87, F87 Pro, F99, F99 Pro |
| Restores keys and macros from a backup (over the cable only; **experimental**, not tested on a real keyboard yet) | AULA F75, F87, F87 Pro, F99, F99 Pro |

It has been tested with a real **AULA F99 Pro** and a real **AULA F75**, except the rows marked experimental.

### Other brands

Tecla also recognizes keyboards of other brands, without opening them: Logitech G, Razer, Corsair, SteelSeries, HyperX, Keychron, Redragon, Royal Kludge, Apple, and Akko, Epomaker or MonsGeek when the product name says so. Any other keyboard shows with the name macOS gives it. Without an AULA receiver or cable, the header shows the first one («Logitech G915 · Bluetooth»), and Information lists them all.

| What | Keyboards |
|---|---|
| Battery from macOS (IORegistry, nothing opened) | Apple keyboards, and Bluetooth keyboards that give their battery to macOS |
| Battery over Logitech HID++ 2.0 (read only, experimental, **off by default**) | G915 and G915 TKL on the cable, and through their LIGHTSPEED receiver |
| Lighting | AULA only, for now |

The battery from macOS opens nothing and is always on. The Logitech HID++ read sends frames to the keyboard, has not been tested on real hardware, and is off by default. To turn it on, run this and then reopen Tecla:

```
defaults write local.tecla.Tecla bateriaLogitechExperimental -bool YES
```

Details, the HID++ frames Tecla may send, and what the research found for each brand: [`docs/otras-marcas.md`](docs/otras-marcas.md) (Spanish).

## How it works

### Parts

```mermaid
flowchart LR
    App["TeclaApp<br/>menu bar and window"] --> Kit["TeclaKit<br/>logic and tests"]
    CLI["tecla<br/>terminal"] --> Kit
    Kit --> Gate{"Byte-by-byte<br/>gates"}
    Gate -- "report 0x13 · 20 bytes" --> Rx["2.4G receiver<br/>3554:FA09"]
    Gate -- "feature 0x06 · 520 bytes" --> USB["USB cable<br/>258A:010C"]
    Rx -.-> Kb[("AULA keyboard")]
    USB -.-> Kb
```

```
Tecla/
  Sources/TeclaKit/   the logic, with no UI and fully tested
    Protocol/         receiver frames (20-byte report 0x13)
    Cable/            cable frames (520-byte report 0x06), writes with verification
    Safety/           the gates: only frames with the exact shape get through
    Session/          conversation with the keyboard (FIFO queue, timing, retries)
    Battery/          per-keyboard history, charge and discharge estimates, alerts
    Backup/           copies in ~/Library/Application Support/Tecla/Backups
    Catalog/          catalog of AULA models and of other brands' keyboards
    HIDPP/            Logitech HID++ 2.0 battery, read only, behind its own gate
    Presentation/     text, keyboard drawing, effects simulator
    System/           IOKit: HID devices, permission, idle keyboard
  Sources/TeclaApp/   the SwiftUI app (menu bar and settings window)
  Sources/tecla/      terminal tool for testing
docs/                 protocol, design, catalog and screenshots
```

### How it talks to the keyboard

Tecla uses IOKit HID. It never opens a device in exclusive mode, so the keyboard keeps typing normally.

**2.4G receiver** (Compx, `3554:FA09`, vendor interface FF02/2): 20-byte 0x13 output and input reports with a checksum.
- `0x05`: identity (model code and firmware).
- `0x4A`: battery.
- `0x41`–`0x49`: block reads (key map, colors, macros, lighting, palettes), for the backups and for saving.
- `0x88`: live color preview, which is never saved.
- The keyboard also sends `0x0A` notifications; one of them carries the battery.
- Writes: `0x04` lighting (10 chunks), `0x09` palettes (37 chunks) and `0x02` per-key colors (37 chunks), the same frames the official HUB sends, in the same order and at the same pace (**experimental**); afterwards Tecla reads the blocks back and compares them. **Nothing else:** no key map (`0x01`) and no macros (`0x03`). The key map is only read (`0x41`, layer 0) to know which key each color lights.

**USB cable** (`258A:010C`, vendor interface FF00/1): 520-byte 0x06 *feature reports*. Each command is a SET followed by a GET.
- Reads: `0x82` identity, `0x87` battery, `0x84` lighting, `0x8A` palette, `0x83` key map, `0x86` per-key colors and `0x85` macros.
- Writes: `0x04` lighting, `0x0A` palette, `0x06` per-key colors, `0x03` key map, base layer only, and `0x05` macros (both **experimental**; see [docs/protocolo-cable-teclas-macros.md](docs/protocolo-cable-teclas-macros.md), in Spanish). **Nothing else.**

The protocol is documented in [docs/protocolo-cable-hub.md](docs/protocolo-cable-hub.md), [docs/protocolo-receptor-escritura.md](docs/protocolo-receptor-escritura.md) and [docs/colores-por-tecla.md](docs/colores-por-tecla.md) (in Spanish). It was worked out by reading the official software and checking it against real keyboards.

### Safety: how it avoids damaging the keyboard

- **Byte-by-byte gates:** `SafetyGate` (receiver) and `CableSafetyGate` (cable) only let through frames with an exact, known shape. Any other is rejected before it reaches the keyboard. There is no way to write firmware, nor the key map or macros over the receiver.
- **Identified models only:** over the cable or the receiver, it only writes to the models in the list, and only after identifying them on that same connection. With both connected, it saves over the cable.
- **Backup, write and read back.** This is what a save with "Apply" looks like:

```mermaid
sequenceDiagram
    participant U as You
    participant T as Tecla
    participant K as Keyboard
    U->>T: Apply
    T->>T: Are you typing? Wait for the keyboard to be idle
    T->>K: read the lighting, the palette and the colors
    K-->>T: current blocks
    T->>T: save a copy in Backups/
    T->>K: write only what changes
    T->>K: read again
    K-->>T: new blocks
    T->>T: compare byte by byte
    T-->>U: "Saved and verified"
```

  If anything doesn't match, it tells you and keeps the backup; it doesn't restore anything on its own. If there's nothing to change, it sends nothing.
- **Wirelessly (experimental, not yet tested on a real keyboard), the same as the official software:** over the receiver, Tecla sends what the official software sends: the same 14-byte chunks, in the same order, one every 50 ms, each of them once. It doesn't wait for the keyboard's replies and never sends a chunk again. A block that has started is sent whole, unless sending a chunk itself fails (the receiver or the keyboard is gone, for instance), which stops the official software too. Then it waits half a second, reads it back and compares; if it doesn't match, it warns "not confirmed". While saving, the preview stops and nothing else is sent over the receiver; don't type for those few seconds. If you quit Tecla during a save, it starts no new block and waits for the one on its way before closing.
- **Never while you type:** it waits for the keyboard to be idle before starting a save. Caps Lock doesn't count as a pressed key.
- **No network:** nothing leaves the Mac.

### Battery

- With the **receiver**, the percentage arrives live.
- Over the **cable**, the firmware leaves the percentage and charging state frozen at the value from the moment you plug it in. It only measures again if you unplug it and plug it back in. That's why:
  - the charging time is a **countdown from the moment you plug in**, using each model's speed: about 4 min per 1% on the F75 and about 6 min on the F99 Pro;
  - each time you plug it in again, Tecla learns the real speed.
- **The time remaining** shows up from the start using the manual's battery life, adjusted to your lights:
  - F99 Pro: about 53 h with lights and 400 h without;
  - F75: about 17.5 h with lights and 266 h without.

  Once the battery drops by at least 5% over six hours, it uses what it has measured.

### Painting keys

The keyboard stores 126 colors, one per **index**, in three planes (R, G and B, 378 bytes). Which key each index is, the keyboard itself says: Tecla reads its key map (`0x83`) and translates each HID code to the key in the drawing.

- The bottom row is assigned **by position**, because the keyboard uses the PC order (Ctrl, Win, Alt) and the drawing the Mac one (⌃ ⌥ ⌘).
- The backslash is resolved according to the layout, ANSI or ISO.
- The layout and the letters in the drawing come from the Mac's keyboard settings, and can be chosen by hand.

## Build

```sh
cd Tecla
swift build                 # app, TeclaKit and the `tecla` tool
swift test                  # tests
./scripts/bundle-app.sh     # creates build/Tecla.app
open build/Tecla.app
```

A build from `main` calls itself **1.2.0**, so it is never mistaken for the published 1.1.1.

`bundle-app.sh` signs with the stable requirement `designated => identifier "local.tecla.Tecla"`, so the Input Monitoring permission survives rebuilds. Don't sign other programs with that identifier: they would inherit the permission.

The terminal tool:

```
tecla list               connected receivers and cables (opens nothing)
tecla listen [seconds]   prints every 0x13 frame that arrives; sends nothing
tecla detect             model code and firmware
tecla battery            battery
tecla dump <block>       dumps keymap, perKeyRGB, macros, lighting or palettes
tecla backup             copies all the blocks
```

## Files it uses

Everything is in `~/Library/Application Support/Tecla/`:

| File | What it is |
|---|---|
| `Backups/` | Copies of the configuration; never deleted. |
| `Referencias/` | The original key map of each keyboard model (`keymap-0-<model code>.bin`): the base layer as Tecla first read it, by cable or through the receiver, written once and never overwritten. It is each key's "Original" in Keys, what "Restore This Key" and "Restore All" put back, and which key each color lights. To reset it: quit Tecla, delete the file, and plug the keyboard in again. |
| `bateria.json` | Battery history per keyboard and learned charging speeds. |
| `estado.txt` | Current state as text, useful for diagnosing. |

More technical details in [Tecla/README.md](Tecla/README.md).

## License

[MIT](LICENSE).
