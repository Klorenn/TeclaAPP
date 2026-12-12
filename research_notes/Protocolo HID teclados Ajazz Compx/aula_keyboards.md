# AULA keyboards (incl. Epomaker x AULA): model catalog, USB IDs and configuration protocols (as of 2026-12-12)

Method: GitHub code and repo search (via `gh`), raw source files and docs read as text only, plus web search and fetches of aulastar.com and retailer pages. No device was touched and no downloaded code was run. GitHub links use `blob/HEAD`. Most of the protocol material comes from small community projects active in Sept to Dec 2026. Their hardware-verification status is noted per claim.

Bottom line for the user's device: **3554:FA09 ("Compx", "2.4G Wireless Receiver") is a generic CompX 2.4 GHz receiver.** Several AULA models in the Sinowealth "BYCOMBO4/G5KB" family use it: F75, F75 Pro, F87, F87 Pro, F99, F99 Pro, H108 and probably F108. So do keyboards from MCHOSE, LEOBOG, Lingbao and others. The exact model can't be told from VID/PID. Every serious project identifies it by sending the identity command `13 05 01 00 …` on the FF02/0x13 channel and matching the 6-byte "Psd" model code it returns. The user's descriptors (FF02, report 0x13, 19 bytes in and out; FF04, feature report 0x06, 7 bytes) match the published descriptor of this receiver byte for byte.

---

## Q1. Which open-source projects support AULA keyboards, and what are the exact command bytes?

### Takeaway
At least a dozen community projects (late 2026) cover AULA boards, across five unrelated protocol families. For the user's receiver (3554:FA09, FF02/0x13), the best-documented source is **bakiakyol/aula-f75-hub**. It covers keymap, per-key RGB, macros, LED block, palettes, real-time lighting and battery, has a macOS port in testing, and was decompiled from the official `OemDrv.exe` and checked on a real F75. keylux, JavaProgswing/aula-f75 and several battery-monitor projects add to it. Writing configuration over the 2.4 GHz link is known to have bricked an F75 until it was reflashed. The safer projects write only over USB (258A:010C, 520-byte feature report 0x06).

### Cited findings

**A. CompX 2.4 GHz receiver protocol (3554:FA09, interface 1, usage page 0xFF02, report 0x13, 19 data bytes). This is the user's channel.**

- Raw descriptor of the FF02 collection: `06 02 FF 09 02 A1 01 85 13 09 02 15 00 26 FF 00 75 08 95 13 81 00 09 02 15 00 26 FF 00 75 08 95 13 91 00 C0` (report 0x13, 19-byte input and 19-byte output). The FF04 collection is `85 06 95 07 B1 02`, a 7-byte feature report 0x06. The dongle also exposes keyboard, mouse, system control and consumer collections. — [JavaProgswing/aula-f75 TECHNICAL.md](https://github.com/JavaProgswing/aula-f75/blob/HEAD/TECHNICAL.md)
- Frame format (aula-f75-hub, from the decompiled official app class `CDev3632`): `[0] 0x13, [1] command (read = write | 0x40), [2] packet count (bit 7 set in a reply = error), [3] packet index, [4] (sub << 4) | payload_length (≤14), [5..18] payload, [19] sum([0..18]) & 0xFF`. Writes are split into 14-byte chunks and the keyboard echoes every packet as an ACK. "Commands with bit 7 set, and 0x06, get no reply." The official app waits about 15 ms between packets. A read is `[0x13, cmd|0x40, 1, 0, sub<<4, 0…, sum]`, and the reply arrives as several packets that have to be reassembled by index and retried, because packets get lost. — [aula-f75-hub docs/protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/HEAD/docs/protocol.md)
- Command table (aula-f75-hub, F75):
  - `0x01` write / `0x41` read: keymap, 504 bytes, sub = layer (0 base, 1 Fn, 2 and 3 empty)
  - `0x02` / `0x42`: per-key RGB, 378 bytes, planar R[126] G[126] B[126]
  - `0x03` / `0x43`: macro storage, 512-byte blocks
  - `0x04` / `0x44`: LED config block, 128 bytes
  - `0x06`: factory reset (untested)
  - `0x07`: probably battery or link status
  - `0x09` / `0x49`: effect palettes, 490 bytes
  - `0x0A` / `0x4A`: "Profile" according to the app. The reply `64 01` probably starts with battery % (read 100 while the gauge showed 10/10; lower charge unconfirmed).
  - `0x88`: real-time lighting, not acknowledged and not stored
  - `0x8E`: light-bar music data (untested)

  — [aula-f75-hub docs/protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/HEAD/docs/protocol.md)
- LED config block (0x44, 128 bytes, F75): offset 10 = hardware effect number, 15 = Windows key lock, 18 = side-light mode, 24 = sleep timer in units of 30 s (0 = off), 26 = knob mode, 27 = OS mode (0 Windows, 1 Android, 2 Mac), 58 + 2·(hw−1) = `[brightness 0-9, (speed 0-4 << 4) | color]`, 126-127 = signature `5A A5`. Colors: 0 red … 6 white, 7 multicolor. Effect 32 is the custom per-key table and updates live. — [aula-f75-hub docs/protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/HEAD/docs/protocol.md)
- Keymap entry, 4 bytes `[type, modifier_bits, ?, HID_usage]`: type 0x00 plain key (modifier bits 01 LCtrl … 80 RWin), 0x07 special function (e.g. `07 00 00 04`), 0x08 Fn functions (e.g. `08 03 01 00` brightness up), 0x0D the Fn key, `03 mode count idx` a macro (mode 1 = N times, 2 = while held, 4 = until any key), `02 00 hi lo` a consumer usage. — [aula-f75-hub docs/protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/HEAD/docs/protocol.md)
- Macro store (block 0 of 0x03/0x43, 512 bytes): the header is `[address u16 LE, size u16 LE]` per macro. Each macro is `[name length][name][events]`, and each event is `[(kind<<4) | delay bits 19..16 | 0x80 if release, delay 15..8, delay 7..0, code]`. Kinds: 0 key, 1 modifier, 2 mouse button, 3/4 mouse X/Y, 5 wheel. The firmware overwrites bytes 126-127 with `5A A5`. — [aula-f75-hub docs/protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/HEAD/docs/protocol.md)
- Real-time lighting `0x88` (hardware-verified over the 2.4G dongle): sub 2 = `R G B`, the whole board in one color. Sub 1 = groups of `R G B count index…`, at most 200 bytes, per-key. The board reverts to its own effect after about 1.5-2 s without frames. Packets need a gap of at least 5 ms to play smoothly (2-3 ms loses frames). — [aula-f75-hub docs/protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/HEAD/docs/protocol.md)
- keylux decoded the same 2.4G frame from a USBPcap capture of the official "AULA F75 v2.0" driver: `byte 4 = 16 + payload length`, checksum = sum of bytes 0..18 mod 256, which held on "732 of 732" captured packets. Examples:
  - `13 88 01 00 15 00 ff ff 01 37 00.. e7`: LED 0x37 = cyan
  - `13 88 01 00 16 00 00 ff 02 24 2a 00.. 01`: LEDs 0x24 and 0x2a = blue

  Animation runs at about 46-47 ms per message (about 21 FPS). — [SibteProf/keylux docs/PROTOCOL.md](https://github.com/SibteProf/keylux/blob/HEAD/docs/PROTOCOL.md)
- keylux on the FF04 collection: "`Col06` is a trap. It uses the same report ID as the wired protocol (`0x06`)… every read returns the same constant, `06 84 02 00 e5 00 46 29 bd`. It is a status report, not a colour pipe." — [keylux docs/PROTOCOL.md](https://github.com/SibteProf/keylux/blob/HEAD/docs/PROTOCOL.md). JavaProgswing records a different FF04 default, `06 00 02 64 64 64 A9 3E`, and only guesses at its meaning ("lighting mode?"). Unverified. — [JavaProgswing/aula-f75 protocol.py](https://github.com/JavaProgswing/aula-f75/blob/HEAD/protocol.py)
- **Identity and model code (0x05):** request `13 05 01 00 00 … 00 19`, battery request `13 4A 01 00 00 … 00 5E`. The battery reply is `13 4A 01 00 xx LL SS …`, with LL = percent and a high nibble of SS = 1 meaning charging. The model reply is `13 05 01 00 xx C C C C C C`, "six bytes that name a model". Some firmware sets the top bit of the echoed command. "A request may wake a dozing keyboard", so poll at most every 5 minutes. — [qu1ncky/BatteryTray src/providers/aula_mchose.rs](https://github.com/qu1ncky/BatteryTray/blob/HEAD/src/providers/aula_mchose.rs)
- Captured CompX frames (Rust tests, from a Windows 11 capture of a 前行者 GS98 on 3554:FA09):
  - online query `13 07 01 00 … 1B`; reply `13 07 01 00 01 01 … 1D` (online) or `… 01 00 … 1C` (offline)
  - battery `13 4a 01 00 02 5f 01 … c0` = 95%, not charging
  - `13 4a 01 00 02 64 10 … d4` = 100%, charging

  Charging byte values: 0x01 = not charging, 0x02 or 0x10 = charging. The code skips a query while any key is held, because "the firmware may drop a key-up while answering 0x4A". — [Renly1994/xiaotang-daozai compx_keyboard.rs](https://github.com/Renly1994/xiaotang-daozai/blob/HEAD/src/bt/usb_battery_protocols/compx_keyboard.rs)
- AULA F99 and F99 Pro on 3554:FA09 (contributor captures, not re-verified by that project). The project sends only the session-open frame `13 05 01`. It deliberately does not send `13 4A`, which got no answer on that board. Battery comes from unsolicited `13 0A` pushes: `[6]` = %, `[7] & 0x10` = charging. Captures:
  - ACK `13 05 01 00 0A 03 00 00 00 00 A4 01 … CB` (model 0x00A4 = F99)
  - `13 0A 01 00 04 05 49 01 … 71` = 73%, discharging
  - `13 0A 01 00 04 05 50 10 … 87` = 80%, charging

  The real F99 Pro ACK carries `03 00 00 00 01 58` (model 0x0158). — [evren-oct/vigil-watt docs/hardware/brands/aula.md](https://github.com/evren-oct/vigil-watt/blob/HEAD/docs/hardware/brands/aula.md)
- Model-code parser: ACK frame `13 05 01 00 0A 03 00 00 00 <modelHi> <modelLo> 01 …`. "Windows' ReadInput buffer sometimes includes the report ID prefix", so offsets 0 and 1 are both tried. — [vigil-watt CompxSessionAck.cs](https://github.com/evren-oct/vigil-watt/blob/HEAD/src/VigilWatt.Core/Plugins/Compx/CompxSessionAck.cs)
- JavaProgswing/aula-f75 (F75, firmware v10.3) reports this command map:
  - `0x05` device info
  - `0x41`/`0x42`/`0x43` "keymap layers 1/2/3" (36/27/37 pages)
  - `0x44` lighting (10 pages)
  - `0x49` "per-key RGB" (35 pages)
  - `0x81` write keymap page, echoed back
  - `0xFD` "commit RAM → flash"
  - `0x0A` spontaneous heartbeat, e.g. `13 0A 01 00 04 07 00 … 29`
  - `0xFC`/`0xFE` unknown

  It says keymap write was "CONFIRMED (tested ESC->F13->ESC)". — [JavaProgswing/aula-f75 README](https://github.com/JavaProgswing/aula-f75/blob/HEAD/README.md). **Conflict:** aula-f75-hub's labels fit the page counts exactly (504/14 = 36 keymap, 378/14 = 27 per-key RGB, 512/14 → 37 macros, 128/14 → 10 LED, 490/14 = 35 palettes). So JavaProgswing's 0x42/0x43/0x49 labels look wrong. Its `0xFD` commit and `0x81` write semantics are not confirmed by any other source. aula-f75-hub writes keymap with `0x01`.
- **Safety:**
  - aula-f75-hub: "Settings are only written over the USB cable… a radio write is known to have left another F75 unable to type until its firmware was reflashed." On 2.4G and Bluetooth: "Read ✅ everything; Write ❌ by design; ✅ live animations". — [aula-f75-hub README](https://github.com/bakiakyol/aula-f75-hub/blob/HEAD/README.md)
  - keylux: writing the wired config block through the receiver's `0x04` "stopped the keyboard typing; recovery took a firmware reflash". The wired and wireless 128-byte blocks differ in 8 bytes; byte 14 is `01` on wireless and `00` on wired. Its rules: "Never brute-force write commands" (wired commands `0x81`, `0x88`, `0x89`, `0x9d`–`0xa2` return 8051 firmware code) and "Never write a config block you have not read back first." — [keylux docs/PROTOCOL.md](https://github.com/SibteProf/keylux/blob/HEAD/docs/PROTOCOL.md)
- Bluetooth (F75, 3554:FA07) carries the same 0x13 channel, but multi-packet replies lose packets. On macOS, "settings can't be read over Bluetooth… use the dongle". On the 2.4G dongle, the macOS port passed 19 of 21 checks on macOS 27 (Apple silicon). It needs the **Input Monitoring** permission and uses hidapi. — [aula-f75-hub docs/macos.md (port-macos branch)](https://github.com/bakiakyol/aula-f75-hub/blob/port-macos/docs/macos.md)

**B. Wired Sinowealth protocol (258A:010C, usage page 0xFF00, 520-byte feature report ID 0x06), same family**

- Frame: `[0] 06 [1] command (high bit = read) [2] sub/layer [3] 0 [4] total packages [5] index [6..7] length LE (≤512) [8..] payload`. Commands:
  - `0x03`/`0x83` key matrix per layer
  - `0x04`/`0x84` lighting and settings page
  - `0x05`/`0x85` macros
  - `0x06`/`0x86` "game mode table" (other projects: per-key colours)
  - `0x0a`/`0x8a` per-key RGB or effect palette
  - `0x11` factory reset
  - `0x82` identity (parameter 1 returns the model string)
  - `0x87` battery

  The right hidraw node is the one whose descriptor declares a 519-byte feature report. — [thought-train/AulaSofwareLinux README](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/README.md)
- Native macOS Swift app (hb-109/aula-studio): "A query (`06 82 01 00 01 00 06`) returns the model (`0xCD` = F75)". It uses direct mode `06 08 …` and needs Input Monitoring. — [hb-109/aula-studio README](https://github.com/hb-109/aula-studio/blob/HEAD/README.md)
- OpenRGB master has `SinowealthKeyboard10c` ("Sinowealth Keyboards with PID 010C"). Direct mode is a feature report with header `buf[0]=0x06, buf[1]=0x08, buf[4]=0x01, buf[6]=0x7A, buf[7]=0x01`, followed by RGB triplets from `buf[8]`. Model map: `0xCD` "AULA F75", `0xA4` "AULA F99", `0x0B` "AULA F87 Pro", `0xA3` LEOBOG Hi75C Pro, `0xBE` Kreo Swarm, `0x20`/`0x05` Redragon K686 Eisa Pro. Commits: F87 Pro 2025-11-30, F75 layout fix 2025-12-10. — [OpenRGB SinowealthKeyboard10cController.cpp](https://github.com/CalcProgrammer1/OpenRGB/blob/HEAD/Controllers/SinowealthController/SinowealthKeyboard10cController/SinowealthKeyboard10cController.cpp); [SinowealthKeyboard10cDevices.cpp](https://github.com/CalcProgrammer1/OpenRGB/blob/HEAD/Controllers/SinowealthController/SinowealthKeyboard10cController/SinowealthKeyboard10cDevices.cpp); related issues [#5166 F99](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/5166), [#4232 F75](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/4232), [MR !3062](https://gitlab.com/CalcProgrammer1/OpenRGB/-/merge_requests/3062)
- aula-f75-hub wired commands (verified): lighting `0x84`/`0x04` (128 bytes, `5a a5`), keymap `0x83`, palettes `0x8a`/`0x0a` (490 bytes), per-key `0x86`/`0x06` (378 bytes), real-time header `06 08 00 00 01 00 7a 01`. "`0x88`, `0x8b`, `0x8e`, `0x91` return firmware code and are never sent." — [aula-f75-hub docs/protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/HEAD/docs/protocol.md)
- open-aula's F75 section ("SinoWealth BYCOMBO4 / CDevG5KB", from `OemDrv.exe`): `KB.ini` `Fw=24` selects `CDevG5KB`. In Chrome on macOS, `receiveFeatureReport(6)` includes the report-ID byte (`06 84 00 …`). Key entry `00 mods hid hid2`; Fn = `0D 00 00 00`; knob = `07 00 00 1D`. — [paulcoding810/open-aula web/PROTOCOL.md](https://github.com/paulcoding810/open-aula/blob/HEAD/web/PROTOCOL.md)

**C. Other AULA protocol families (not the user's receiver)**

- **Sonix "aula04" (S75 Pro, also F108 Pro, F98 Pro, L99, F75 Max):** USB 0C45:800A, 64-byte feature reports. Control command `04 <op> <b2> 00 00 00 00 00 <count lo> <count hi>`. Ops:
  - `18` begin, `02` end/save, `f0` apply
  - `13` lighting, `17` settings, `28` clock
  - `11`/`27` keymap base/Fn
  - `23` per-key, `19`+`15` macros, `72` screen

  Over 2.4 GHz (05AC:024F MI_03): 32-byte `cmd len seq data[28] checksum`, with `20` (len 1) = battery query (reply byte 3 = percent). — [open-aula web/PROTOCOL.md](https://github.com/paulcoding810/open-aula/blob/HEAD/web/PROTOCOL.md)
- **Sonix "AA" (F87 Pro Sonix variant):** USB 38A6:2710-2713 and 0C45:8803; dongles 0C45:FEFC (FF80) and 0C45:FEFE (FF60). Packet `AA cmd len offLo offHi o5 o6 o7 data`. `10` device info, `11`/`21` settings, `12`/`22` keymap, `13`/`23` lighting, `14`/`24` per-key, `15`/`25` macros, `00` save, `AA 0F FF` factory reset. — [open-aula web/PROTOCOL.md](https://github.com/paulcoding810/open-aula/blob/HEAD/web/PROTOCOL.md)
- AULA F87ProV2 receiver battery (0C45:FEFE, product "AULA F87ProV2D Dongle", FF60:0061, 32-byte): request `00 AA 10 18 00 …`, reply `55 10 18 00 …` with the percentage in [25]. The F108 Pro family on 05AC:024F uses a `20 01` query, percent at reply[3]. — [wushuai0802/myfinder-device-battery aula_keyboard.py](https://github.com/wushuai0802/myfinder-device-battery/blob/HEAD/engine/providers/aula_keyboard.py)
- **ByteTech HE (HERO 68/84 HE etc., 372E):** UUID query `09 82 01 00 01 00 06 …` (last byte `6C`) and battery `09 87 00 00 01 00 00 …` (last byte `6E`) on FF60/0061, report 09, with 0x66-framed wireless fragments. — [vigil-watt aula.md](https://github.com/evren-oct/vigil-watt/blob/HEAD/docs/hardware/brands/aula.md). Full WebHID configurator: [shizunavn/OpenAula](https://github.com/shizunavn/OpenAula) (Apache-2.0, pushed 2026-12-06).
- **XSYD `0x5C` (WIN 68 HE MAX):** frame `5C LEN OP CK payload`, with `CK = (0x35 + 0x5C + LEN + OP + payload[LEN-1]) & 0xFF`. — [OpenAula docs/xsyd-protocol.md](https://github.com/shizunavn/OpenAula/blob/HEAD/docs/xsyd-protocol.md)

**D. Project list (all unofficial)**

- **CompX/Sinowealth family:**
  - bakiakyol/aula-f75-hub: MIT, Linux stable, macOS/Windows branches. [repo](https://github.com/bakiakyol/aula-f75-hub)
  - SibteProf/keylux: Apache-2.0, F75 per-key RGB. [repo](https://github.com/SibteProf/keylux)
  - JavaProgswing/aula-f75: Python, F75 dongle. [repo](https://github.com/JavaProgswing/aula-f75)
  - thought-train/AulaSofwareLinux: Rust, multi-model via KB.ini. [repo](https://github.com/thought-train/AulaSofwareLinux)
  - Dahuum/aula-studio: Rust/Tauri, Linux/Windows/macOS builds, wired F75 only, "wireless configuration Unavailable". [repo](https://github.com/Dahuum/aula-studio)
  - hb-109/aula-studio: native macOS Swift, F75 Pro and S75 Pro wired. [repo](https://github.com/hb-109/aula-studio)
  - whiskey00/lumen75, cloudglides/aula-f75-linux-drivers, trenbolone1122/aula-f75-linux: cited as sources in the aula-f75-hub README. [README](https://github.com/bakiakyol/aula-f75-hub/blob/HEAD/README.md)
  - OpenRGB (wired direct mode only).
- **Multi-family WebHID or desktop apps:**
  - paulcoding810/open-aula. [repo](https://github.com/paulcoding810/open-aula)
  - ggottes/AulaBridge (early development; about 36 models catalogued). [repo](https://github.com/ggottes/AulaBridge)
  - livvaa/AulaToolkit (Windows; S75 Pro tested, F75 "recognised, not yet tested"). [repo](https://github.com/livvaa/AulaToolkit)
  - zjncn/aula-keyboard-tool (F98 Pro, 0C45:800A). [repo](https://github.com/zjncn/aula-keyboard-tool)
  - MizProject/atrium (WIN 60 HE 2E3C:C365). [repo](https://github.com/MizProject/atrium)
- **Battery monitors that handle 3554:FA09:** qu1ncky/BatteryTray, evren-oct/vigil-watt, Renly1994/xiaotang-daozai, HeyOkay/HaloBattery, krisgfx9 and ferloom Wireless-Device-Battery-Monitor, brhnshn/AulaTray. AulaTray: "Dongle (Wireless24G)… 20-byte proprietary query packet (`0x13, 0x4A`)". Its wired battery read is described as "Sinowealth Feature Report (`0x06, 0x84`)". — [AulaTray CONTEXT.md](https://github.com/brhnshn/AulaTray/blob/HEAD/CONTEXT.md)

### Inferences
- For a macOS app on 3554:FA09, a workable stack is IOKit HID (or hidapi): open the FF02/0x13 collection, frame the 20-byte packets with a sum8 checksum, identify the model with `0x05`, read battery with `0x4A` and/or by listening for `0x0A` pushes, read config with `0x41`/`0x42`/`0x43`/`0x44`/`0x49`, and do live RGB with `0x88`. Persistent writes over 2.4G are the risky part. The safest design follows aula-f75-hub and keylux: write config only over USB (258A:010C feature report 0x06), and over the dongle only stream volatile `0x88` frames.
- The keyboard MCU is very likely a Sinowealth 8051-class chip, because wired commands return "8051 code". JavaProgswing's guess of "STM32 or Nordic nRF52" is speculation and the 8051 evidence contradicts it.

### Gaps
- No source has decoded a wireless (0x13) readback-validated persistent write path for the LED block. JavaProgswing's 0x81/0xFD keymap write claim stands alone.
- The exact meaning of `0x0A` push bytes `[4..7]` differs between the F75 heartbeat (`04 07 00 00`) and the F99 battery pushes (`04 05 49 01`). Not resolved.
- What the 7-byte FF04 feature report 0x06 means is not established; two sources show different constants.

---

## Q2. What VID/PID pairs do AULA keyboards and dongles use? Does any use 0x3554/0xFA09?

### Takeaway
Yes. **3554:FA09 is the official 2.4G receiver for the whole AULA "BYCOMBO4/G5KB" Sinowealth family** (wired 258A:010C, Bluetooth 3554:FA07 on the F75). It is confirmed in the official KB.ini files for the F75, F87, F87 Pro, F99, F99 Pro and H108. Other brands share it, so the model has to come from the 0x05 identity reply. Other AULA lines use Sonix (0C45:800A, 0C45:FEFC/FEFE, 05AC:024F), ByteTech (372E), XSYD (1CA2/1C4F), 1CA5, 2E3C or 38A6 IDs.

### Cited findings

**Model catalog (keyboards)**

| Model | Wired | 2.4G receiver | BT | Chip/family | Source |
|---|---|---|---|---|---|
| F75 (incl. Epomaker x AULA F75) | 258A:010C | **3554:FA09** | 3554:FA07 | Sinowealth "BYCOMBO4"/CDevG5KB (Fw=24) + CompX RX | [aula-f75-hub protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/HEAD/docs/protocol.md); [AulaSofwareLinux f75 device.ini](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/assets/devices/f75-fr/device.ini) |
| F75 Pro | 258A:010C | 3554:FA09 | ? | same (uses "AULA F75 Setup v2.0" driver) | [AulaBridge SUPPORTED.md](https://github.com/ggottes/AulaBridge/blob/HEAD/docs/SUPPORTED.md); [hb-109/aula-studio](https://github.com/hb-109/aula-studio/blob/HEAD/README.md) |
| F87 | 258A:010C | 3554:FA09 | ? | same | [AulaSofwareLinux f87-1 device.ini](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/assets/devices/f87-1/device.ini) |
| F87 Pro | 258A:010C | 3554:FA09 | ? | same | [f87-pro device.ini](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/assets/devices/f87-pro-f87pro/device.ini) |
| F87 Pro Wired | 258A:010C | none (VID_Wireless=0) | – | same | [f87-pro-wired device.ini](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/assets/devices/f87-pro-wired-wired/device.ini) |
| F99 | 258A:010C | **3554:FA09** | ? | same | [f99-1 device.ini](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/assets/devices/f99-1/device.ini); [vigil-watt aula.md](https://github.com/evren-oct/vigil-watt/blob/HEAD/docs/hardware/brands/aula.md) |
| F99 Pro (incl. Epomaker x AULA F99 Pro) | 258A:010C | **3554:FA09** | ? | same | [f99-pro device.ini](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/assets/devices/f99-pro-f99pro/device.ini); [vigil-watt aula.md](https://github.com/evren-oct/vigil-watt/blob/HEAD/docs/hardware/brands/aula.md) |
| F99 Wired | 258A:010C | none | – | same | [f99-wired device.ini](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/assets/devices/f99-wired-wired/device.ini) |
| H108 | 258A:010C | 3554:FA09 | ? | same | [h108 device.ini](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/assets/devices/h108-1/device.ini) |
| F108 | 258A:010C | 3554:FA09 | ? | g5kb ("vendor code", unverified) | [AulaBridge SUPPORTED.md](https://github.com/ggottes/AulaBridge/blob/HEAD/docs/SUPPORTED.md) |
| F75 Max (Epomaker x AULA) | 0C45:800A | 05AC:024F per AulaBridge; **3554:FB40** (product string "AULA F75 Max") per BatteryTray | ? | Sonix "aula04", screen | [AulaBridge](https://github.com/ggottes/AulaBridge/blob/HEAD/docs/SUPPORTED.md); [BatteryTray aula_mchose.rs](https://github.com/qu1ncky/BatteryTray/blob/HEAD/src/providers/aula_mchose.rs). **Conflict: possibly different revisions** |
| F99 MAX | ? | 05AC:024F (MI_03 FF60:0061, 33-byte) | ? | Sonix | [WDBM ajazz_aula_receivers.cpp](https://github.com/krisgfx9/Wireless-Device-Battery-Monitor/blob/HEAD/src/drivers/ajazz_aula_receivers.cpp); [myfinder aula_keyboard.py](https://github.com/wushuai0802/myfinder-device-battery/blob/HEAD/engine/providers/aula_keyboard.py) |
| S75 Pro | 0C45:800A | 05AC:024F, 0C45:FEFE | yes (status only) | Sonix "aula04", 135×240 screen | [open-aula PROTOCOL.md](https://github.com/paulcoding810/open-aula/blob/HEAD/web/PROTOCOL.md); [AulaToolkit README](https://github.com/livvaa/AulaToolkit/blob/HEAD/README.md) |
| F108 Pro | 0C45:800A | 05AC:024F ("F108Pro Dongle") | ? | Sonix | [myfinder aula_keyboard.py](https://github.com/wushuai0802/myfinder-device-battery/blob/HEAD/engine/providers/aula_keyboard.py); [parsiya/f108-pro](https://pkg.go.dev/github.com/parsiya/f108-pro) |
| F98 Pro (Epomaker x AULA F98 Pro) | 0C45:800A | 2.4G supported (ID not stated) | yes, but no config over BT | Sonix | [zjncn/aula-keyboard-tool](https://github.com/zjncn/aula-keyboard-tool/blob/HEAD/README.md) |
| L99, S98 Pro, S99 Pro | 0C45:800A | L99: 05AC:024F | ? | Sonix | [AulaBridge SUPPORTED.md](https://github.com/ggottes/AulaBridge/blob/HEAD/docs/SUPPORTED.md) |
| F-NB98 | ? | 05AC:024F ("KB98 Dongle") | ? | Sonix | [myfinder aula_keyboard.py](https://github.com/wushuai0802/myfinder-device-battery/blob/HEAD/engine/providers/aula_keyboard.py) |
| F87 Pro (Sonix variant) / F87 Pro V2 / V2C | 38A6:2710-2713, 0C45:8803 | 0C45:FEFC (FF80), 0C45:FEFE ("AULA F87ProV2D Dongle") | ? | Sonix "AA" | [open-aula PROTOCOL.md](https://github.com/paulcoding810/open-aula/blob/HEAD/web/PROTOCOL.md); [myfinder](https://github.com/wushuai0802/myfinder-device-battery/blob/HEAD/engine/providers/aula_keyboard.py) |
| F75 HE | 38A6:2729 | 0C45:FEFE | ? | HFD/Sonix (Hall effect) | [AulaBridge](https://github.com/ggottes/AulaBridge/blob/HEAD/docs/SUPPORTED.md) |
| MINI 60 HE PRO | 0C45:80A1/80A2 (AulaBridge, "unknown") | 0C45:FEFE ("MINI 60 HE PRO Dongle") | ? | ? | [myfinder](https://github.com/wushuai0802/myfinder-device-battery/blob/HEAD/engine/providers/aula_keyboard.py) |
| HERO 68 / 84 / 75 / 87 / 99 HE, WIN68HE Ultra, HERO 68 XS, HERO 68 Air | 372E:103E | 372E:1000, 372E:106C (8K) | ? | ByteTech | [OpenAula hid_device_catalog.h](https://github.com/shizunavn/OpenAula/blob/HEAD/service/native/hid_device_catalog.h); [OpenAula hub-aulacn-protocol.md](https://github.com/shizunavn/OpenAula/blob/HEAD/docs/hub-aulacn-protocol.md) |
| HERO 68 HE Ultra / Pro | 1CA5:0407 / 1CA5:0409 | – | – | OEM SDK, feature report 3 | [OpenAula hub-aulacn-protocol.md](https://github.com/shizunavn/OpenAula/blob/HEAD/docs/hub-aulacn-protocol.md) |
| WIN 68 HE MAX | 1CA2:1901 or 1C4F:EE88 | – | – | XSYD SI2828C (RISC-V) | [OpenAula xsyd-protocol.md](https://github.com/shizunavn/OpenAula/blob/HEAD/docs/xsyd-protocol.md) |
| WIN 60 HE | 2E3C:C365 | – | – | ? | [MizProject/atrium](https://github.com/MizProject/atrium/blob/HEAD/README.md); [astxr0th/aula-web-driver](https://github.com/astxr0th/aula-web-driver/blob/HEAD/README.md) |

- **Non-AULA keyboards on the same 3554:FA09 receiver:**
  - MCHOSE G75 Pro, G87, K99, G98, X75, Z75 and others (M HUB "keyboardPwds" table), Redragon Horus Pro. — [BatteryTray aula_mchose.rs](https://github.com/qu1ncky/BatteryTray/blob/HEAD/src/providers/aula_mchose.rs)
  - Lingbao K98 (model 0x0212). — [vigil-watt aula.md](https://github.com/evren-oct/vigil-watt/blob/HEAD/docs/hardware/brands/aula.md)
  - 前行者 GS98 and LEOBOG A75. — [xiaotang-daozai compx_keyboard.rs](https://github.com/Renly1994/xiaotang-daozai/blob/HEAD/src/bt/usb_battery_protocols/compx_keyboard.rs)
  - vigil-watt states it plainly: "`3554:FA09` is shared by three brands… indistinguishable at the HID layer; only the model code in the session ACK can tell them apart." — [vigil-watt aula.md](https://github.com/evren-oct/vigil-watt/blob/HEAD/docs/hardware/brands/aula.md)
- OpenAula lists 3554:FA09 among its "XSYD" raw-keyboard IDs, next to 1CA2:1901 and 1C4F:EE88, but only for raw-input name matching. Its protocol docs don't tie FA09 to the WIN 68 HE MAX. — [OpenAula hid_device_catalog.h](https://github.com/shizunavn/OpenAula/blob/HEAD/service/native/hid_device_catalog.h)
- AulaBridge's shared-ID table: `258A:010C` = "all eight g5kb keyboards". `0C45:800A` = S75 Pro, L99, F108 Pro, F75 Max, F98 Pro, S98 Pro, S99 Pro. `05AC:024F` = S75 Pro, F108 Pro and F75 Max receivers. "VID:PID is never treated as proof of a model." — [AulaBridge SUPPORTED.md](https://github.com/ggottes/AulaBridge/blob/HEAD/docs/SUPPORTED.md)

### Inferences
- The user's VID/PID and descriptors fit any g5kb AULA board. The candidates are F75 / F75 Pro, F87 / F87 Pro, F99 / F99 Pro, H108, F108, or a non-AULA board on the same receiver. A non-destructive read of `13 05 01 00 00…00 19` settles which (see Q3 for the code table).
- The "AULA F75 Max", "F99 Max" and "F108 Pro" listed among the user's candidates are on Sonix IDs (05AC:024F / 0C45:800A), or 3554:**FB40** for one F75 Max report. They should **not** enumerate as 3554:FA09. HE models (HERO 84 HE, WIN60 HE, F75 HE) use entirely different IDs.

### Gaps
- No public record of Bluetooth PIDs for the F87, F99 or H108. Only the F75's 3554:FA07 is documented.
- The F108 and F75 Pro Psd codes are not published. hb-109 says the F75 Pro returns 0xCD (same as F75), but that is one source.
- The S100 Pro's USB IDs and protocol appear in no open-source table.

---

## Q3. How do the official drivers (Windows apps and web drivers) identify the model? Are there VID/PID → model tables?

### Takeaway
Each official Windows driver for the F-series (MFC `OemDrv.exe`, "BYCOMBO4") ships `Dev/kb/<model>/KB.ini` files. Each file lists the wired VID/PID, the wireless VID/PID, `Fw=` (which protocol class to use) and a 6-byte `Psd=` identity. The driver queries the device and matches `Psd`, so VID/PID alone isn't enough. AULA's web drivers (A HUB at hub.aulacn.com, aulastar.com/aula-hub, hero.aulastar.com) cover only HE, WIN and mouse lines. They use WebHID `requestDevice` filter tables and identify the model by a 6-byte UUID (ByteTech cmd `0x82`/`0x01`).

### Cited findings
- KB.ini fields (from the official package, F75): `Fw=24`, `VID=0x258a`, `PID=0x010C`, `VID_Wireless=0x3554`, `PID_Wireless=0xfa09`, `Psd=3,0,0,0,0,cd`, `CRC=1`, `MatrixLen=128`. — [AulaSofwareLinux assets/devices/f75-fr/device.ini](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/assets/devices/f75-fr/device.ini). The README says model identification works "exactly as the Windows driver does", and that `device.ini` is the package's `Dev/kb/*/KB.ini`. — [AulaSofwareLinux README](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/README.md)
- **Identity (Psd) table for 3554:FA09 / 258A:010C:**

  | Model | Psd | Source |
  |---|---|---|
  | F75 | `03 00 00 00 00 CD` | [AulaSofwareLinux README](https://github.com/thought-train/AulaSofwareLinux/blob/HEAD/README.md) |
  | F87 | `03 00 00 00 00 8F` | same |
  | F87 PRO | `03 00 00 00 01 0B` | same |
  | F87 PRO Wired | `03 00 00 00 00 A9` | same |
  | F99 | `03 00 00 00 00 A4` | same |
  | F99 Pro | `03 00 00 00 01 58` | same |
  | F99 Wired | `03 00 00 00 00 9A` | same |
  | H108 | `03 00 00 00 03 7C` | same |
  | LEOBOG A75 (non-AULA) | `03 00 00 00 00 65` | [compx_keyboard.rs](https://github.com/Renly1994/xiaotang-daozai/blob/HEAD/src/bt/usb_battery_protocols/compx_keyboard.rs) |
  | MCHOSE Z75 (non-AULA) | `0A 00 00 00 00 01` | same |
  | MCHOSE G75 Pro (non-AULA) | `03 00 00 00 01 15` | [BatteryTray](https://github.com/qu1ncky/BatteryTray/blob/HEAD/src/providers/aula_mchose.rs) |
  | Lingbao K98 (non-AULA) | model 0x0212 | [vigil-watt](https://github.com/evren-oct/vigil-watt/blob/HEAD/docs/hardware/brands/aula.md) |

  Over 2.4G, the F99's code appears in the 0x05 reply: `13 05 01 00 0A 03 00 00 00 00 A4 01 … CB`. — [vigil-watt aula.md](https://github.com/evren-oct/vigil-watt/blob/HEAD/docs/hardware/brands/aula.md)
- OpenRGB's map keys on just the last byte (0xCD F75, 0xA4 F99, 0x0B F87 Pro). Note that the F87 Pro's full code is `01 0B`. — [OpenRGB SinowealthKeyboard10cDevices.cpp](https://github.com/CalcProgrammer1/OpenRGB/blob/HEAD/Controllers/SinowealthController/SinowealthKeyboard10cController/SinowealthKeyboard10cDevices.cpp)
- The official F75 app is `OemDrv.exe` (MFC). The wireless class is `CDev3632`; the wired class is `CDevG5KB` (258A:010C, FF00, 520-byte feature report). It was found in "AULA F75 Setup v2.0 20240509.exe". — [aula-f75-hub protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/HEAD/docs/protocol.md). The F99 and F99 Pro share one installer, "AULA F99 Setup v2.0 20260514.exe". The F75 Pro entry links to "AULA F75 Setup v2.0 20260514.exe". The H108 uses "AULA_H108_Setup_v2.0_20251022_1.exe". — [Dahuum/aula-studio docs/DOWNLOAD_CATALOG.md](https://github.com/Dahuum/aula-studio/blob/HEAD/docs/DOWNLOAD_CATALOG.md)
- AULA's download page (captured 2026-11-03) had 31 entries:
  - per-model Windows installers: S99 Pro, F87/F87 Pro, S75 Pro, F108, F108 Pro, F2088, H108, F98 Pro, F98X, L99, S98 Pro
  - "AULA Hub Driver" (an Electron app)
  - web drivers: hub.aulacn.com (AG60, AG75, G7 Pro); aulastar.com/aula-hub (NEOS 75, HERO75HE, MINI 60HE, F75HE, WIN60HE, WIN68HE); hero.aulastar.com (HERO68HE, HERO 84HE)

  — [Dahuum DOWNLOAD_CATALOG.md](https://github.com/Dahuum/aula-studio/blob/HEAD/docs/DOWNLOAD_CATALOG.md)
- aulastar.com/web-drive (page 1 of 2) lists only HE, WIN and BOX models: HERO75 HE, BOX63, AG 60 HE, AG 75 HE, WIN 68 Standard/PRO/MAX, WIN 60 Standard/PRO/MAX, HERO 99 HE, HERO 84 HE. No F-series and nothing with "95". — [aulastar.com/web-drive](https://www.aulastar.com/web-drive/). aulastar.com/keyboard (page 1 of 3) offers Windows drivers for F65, NOVA99, F75HE (links to the hub), F65Pro, F75, F75MAX, "F87 & 87Pro", F87 Wired, F98, F98PRO, F98pro V3, F98X. — [aulastar.com/keyboard](https://www.aulastar.com/keyboard/)
- A HUB (WebHID) identification: `navigator.hid.requestDevice({ filters })`, with filters built from device tables of `{ vendorId, productId, usage, usagePage }` (e.g. `{ vendorId: 14126 (0x372e), usage: 97, usagePage: 65376 }`). After detection it calls `readDeviceUUID` (cmd `0x82`, sub `0x01`, 6-byte big-endian UUID). — [OpenAula docs/hub-aulacn-protocol.md](https://github.com/shizunavn/OpenAula/blob/HEAD/docs/hub-aulacn-protocol.md). "`er()` uses UUID `0x12000000000A` to identify HERO 68 Air; `372E:106C` is also used by HERO 68 XS, HERO 75 HE, HERO68 MINI Air, so a board can't be claimed from VID/PID alone." — [vigil-watt aula.md](https://github.com/evren-oct/vigil-watt/blob/HEAD/docs/hardware/brands/aula.md)
- The Sonix-family vendor apps are different. The F87 Pro (Sonix) app is an Electron WebHID app (`F87Pro Software.exe` → `app.asar`). The S75 Pro driver (`DeviceDriver.exe`) is configured by `rgb-keyboard.xml`. — [open-aula PROTOCOL.md](https://github.com/paulcoding810/open-aula/blob/HEAD/web/PROTOCOL.md)
- Epomaker hosts co-branded driver pages, e.g. "EPOMAKER AULA F75 Wired Driver", "EPOMAKER x AULA F75 Max Driver", "EPOMAKER x AULA EA75 Max Driver". — [epomaker.com F75 wired driver](https://epomaker.com/blogs/software/epomaker-aula-f75-wired-driver); [F75 Max driver](https://epomaker.com/blogs/software/epomaker-x-aula-f75-max-driver); [EA75 Max driver](https://epomaker.com/blogs/software/epomaker-x-aula-ea75-max-driver) (titles from search results; pages not opened)

### Inferences
- A macOS app can copy the official approach: enumerate by (VID, PID, usagePage, usage, report length), send the `0x05` identity read (2.4G) or `06 82 01 00 01 00 06` (wired), and look the 6-byte Psd up in a table built from the official KB.ini files. That table also gives the matrix length and per-model key and LED maps.
- No AULA web driver covers the F-series / CompX boards. Their only official configurator is the per-model Windows MFC app.

### Gaps
- KB.ini contents for F108, F75 Pro and any other FA09 models are not public. They would have to come from the official installers via static extraction, which is out of scope here.
- Which web driver (if any) handles the S100 Pro was not found.

---

## Q4. Do any AULA models support QMK/VIA/Vial?

### Takeaway
None of the Sinowealth/CompX (FA09) boards, the Sonix boards or the HE boards documented above run QMK, VIA or Vial. They all use proprietary vendor protocols. The one exception found is the co-branded **Epomaker x AULA F75 Ultra**, for which Epomaker publishes a VIA JSON (support is per retail and aggregator pages, not VIA's own repo).

### Cited findings
- Epomaker publishes "EPOMAKER x AULA F75 Ultra JSON" under its VIA-JSON blog (added 2026-03-03 per search summary). Keeb-finder lists the F75 Ultra as VIA (no Vial). — [epomaker.com F75 Ultra JSON](https://epomaker.com/blogs/via-json/epomaker-x-aula-f75-ultra-json); [keeb-finder F75 Ultra](https://keeb-finder.com/keyboards/epomaker-x-aula-f75-ultra)
- The F75 Max listing doesn't mention VIA; comparisons describe it as lacking QMK/VIA. — [epomaker x aula f75 max](https://epomaker.com/products/epomaker-x-aula-f75-max); [keeb-finder comparison](https://keeb-finder.com/keyboards/compare/aula-f75-max-mechanical-keyboard-vs-epomaker-x-aula-f75-ultra) (aggregator, weak)
- JavaProgswing describes its keymap protocol as "equivalent to what… QMK, VIA, and Vial do", meaning functionally similar, not compatible. — [JavaProgswing TECHNICAL.md](https://github.com/JavaProgswing/aula-f75/blob/HEAD/TECHNICAL.md)
- The ByteTech HE boards use usage page 0xFF60 / usage 0x61, the same numbers VIA's raw-HID interface uses, but the protocol is ByteTech's own (`0x82` UUID, `0x19`/`0x99` RT, etc.), not VIA. — [OpenAula hub-aulacn-protocol.md](https://github.com/shizunavn/OpenAula/blob/HEAD/docs/hub-aulacn-protocol.md)

### Inferences
- The user's 3554:FA09 board is not a VIA board. A macOS app has to speak the proprietary 0x13 protocol.

### Gaps
- Whether the F75 Ultra's VIA works over its wireless receiver, and its USB IDs, were not established. The F75 Ultra JSON was not opened.

---

## Q5. Is there an AULA model named or marketed as "95 Pro", or with a 95% layout?

### Takeaway
No AULA model named "95 Pro" was found in AULA's driver lists (aulastar.com web-drive, keyboard drivers page 1, the 31-entry download catalog), in any open-source device table, or in retail search. "95" turns up only in loose retail descriptions:
- some listings call the **F99 Pro** (on 3554:FA09) a "95%" board
- PB Tech calls the **S100 Pro** "95%" (others say 96%)
- Epomaker x AULA **F98 Pro** is described with "95 keys" (it is Sonix 0C45:800A, not FA09)

Of these, only the F99 Pro is consistent with the user's 3554:FA09 receiver.

### Cited findings
- Web search for `AULA "95 Pro" keyboard` returned no such product. Results were the S99 Pro, the F98 Pro and the F99 Pro, which is "96%" on most listings ([elitehubs](https://elitehubs.com/products/aula-f99-pro-96-rgb-wireless-mechanical-gaming-keyboard-nimbus-switch-engraved-gradient-gray-f99progrn), [ozokeyboards](https://www.ozokeyboards.com/products/aula-f99-pro-96-gasket-wireless-mechanical-keyboard), [epomaker x aula f99 pro](https://epomaker.com/products/epomaker-x-aula-f99-pro)). The search summary said one Newegg listing calls the F99 Pro's "99-key" layout "95%" ([Newegg listing](https://www.newegg.com/p/32N-04WU-001X3), **unverified: not opened**).
- S100 Pro: PB Tech lists it as a 95% layout with tri-mode (BT 5.0, 2.4 GHz dongle, USB-C). e-catalog calls it 96%. — [PB Tech S100 Pro](https://www.pbtech.com/product/KEYAUL1010/Aula-S100-Pro-Tri-mode-Wireless-Mechanical-Gaming); [e-catalog S100 Pro](https://e-catalog.com/AULA-S100-PRO-BROWN-SWITCH.htm) (from the search summary, pages not opened)
- EPOMAKER x AULA F98 Pro: the search summary quotes "95 keys, 98% layout", BT/2.4G/wired, LCD screen, 4000 mAh. — [epomaker x aula f98 pro](https://www.epomaker.com/products/epomaker-aula-f98-pro). **Unverified: the fetch hit HTTP 429.** Its wired ID is 0C45:800A. — [zjncn/aula-keyboard-tool](https://github.com/zjncn/aula-keyboard-tool/blob/HEAD/README.md)
- aulastar.com: no model with "95" on web-drive page 1 or keyboard drivers page 1. — [web-drive](https://www.aulastar.com/web-drive/); [keyboard](https://www.aulastar.com/keyboard/)
- Related "95" names in the same ecosystem but not AULA: "LANGTU LT95 Pro" on the Sonix 05AC:024F receiver. — [myfinder aula_keyboard.py](https://github.com/wushuai0802/myfinder-device-battery/blob/HEAD/engine/providers/aula_keyboard.py)

### Inferences
- If the user's board answers the `0x05` identity read with `03 00 00 00 01 58`, it is an **F99 Pro**, the strongest candidate for a "95-ish Pro" AULA on 3554:FA09. `03 00 00 00 00 A4` means F99, `… 03 7C` means H108, and `… 00 CD` means F75.
- If the board is really an S100 Pro, its protocol is undocumented. That it enumerates as 3554:FA09 with the exact FF02/0x13 + FF04/0x06 descriptor would suggest the same CompX/Sinowealth family, but this is unverified.

### Gaps
- No primary source (AULA spec page or manual) found for the S100 Pro's layout, USB IDs or driver.
- aulastar.com driver pages 2-3 and web-drive page 2 weren't fetched, so a "95" model listed only there can't be ruled out.
