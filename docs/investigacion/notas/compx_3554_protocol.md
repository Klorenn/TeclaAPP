# Compx (VID 0x3554) vendor HID configuration protocol: 2.4G keyboard receivers (3554:FA09)

Research date: 2026-12-12. Method: GitHub code search (`gh search code "0x3554"`), then reading the source and docs of every relevant repo as text. Nothing was executed and no device was touched. Byte offsets are given **with the report ID at offset 0** (a 20-byte frame) unless stated otherwise. Some sources (OpenKey, OpenRGB issue) count from the first byte after the report ID instead; those places are marked.

**Short answer for the user's device:** the receiver's interface-1 descriptor (0x13 19-byte in/out on FF02:0002, 0x06 7-byte feature on FF04, plus consumer 0x05, system 0x03, NKRO 0x04 and mouse 0x07) is the same as the one documented for the AULA "BY Tech" platform receiver 3554:FA09 ("2.4G Wireless Receiver"). That receiver speaks a documented protocol called **CDev3632**, named after the class in the vendor Windows app. Its frame is 20 bytes on report 0x13 with an additive 8-bit checksum. At least seven independent open-source projects (MIT and others) implement it, for AULA F75/F87/F99/F99 Pro/H108 and Royal Kludge M87.

---

## 1. Who is Compx, which chips, which brands use VID 0x3554, and which PIDs are known?

### Takeaway
The USB-IF ID database lists no owner for VID 0x3554, and the public usb.ids file (version 2026.11.25) has no entry for it. Devices report the manufacturer string as "Compx", "CX" or "Compx Inc". At least one community hardware project identifies the Compx **CX52850** as the chip in a VXE R1 Pro dongle. VID 0x3554 is shared by many Chinese gaming-peripheral brands. On mice: VXE, VGN, ATK, Lamzu, Scyrox, Lofree, AJAZZ AJ199 and more. On keyboards: AULA (BY Tech platform) wireless links FA07, FA08 and FA09, the Lofree keyboard, and reportedly some AJAZZ AK820 MAX and RK units. The mouse and keyboard families on this VID use **different** vendor protocols.

### Cited Findings
- Vendor 3554 is not in the public usb.ids list. `grep '^3554'` on usb.ids "Version: 2026.11.25" returned nothing — [linux-usb.org usb.ids](http://www.linux-usb.org/usb.ids)
- The linux-hardware.org device database has 128 probes under vendor 3554 (84 input/mouse, 43 input/keyboard, 1 sound). Vendor strings seen there are "Compx", "CX" and "Unknown (C)". It lists **3554:fa09 "Compx – 2.4G Wireless Receiver"**, the exact strings of the user's device. Other entries:
  - fc0a "2.4G Receiver" (Compx); fc04, fc05 and fc06 "2.4G Receiver" (CX)
  - f607 "3-mode mouse"; f545 "AJAZZ 2.4G"; f567 "AJAZZ 2.4G 4K"; f802 "Gaming Keyboard"; f510 "LAMZU 4K Receiver"; fb49 "VGN DragonFly F2 Ultra+"; f501 "Fantech Crypto WGC3"
  - fa07 "A66 5.0" and "AULA-AU75 5.0"; fa08 "AULA-F75 3.0 KB"

  — [linux-hardware.org search vendorid=3554](https://linux-hardware.org/?view=search&vendorid=3554)
- A reverse-engineered AULA F99 Pro (F99 PRO / X99 Pro) receiver reports **Manufacturer "CX", Product "2.4G Wireless Receiver", VID 0x3554 PID 0xFA09**. It has the same interface layout as the user's device: interface 0 boot keyboard; interface 1 with reports 0x13 (19 B in+out, FF02), 0x05 consumer, 0x03 system control, 0x04 NKRO (160 keys), 0x07 mouse, and 0x06 feature (7 B, FF04) — [dnviti/aula-x99-pro-driver-linux PROTOCOL.md](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md)
- The 2.4G dongle is 3554:FA09 on "interface 1, Usage Page 0xFF02, report 0x13, 19-byte in/out". Bluetooth is 3554:FA07 on the same channel. Wired mode is a different VID: 258A:010C (SinoWealth), Usage Page 0xFF00, 520-byte feature report — [bakiakyol/aula-f75-hub docs/protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)
- OpenKey says the USB ID is the same for every AULA keyboard on the "BY Tech" platform: `258A:010C` by cable and `3554:FA09` through the receiver. The model therefore has to be identified by the model code the keyboard returns, not by the USB ID. Its link table is FA07 = Bluetooth 5.0 LE ("AULA-F99 5.0", "AULA-F75 5.0"), FA08 = Bluetooth 3.0, FA09 = 2.4 GHz receiver — [BakulBd/OpenKey docs/AULA_F99.md](https://github.com/BakulBd/OpenKey/blob/main/docs/AULA_F99.md); [OpenKey aula-receiver/protocol.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts)
- AulaTray lists the following model/PID pairs: Aula F75 dongle 3554:**FA09** (wired 258A:010C); F87 dongle FA0A/FA10 (wired 010D); F99 FA11 (010E); F68 FA08 (010B). Unknown VID_3554 dongles fall back to the name "Aula Wireless Keyboard" — [brhnshn/AulaTray models.json](https://github.com/brhnshn/AulaTray/blob/main/AulaTray/models.json). **Conflict:** OpenKey, dnviti and pradyumnac report F99 and F99 Pro on FA09 and wired 258A:010C, and OpenKey and linux-hardware show FA08 as a Bluetooth 3.0 link, not an F68 dongle. AulaTray's per-model PID mapping beyond F75/FA09 looks unverified.
- AJAZZ AK820 MAX: OpenKey lists a "SinoWealth-based 'AK820 MAX' (`258A:010C`, `3554:FA09`, feature report ID 6) – one community source only". Other AK820 Pro/MAX variants use a Sonix dongle (0C45:FDFD / 05AC:024F) with a different 32-byte protocol — [OpenKey docs/protocol/other-families.md](https://github.com/BakulBd/OpenKey/blob/main/docs/protocol/other-families.md); [OpenKey devices/ak820-dongle.json](https://github.com/BakulBd/OpenKey/blob/main/devices/ak820-dongle.json)
- Royal Kludge: an OpenKey code comment states "RK's L-series receivers share 3554:FA09, and on RK's platform the same byte [0x0B] sets the screen clock". The RK M87 receiver itself is SinoWealth 258A:0150 and uses the same CDev3632 framing — [OpenKey aula-receiver/protocol.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts); [ElXreno/rk-m87-sync docs/PROTOCOL.md](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md)
- A detection-only claim says "Current retail receivers [HyperX Pulsefire Haste 2 Wireless] can expose a generic 3554:FA09 HID identity" — [7n8s/UnnamedEnhancements main.rs](https://github.com/7n8s/UnnamedEnhancements/blob/main/src-tauri/src/main.rs) (single source, unverified)
- Chip: "The standard 1K dongle for the VXE R1 Pro utilizes the CompX CX52850 chip … ZMK does not support CompX hardware" — [aroum/ufa README](https://github.com/aroum/ufa). An eBay teardown/parts listing names a "CompX CX52850 Microcontroller" in an Endgame Gear OP1we — [eBay listing](https://www.ebay.com/itm/156733490566) (weak source). An OEM-driver site describes the "COMPX CX52810" as a 2.4 GHz SoC for wireless mice — [oemdrivers.com CX52810](https://oemdrivers.com/compx-cx52810) (weak source)
- Community tools also call Compx mouse platforms "Compx Nordic MCU", e.g. "0x3554 / 0xF58A (Compx Nordic 1K)" — [LilRaime/open-atk README](https://github.com/LilRaime/open-atk/blob/main/README.md). A battery-tool profile named "Nordic 4K/8K Wireless Mouse" for vendor 0x3554 covers VXE Dragonfly R1 Pro / Mad R, ATK F1/X1, Scyrox V8, Lamzu Atlantis/Maya 4K, Zaopin Z1 Pro/Z2, Ninjutso Sora V2 and Darmoshark M3 4K — [ryan-mant/AreYouLowBattery nordic_compx_4k.yaml](https://github.com/ryan-mant/AreYouLowBattery/blob/main/profiles/mice/nordic_compx_4k.yaml)
- Lofree uses Compx too. The HID product string is "Compx Hypace@Lofree". PIDs: mouse receiver 0xFB16, mouse wired 0xFB14, keyboard wireless 0xF809, keyboard wired 0xF50A. The vendor config file must end with the trailer string "Compx Inc" — [vertexclique/hyperpace mouse-protocol-v2.md](https://github.com/vertexclique/hyperpace/blob/master/docs/research/mouse-protocol-v2.md)
- Mouse PIDs on 0x3554 from community device DBs:

  | Brand / model | PIDs |
  |---|---|
  | VGN F2 Pro Max | FB3D/FB3E |
  | 前行者 Z7 | F517 |
  | VXE R1 Pro Max | F58A/F58C |
  | VXE R1 SE+ | F58E/F58F |
  | VGN F1 Pro | F502/F503 |
  | Scyrox V6/V8 | F5F6/F5F7 |
  | LAMZU Crystal | F50D |
  | 前行者 X23 Max | F5A0 |

  "0x3554 | Compx (VGN/Lamzu/Ninjutso)" — [late-autumn-gif/mousedock mouse-db.md](https://github.com/late-autumn-gif/mousedock/blob/main/docs/device-db/mouse-db.md). Further mouse entries: VXE Mad R F58D, VGN Dragonfly F1 Pro/MOBA F55B, VGN Dragonfly F1 4K F505 — [yp4kfrday/mouse-battery-tray devices.json](https://github.com/yp4kfrday/mouse-battery-tray/blob/main/devices.json)
- AJAZZ AJ199 family (mice) on 0x3554: wired F500. Dongle D_PIDs F501, F564, F567, F545, F547 and F5D5, per the vendor Config.ini. Note: earlier "3554:F51A-D" AJ-series entries were found to be fictional — [Aiacos/ajazz-control-center devices.yaml](https://github.com/Aiacos/ajazz-control-center/blob/develop/docs/_data/devices.yaml)

### Inferences
- Compx makes the **2.4 GHz dongle/radio silicon and firmware**. The keyboard MCU in the AULA/BY Tech boards is SinoWealth: wired VID 258A, and the vendor app has a SinoWealth-style CDevG5KB wired class. So the user's receiver (Compx, FA09) is most likely paired to a BY Tech-platform keyboard: an AULA F-series, or possibly an AJAZZ or RK model built on the same OEM platform. That fits "Ajazz or AULA" but is not proof.
- The CX52xxx part numbers (CX52810, CX52850) mirror Nordic nRF52xxx naming, and community tools call these platforms "Compx Nordic". That suggests Nordic-compatible or Nordic-derived parts, but **no primary source confirms the relationship**.

### Gaps
- No corporate information (legal name, website, datasheets) about "Compx"/"CompX" was found, and nothing about a "CX52650" chip. Searches in English and Chinese returned nothing relevant.
- Which chip is inside the FA09 receiver was not found (no teardown or FCC photos located).
- No authoritative PID-to-model table exists from Compx. All mappings above come from community observation.

---

## 2. Open-source projects that talk to VID 0x3554 devices, and the command bytes they use

### Takeaway
For the **keyboard receiver channel (report 0x13)** there are several primary-source implementations. The most authoritative are **bakiakyol/aula-f75-hub** (MIT; recovered from the vendor `OemDrv.exe` class `CDev3632` and hardware-verified on an F75 via 3554:FA09) and its Rust port **whiskey00/lumen75**. **BakulBd/OpenKey** (TypeScript/WebHID) synthesises several sources with safety gating. **AulaTray** (C#) is a minimal battery poller for 3554:FA09. Corroborating sources: **pradyumnac/aula-f99-controller**, **dnviti/aula-x99-pro-driver-linux**, **ElXreno/rk-m87-sync** (decompiled RK DeviceDriver.exe CDev3632), and **OpenRGB issue #5166** with draft MR !3026. Mice on 0x3554 use a separate 17-byte **report 0x08** protocol (open-atk, mousedock).

### Cited Findings
- **bakiakyol/aula-f75-hub** (Python, MIT, last push 2026-11-15). Source: "`OemDrv.exe` (MFC, class `CDev3632`) from the official `AULA F75 Setup v2.0 20240509.exe`, disassembled without running it, plus the `Dev/kb/*/KB.ini` files and live tests". It has the full command table (keymap, per-key RGB, macros, LED block, palettes, real-time lighting) and a `backup/cmd_4a.hex` factory dump. Its macOS backend is a stub: "macOS support isn't ready yet" — [docs/protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md); [aula/backends/macos.py](https://github.com/bakiakyol/aula-f75-hub/blob/main/aula/backends/macos.py)
- **whiskey00/lumen75** (Tauri/Rust, MIT, Windows app for AULA F75) states: "Ported from aula-f75-hub (`aula/protocol.py`, MIT…), which recovered it from the official app (OemDrv.exe, class CDev3632)". Constants: `CMD_SET_MATRIX 0x01`, `CMD_SET_CUSTOM 0x02`, `CMD_SET_MACRO 0x03`, `CMD_SET_LED 0x04`, `CMD_SET_PALETTE 0x09`, `CMD_PROFILE 0x0A`, `CMD_LIVE 0x88`, `READ 0x40`. A unit test asserts that `read_request(CMD_PROFILE,0)[19] == 0x5E` — [src-tauri/src/protocol.rs](https://github.com/whiskey00/lumen75/blob/main/src-tauri/src/protocol.rs)
- **BakulBd/OpenKey** (TypeScript, WebHID/node-hid, 8 stars, last push 2026-12-09) has an `aula-receiver` driver for 3554:FA07/FA08/FA09. Constants: `Cmd = { SET_CUSTOM 0x02, SET_LED 0x04, IDENTITY 0x05, SET_PALETTE 0x09, VERSION 0x0b, VERSION_REPLY 0x0a, KEYMAP_PAGE 0x41, CUSTOM_RGB_PAGE 0x42, MACRO_PAGE 0x43, LED_PAGE 0x44, PALETTE_PAGE 0x49, PROFILE 0x4a, LIVE 0x88 }` and `FORBIDDEN = [0x01, 0x03, 0x06, 0x07, 0x8e]`. It credits aula-f75-hub, lumen75, pradyumnac and dnviti — [OpenKey aula-receiver/protocol.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts)
- **brhnshn/AulaTray** (C#, Windows tray battery monitor, AULA F75). Its ADR records that, by reverse engineering on the Compx 2.4G dongle (`0x3554:0xFA09`, `UsagePage 0xFF02`), command `0x13 0x4A` was verified to return the real battery percentage and charging state (`0x10` = charging, `0x01` = on battery). Original in Turkish — [docs/adr/0001](https://github.com/brhnshn/AulaTray/blob/main/docs/adr/0001-dongle-hid-ve-tray-mimarisi.md); [DongleTransport.cs](https://github.com/brhnshn/AulaTray/blob/main/AulaTray/Transports/DongleTransport.cs)
- **pradyumnac/aula-f99-controller** (Python, MIT) has two confirmed commands. Model query `0x05`: "Model IDs arrive at response byte 10: `0xA4` = F99, `0xCD` = F75". LED solid colour `0x88`: "byte 2 = `0x01`, byte 3 = `0x00`, byte 4 = `0x23`, bytes 5-7 = R, G, B". It says the protocol was first documented by OpenRGB — [docs/reference/f99/protocol.md](https://github.com/pradyumnac/aula-f99-controller/blob/main/docs/reference/f99/protocol.md)
- **OpenRGB issue #5166** "[New Device] AULA F99 Keyboard" (wireless 0x3554/0xfa09, page 0xff02 usage 0x0002) gives exact captures:
  - Solid red: `0x13, 0x88, 0x1, 0x0, 0x23, 0xff, 0x0, … 0x0, 0xbe`
  - One key: `0x13, 0x88, 0x1, 0x0, 0x15, 0x0, 0x0, 0x8b, 0x1, 0x2c, 0x0, … 0x69`
  - Model request: `0x13, 0x5, 0x1, 0x0, 0x0, … 0x19`
  - Model reply: `0x13, 0x5, 0x1, 0x0, 0xa, 0x3, 0x0, 0x0, 0x0, 0x0, 0xa4, 0x1, …`
  - `0x07` is "sent first by the software, purpose unknown"

  It links PoC MRs !3026 (generic receiver solid colour) and !3027 (F99) — [OpenRGB issue #5166](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/5166)
- **OpenRGB MR !3026** "Draft: Add support for `Generic Wireless Keyboard`" by Rodrigo Tavares, requested Oct 14 2025, still **Draft/open** (not merged) — [OpenRGB MR !3026](https://gitlab.com/CalcProgrammer1/OpenRGB/-/merge_requests/3026)
- **dnviti/aula-x99-pro-driver-linux** (Python, no licence) documents a receiver protocol for the F99 Pro on 3554:FA09: CMD 0x05 identity (PSD), 0x0B firmware version, 0x41/0x43/0x44/0x49 reads, and the 0x06 feature "status register" — [PROTOCOL.md](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md)
- **ElXreno/rk-m87-sync** (Rust, MIT) documents the RK M87 dongle (258A:0150), which also uses "CDev3632 (output reports)" on report 0x13. It has a full decompiled command table from RK `DeviceDriver.exe` (Ghidra) and firmware-update (ISP) details — [docs/PROTOCOL.md](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md)
- OpenKey lists more F75/F87/F99 projects: leisiji/AulaSofwareLinux (MIT; wired, F75-verified, model table), vndarkblue/aula-keybind, cvanelteren/OpenAula and veysiemrah/aula-rgb-controller (GPL-3.0), cloudglides/aula-f75-linux-drivers, not-ayan/openaula, Le-Maxime/Aula-F75-Web-Driver, Ahorts/aula-f87pro — [OpenKey docs/AULA_F99.md](https://github.com/BakulBd/OpenKey/blob/main/docs/AULA_F99.md). aula-f75-hub also credits SibteProf/keylux (Apache-2.0) and "aula-studio, F75 Studio" — [aula-f75-hub README](https://github.com/bakiakyol/aula-f75-hub/blob/main/README.md)
- **Mouse protocol on the same VID (different family):** "ATK / VXE (Compx) Protocol Specification" uses Interface 1, Usage Page 0xFF02 / Usage 0x0002, **Report ID 0x08**, 17-byte frames `08 <cmd> <status> <addr_hi> <addr_lo> <len> <data…> <checksum>`. The sum of all 17 bytes must equal **0x55** mod 256. Opcodes: `0x04` battery (`payload[4]` = %, `payload[6..7]` = mV big-endian), `0x08` EEPROM read, `0x10` CID/MID, `0x12` version — [LilRaime/open-atk docs/protocol.md](https://github.com/LilRaime/open-atk/blob/main/docs/protocol.md). Battery request ends in byte `0x49` (`08 <route> 00… 49`), `b[6]` = %, `b[7]&1` = charging — [mousedock mouse-db.md](https://github.com/late-autumn-gif/mousedock/blob/main/docs/device-db/mouse-db.md)

### Inferences
- For the user's receiver (report 0x13, not 0x08), the **keyboard CDev3632 family** applies. The mouse report-0x08 protocol is relevant only if a Compx mouse is paired. The user's descriptor declares no report 0x08.
- No Linux kernel driver, libratbag, Solaar-style tool, or merged OpenRGB controller for 3554:FA09 was found. Support exists only in independent user-space projects, all from 2025–2026.

### Gaps
- OpenRGB MR !3027 (F99-specific PoC) was not opened. Only !3026's metadata was read; its source files were not listed on the fetched page.
- leisiji/AulaSofwareLinux, aula-keybind, keylux and the GPL projects were not read directly. Facts about them come via OpenKey's summaries.
- Reddit, Hacker News and Chinese forums were not searched in depth. Web searches for "3554:fa09" returned only unrelated results.

---

## 3. Commands for device info, battery, RGB, macros, keymap, profiles and factory reset

### Takeaway
On the 0x13 channel, a read is `write | 0x40`. Known commands:
- **Identity:** 0x05 returns the 6-byte model code ("PSD").
- **Battery:** 0x4A gives `battery%, state`. 0x0B gives firmware and battery on AULA receivers, but **0x0B is a write on RK**.
- **Lighting:** LED/settings block 0x04/0x44 (128 B); effect palettes 0x09/0x49 (490 B); per-key RGB 0x02/0x42 (378 B planar); live, non-persistent RGB 0x88.
- **Keymap:** 0x01/0x41 (504 B per layer).
- **Macros:** 0x03/0x43 (512 B blocks).
- **Factory reset:** 0x06.

No on-board profile-switch command is documented. The keyboard's "real PID" is not exposed; the 6-byte model code is the identifier.

### Cited Findings
**Command table (wireless 0x13), primary source aula-f75-hub:**

| Write | Read | Length | Content |
|---|---|---|---|
| 0x01 | 0x41 | 504 | Keymap, sub = layer (0 base, 1 Fn, 2-3 empty) |
| 0x02 | 0x42 | 378 | Per-key RGB (effect 32), planar R[126] G[126] B[126] |
| 0x03 | 0x43 | 512-byte blocks | Macro storage, sub = block number |
| 0x04 | 0x44 | 128 | LED config block |
| 0x06 | – | – | Factory reset (untested) |
| 0x07 | – | – | Read through a separate helper; probably battery/link status |
| 0x09 | 0x49 | 490 | Effect palettes |
| 0x0A | 0x4A | 1-2 | "Profile" per the app; reply `64 01`, first byte probably battery % |
| 0x0B | – | ? | Screen parameters (the F75 has no screen) |
| 0x88 | – | ≤ 200 | Real-time lighting (no ack, not stored) |
| 0x8E | – | – | Light-bar music data (no ack, untested) |

— [aula-f75-hub docs/protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)

**Identity / model / "real keyboard behind the dongle":**
- Request `13 05 01 00 00 … 19`. Reply `13 05 01 00 0a 03 00 00 00 00 a4 01 …`: byte 4 = length 0x0A, data = `03 00 00 00 00 A4` + status `01`. A4 = F99, CD = F75 — [OpenRGB #5166](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/5166); [pradyumnac protocol.md](https://github.com/pradyumnac/aula-f99-controller/blob/main/docs/reference/f99/protocol.md)
- dnviti: "CMD 0x05 - Get Device Identity (PSD)". The F99 Pro reply is data `03 00 00 00 01 58`, then `01` ("Device status") — [dnviti PROTOCOL.md](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md)
- Model-code table (source: leisiji/AulaSofwareLinux via OpenKey):

  | Model code | Model |
  |---|---|
  | `03 00 00 00 00 cd` | F75 |
  | `03 00 00 00 00 8f` | F87 |
  | `03 00 00 00 01 0b` | F87 PRO |
  | `03 00 00 00 00 a9` | F87 PRO Wired |
  | `03 00 00 00 00 a4` | F99 |
  | `03 00 00 00 01 58` | F99 Pro |
  | `03 00 00 00 00 9a` | F99 Wired |
  | `03 00 00 00 03 7c` | H108 |

  RK codes look like `0a 00 00 00 00 00` (R75) and `06 00 00 00 00 23` (M87) — [OpenKey by-tech/models.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/by-tech/models.ts)
- RK's decompiled app calls 0x05 `GetPassword`, a "6-byte auth handshake" sent on connect, and the wired 0x82 `GetPassword` returns a "6 bytes — pairing identifier ('psd')" — [rk-m87-sync PROTOCOL.md](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md)
- OpenKey says "Over Bluetooth (3554:FA07 / FA08), 0x05 is dongle-only and gets no reply". On 2.4 GHz it tries 0x05 first and falls back to 0x4A — [OpenKey protocol.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts)

**Firmware version:**
- dnviti: request `[0x13, 0x0B, 0x00 …]`. The reply has cmd byte **0x0A** with 4 data bytes: `[5]` firmware version (0x05), `[6]` battery (0x64 = 100%), `[7]` connection type (0x01 = wireless) — [dnviti PROTOCOL.md](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md). OpenKey decodes the same: `firmware = data[0]`, `battery = data[2]==0x01 ? data[1] : null` — [OpenKey protocol.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts)
- RK M87 instead labels 0x4A "GetVersion — Read 2-byte firmware version (lo, hi)" — [rk-m87-sync PROTOCOL.md](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md). **This conflicts with the AULA sources, which read 0x4A as battery.**

**Battery / charging:**
- AulaTray builds `request[0]=0x13; request[1]=0x4A;` with bytes 2..18 zero and `request[19] = sum(request[0..18])`, i.e. `13 4A 00 … 5D`. It accepts a reply with `buffer[0]==0x13 && buffer[1]==0x4A`, reads `battery = buffer[5]` and sets `Charging if buffer[6]==0x10`. Timeout is 600 ms with up to 3 reads, and it reports "Sleeping" after 2 failed polls (~7 s) — [AulaTray DongleTransport.cs](https://github.com/brhnshn/AulaTray/blob/main/AulaTray/Transports/DongleTransport.cs)
- aula-f75-hub/lumen75/OpenKey send `13 4A 01 00 00 … 5E` (the lumen75 test asserts byte 19 = 0x5E). The reply payload `64 01` means battery 100%. aula-f75-hub marks the battery meaning "unconfirmed at lower charge" — [aula-f75-hub protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md); [lumen75 protocol.rs](https://github.com/whiskey00/lumen75/blob/main/src-tauri/src/protocol.rs)
- RK M87: `07` GetDongleStatus is "a read with no side effects; payload byte 1 is 1 while the keyboard is awake and 0 while it sleeps". The wired 0x87 `GetPower` returns "2 bytes — battery + charging status" — [OpenKey rk-m87.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/rk-m87.ts); [rk-m87-sync PROTOCOL.md](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md)
- Wired-mode battery per AulaTray: feature report `06 84 00 00 01 00 80 …` (520 bytes) via HidD_SetFeature, then HidD_GetFeature, with battery = `resp[134]` if 10..100. Its glossary calls this the Sinowealth `0x06, 0x84` feature report — [AulaTray WiredTransport.cs](https://github.com/brhnshn/AulaTray/blob/main/AulaTray/Transports/WiredTransport.cs); [AulaTray CONTEXT.md](https://github.com/brhnshn/AulaTray/blob/main/CONTEXT.md)

**RGB lighting (persistent), LED block 0x44/0x04, 128 bytes, aula-f75-hub on the F75:**

| Offset | Meaning |
|---|---|
| 10 | Hardware effect number |
| 15 | Windows key lock (0/1) |
| 18 | Side-light mode |
| 24 | Sleep timer in 30 s units; 0 = never |
| 26 | Knob mode |
| 27 | OS mode: 0 Win, 1 Android, 2 Mac |
| 58 + 2·(hw−1) | `[brightness 0-9, (speed 0-4 << 4) \| color]` |
| 126-127 | `5A A5` signature |

- Colours: 0 red, 1 green, 2 blue, 3 yellow, 4 purple, 5 cyan, 6 white, 7 multicolour.
- Firmware effect numbers: 1 static, 2 breathing, 3 spectrum, 4 row ripple, 5 raindrops, 6 slow wave, 7 ripple, 8 twinkle, 10 snake, 11 stream, 12 reactive, 13 center wave, 15 rainbow wheel, 16 waterfall, 17 flicker, **32 custom per-key**. "The official app's `LedOpt` names and numbering do **not** match the firmware."

— [aula-f75-hub protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md). dnviti gives a different layout for the F99 Pro (offset 1 = effect ID, offset 3 = brightness 0-4, a different UI→HW effect table). OpenKey says dnviti's "write offsets unconfirmed and contradict the verified cable layout" — [dnviti PROTOCOL.md](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md); [OpenKey AULA_F99.md](https://github.com/BakulBd/OpenKey/blob/main/docs/AULA_F99.md)

**Effect palettes 0x49/0x09:** 490 bytes = 23 palettes × 7 colours × RGB, plus a 7-byte tail (factory `03 00 00 00 00 cd 01`, i.e. it contains the model code). Palette n belongs to effect n — [aula-f75-hub protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md); OpenKey reads the identity from palette bytes 483..488 — [OpenKey protocol.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts)

**Per-key RGB 0x42/0x02:** 378 bytes, planar R[126] G[126] B[126]. It is shown when effect 32 is active, and 27 packets on read — [aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md); [OpenKey](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts)

**Live (volatile) RGB 0x88**, "SetRealData" in the app: no echo, not stored, reverts after ~1.5-2 s.
- sub 2 = `R G B` for the whole board. Frame `13 88 01 00 23 RR GG BB … sum`; red = `… 0xbe`.
- sub 1 = groups of `R G B count index…` (≤200 bytes per frame). Unlisted keys are dark.
- sub 0 does nothing on the F75.

— [aula-f75-hub protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md); [OpenRGB #5166](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/5166); OpenKey `buildLiveSolidPacket`: `p[3] = (2 << 4) | 3` (payload-relative) — [OpenKey protocol.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts)

**Keymap 0x41/0x01:** 4-byte entries `[type, modifier_bits, ?, HID_usage]`, 126 matrix positions, sub = layer.
- type 0x00: key + modifiers (01 LCtrl … 80 RWin)
- type 0x02: consumer (e.g. `02 00 00 E9` vol+)
- type 0x03: macro, `[03, mode, count, macro index]`
- type 0x07: special (e.g. `07 00 00 08` = 2.4G, `07 00 00 04` = factory reset when held)
- type 0x08: lighting functions (e.g. `08 03 01 00` brightness up)
- type 0x0D: Fn

— [aula-f75-hub protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md); matrix layout and FN codes for the F99 Pro — [dnviti PROTOCOL.md](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md)

**Macros 0x43/0x03:** 512-byte store.
- Header `[address u16 LE, size u16 LE]` per macro.
- Each macro is `[name length][name][event × n]`.
- Each event is `[(kind<<4)|delay[19:16]|0x80 if release, delay[15:8], delay[7:0], code]`, with kind 0 key, 1 modifier, 2 mouse button, 3/4 move X/Y, 5 wheel.
- Firmware quirk: it writes `5A A5` over bytes 126-127.

— [aula-f75-hub protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md). dnviti instead calls 0x43 the "FN layer" read — [dnviti](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md) (**conflict**; aula-f75-hub's is hardware-verified on the F75).

**Factory reset:** wireless `0x06`, no reply. Holding Fn+Esc also factory-resets — [aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md). RK: "0x06 ResetDevice — Empty payload" — [rk-m87-sync](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md)

**Profiles:** the app labels 0x0A/0x4A "Profile", but the only observed content is battery-like (`64 01`) — [aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md). dnviti says LED offset 0 is a "Profile/mode selector" (unverified) — [dnviti](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md)

**Other settings in the LED block:** sleep timer (offset 24, 30 s units; OpenKey clamps 0..40), Win-lock (offset 15) — [OpenKey protocol.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts)

**Wired (USB cable, 258A:010C) for comparison:**
- One 520-byte feature report 0x06: `[0] 06 [1] cmd [2] sub [3] 0 [4] total [5] index [6..8] length LE [8..] data`.
- Commands: read LED `0x84` / write `0x04`; keymap read `0x83`; palettes `0x8a`/`0x0a`; per-key `0x86`/`0x06`; real-time `06 08 00 00 01 00 7a 01`.

— [aula-f75-hub protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)

### Inferences
- For "which keyboard is behind the dongle", send the read-only `0x05`. Each of these is one single-packet read:

  | Purpose | Frame |
  |---|---|
  | Model code | `13 05 01 00 00 … 00 19` |
  | Battery and state | `13 4A 01 00 00 … 00 5E` |
  | Settings block (10 packets) | `13 44 01 00 00 … 00 58` |

  Checksums are computed from the documented rule and are my arithmetic: 0x13+0x05+0x01 = 0x19 (matches OpenRGB), 0x13+0x4A+0x01 = 0x5E (matches the lumen75 test), 0x13+0x44+0x01 = 0x58.
- Battery state byte: AulaTray's `0x01` = discharging / `0x10` = charging matches aula-f75-hub's observed `64 01` at full charge while unplugged. Still, only AulaTray claims the 0x10 charging value.
- Model codes ending `…00 cd` (F75) and `…00 a4` (F99) are the most likely answers for an AULA board. An unknown code would point to an AJAZZ, RK or other BY Tech OEM board.

### Gaps
- No source confirms a command that switches on-board profiles.
- No firmware-version command is confirmed for the F75 over 0x13. 0x0B's semantics differ between AULA (read) and RK (write).
- No source decodes the 7-byte feature report 0x06 on FF04. dnviti only observed the constant `06 00 02 00 ed 00 e2 58`, whose last byte 0x58 matches the F99 Pro PSD's last byte.
- Battery reporting at low charge and the charging flag are only weakly verified.
- AJAZZ-specific (non-AULA) model codes on FA09 are unknown.

---

## 4. Packet format, checksums, handshakes, dongle forwarding, timing and ack behaviour

### Takeaway
- **Frame:** 20 bytes = report ID 0x13 + 19 bytes: `13 | cmd | total(count) | index | (sub<<4)|len | data[14] | sum`. The checksum is the 8-bit sum of bytes 0..18, report ID included.
- **Reads:** one request is answered by a burst of `total` packets that must be reassembled by index.
- **Writes:** data goes in 14-byte chunks, each **echoed** back as an ack. Bit 7 of the reply's count byte means error.
- **Live and reset commands** (0x88, 0x8E, 0x06) get no reply.
- **Handshake:** the vendor apps send 0x05 (PSD/identity) and 0x07 first. No authentication is required for reads in the open-source tools.
- **Forwarding:** the dongle relays frames to the keyboard over the radio. When the keyboard sleeps there is no reply.

### Cited Findings
- aula-f75-hub frame:
  ```
  [0] 0x13
  [1] command (read = write | 0x40)
  [2] packet count (bit 7 set in a reply = error)
  [3] packet index (0..)
  [4] (sub << 4) | payload_length (≤14)
  [5..18] payload
  [19] sum([0..18]) & 0xFF
  ```
  "The keyboard **echoes every packet back** as an acknowledgement. Commands with bit 7 set, and 0x06, get no reply. The official app waits ~15 ms between packets." Reads: send `[0x13, cmd|0x40, 1, 0, sub<<4, 0…, sum]`, and the reply arrives in several packets to be reassembled by index `[3]` — [aula-f75-hub docs/protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)
- RK decompile (same framing): `[2] numPackages`, `[3] packageIndex`, `[4] meta = (board << 4) | dataLen` with board "usually 0", `[19] crc = sum(packet[0:19]) & 0xFF`. Example: a 128-byte profile is 10 packets (9 × 14 + 1 × 2). `CDev3632::SendCMD` sets `packet[2]=1; packet[3]=0`. Response validation checks that cmdId matches, the CRC is correct and packageIndex is in sequence — [rk-m87-sync PROTOCOL.md](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md)
- OpenKey (payload-relative, i.e. offsets −1):
  - request `[cmd, total, index, (sub << 4) | len, data(<=14), sum]`
  - reply `[cmd, (err << 7) | total, index, (sub << 4) | len, data(<=14), sum]`
  - `sum = (0x13 + sum(payload[0..17])) & 0xFF`

  It treats a reply as valid only if it is 19 bytes, echoes the command, has a valid checksum and no error flag. "WebHID delivers input reports without their ID" — [OpenKey protocol.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts); [OpenKey AULA_F99.md](https://github.com/BakulBd/OpenKey/blob/main/docs/AULA_F99.md)
- Checksum validation by the device: "Request checksums are NOT validated by the device" — [dnviti PROTOCOL.md](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md); "the receiver does not check it; OpenKey sends it" — [OpenKey AULA_F99.md](https://github.com/BakulBd/OpenKey/blob/main/docs/AULA_F99.md). For the RK M87, OpenKey notes "The source does not check the reply's sum", and an error reply has cmd|0x80 — [OpenKey rk-m87.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/rk-m87.ts)
- The count byte in requests varies: AulaTray sends `13 4A 00 …` (count 0) and reports it working — [AulaTray DongleTransport.cs](https://github.com/brhnshn/AulaTray/blob/main/AulaTray/Transports/DongleTransport.cs). Others send count 1 — [aula-f75-hub](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)
- Multi-packet reads: "The host sends a single command, and the device streams back all pages automatically". Data per page is 14 bytes in bytes 5-18. LED page = 10 pages; keymap = 36 pages (0x24) — [dnviti PROTOCOL.md](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md)
- Packet loss and retries. "The keyboard ignores the index field of a read request and always resends the whole reply". Over Bluetooth, multi-packet replies lose packets, so the reader repeats the request with a 0-50 ms random delay. "Right after a write the keyboard is busy saving and loses even more, so reads wait 0.5 s after a write" — [aula-f75-hub protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)
- OpenKey timing: settle 250 ms (2.4G) or 450 ms (BT) after a write before reading. Defaults: 1000 ms timeout, 250 ms burst gap, 4 retries on 2.4 GHz (24 on BT). Writes wait for an echo ACK with a matching index, retry 5× (8× on BT) with backoff `80*attempt` ms, and sleep 15 ms between chunks. Over BT it sends `attempt % 4` extra 0x4A probes to "shift radio phase" — [OpenKey protocol.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts)
- Live 0x88 timing: "Gap between packets: 0-1 ms: nothing shows at all. 2-3 ms: frames play but some are silently lost … 5 ms: smooth … 8 ms: … stepped". Keep frames to about 9 packets (126 bytes) — [aula-f75-hub protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md); `LIVE_GAP_MS = 5`, `LIVE_BUDGET = 126` — [lumen75 protocol.rs](https://github.com/whiskey00/lumen75/blob/main/src-tauri/src/protocol.rs)
- **Dropped key-release quirk:** "While the keyboard answers configuration traffic it can drop the **key release** report of a key pressed at that moment". aula-f75-hub only sends a command once all keys are up and the keyboard has been idle for 0.4 s. The boot interface also sends three `00 00 01 00…` ErrorRollOver reports after every key release ("firmware quirk and harmless") — [aula-f75-hub protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)
- Handshake and connect flow in the RK vendor app: (1) detect via SetupAPI, (2) read KB.ini for the PID, (3) open handle, (4) "Calls `GetPassword` (cmdId 0x05) — 6-byte auth handshake", (5) read firmware version, (6) optionally send SysParam 0x0B — [rk-m87-sync PROTOCOL.md](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md). In the AULA F99 captures, `0x07` is "sent first by the software, purpose unknown" — [OpenRGB #5166](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/5166)
- Dongle versus keyboard: "The dongle stays enumerated even when the keyboard's radio is off, so enumeration alone cannot tell you which link the keyboard uses" — [pradyumnac protocol.md](https://github.com/pradyumnac/aula-f99-controller/blob/main/docs/reference/f99/protocol.md). The RK dongle answers 0x07 with 1 = keyboard awake and 0 = asleep/away — [rk-m87-sync](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md). AulaTray treats no reply as sleeping ("klavye uykuda") — [AulaTray DongleTransport.cs](https://github.com/brhnshn/AulaTray/blob/main/AulaTray/Transports/DongleTransport.cs)
- The RK app's `CDev3632::AccessData` splits data into 14-byte chunks, writes via WriteFile and reads the response. Parameters include "retry flag (0xf = retry enabled)" and "inter-packet delay (ms)" — [rk-m87-sync PROTOCOL.md](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md)
- The user-observed descriptor matches dnviti's interface-1 table exactly (0x13 19 B in/out on FF02; 0x05 consumer 2 B; 0x03 system 1 B; 0x04 NKRO 20 B; 0x07 mouse 7 B; 0x06 feature 7 B on FF04). EP2 IN interrupt, 21 bytes, 1 ms — [dnviti PROTOCOL.md](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md)
- Read the 0x06 feature report only (GET): dnviti read it as `06 00 02 00 ed 00 e2 58`, "read-only status register … does NOT serve as the command/control channel" — [dnviti PROTOCOL.md](https://github.com/dnviti/aula-x99-pro-driver-linux/blob/master/PROTOCOL.md)

### Inferences
- **macOS implementation sketch (my inference, not from a source).** Match VID 0x3554 / PID 0xFA09 with primary usage page 0xFF02 / usage 0x02 (interface 1).
  - Send with an output report: `IOHIDDeviceSetReport(kIOHIDReportTypeOutput, 0x13, buf, 20)` with buf[0] = 0x13. This follows the standard IOKit convention when report IDs are used.
  - Receive replies via `IOHIDDeviceRegisterInputReportCallback` and filter reports starting with 0x13. Interface 1 also carries consumer, NKRO and mouse input reports.
  - No macOS implementation exists in any project found. aula-f75-hub's macOS backend is an unimplemented stub.
- Interface 1 also contains keyboard (NKRO) and mouse collections. On macOS, opening it may therefore trigger the Input Monitoring (TCC) permission prompt. **Unverified.**
- Do not issue the next command until the previous one's echo or reply has arrived or timed out. Avoid sending while keys are held.

### Gaps
- No source documents a separate dongle-level "keyboard paired/linked" query for the AULA FA09 receiver. RK's 0x07 is the analogue, but the AULA tools refuse to send 0x07.
- No source describes whether the Compx dongle itself validates or buffers frames, or what its forwarding latency is.
- No macOS-specific testing was found.

---

## 5. Risky commands (firmware update, bootloader, factory reset) to avoid

### Takeaway
Never send over the radio: **0x06** (factory reset), **0x01/0x03** (keymap/macro writes; a radio write once bricked typing on an F75 until reflash), **0x07** and **0x8E** (unknown), or **0x0B** (a write on RK platforms). Treat the **0x06 feature report on FF04** as read-only. On the cable, never send `0x88/0x8B/0x8E/0x91`. Never send SinoWealth ISP feature reports (`05 75`, `05 C9 60`, `05 45…`), which erase firmware. No public source documents the Compx dongle's own firmware-update mechanism.

### Cited Findings
- "**Settings are only written over the USB cable** … Over the radio packets get lost, and a radio write is known to have left another F75 unable to type until its firmware was reflashed. Reading, backups and live animations still work wirelessly." The tool "only sends configuration commands it understands. Anything else (reset, firmware, bootloader) is refused" — [aula-f75-hub README](https://github.com/bakiakyol/aula-f75-hub/blob/main/README.md). The safety tests refuse `CMD_RESET (0x06), 0x07, 0x0B, 0x0A, 0x08` and also `0x48` — [aula-f75-hub tests/test_safety.py](https://github.com/bakiakyol/aula-f75-hub/blob/main/tests/test_safety.py)
- OpenKey: "Opcodes OpenKey never sends wirelessly (factory reset, radio keymap/macro writes, unknown)": `FORBIDDEN = [0x01, 0x03, 0x06, 0x07, 0x8e]`. It sends 0x0B only when the 0x05 model code is a known AULA model, because "RK's L-series receivers share 3554:FA09, and on RK's platform the same byte sets the screen clock". It never sends 0x0B over Bluetooth — [OpenKey protocol.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/protocol.ts)
- RK M87 receiver: "`01`–`04`, `09` and `12` write the keyboard's settings, `06` resets it, and `0C`–`0F` reset or freeze the screen clock"; "0x0C–0x0F ⚠ dangerous … DO NOT scan" — [OpenKey rk-m87.ts](https://github.com/BakulBd/OpenKey/blob/main/packages/protocols/src/families/aula-receiver/rk-m87.ts); [rk-m87-sync PROTOCOL.md](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md)
- A cautionary example of a "harmless probe" that was not harmless: an earlier daemon sent cmd 0x09 with `[0x0E, 0xDE, 0xAD]` as a ping. "That is actually `SetLedRgbTab`, so each session wrote those three bytes into the keyboard's LED color-table at flash offset `0xA800`" — [rk-m87-sync PROTOCOL.md](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md)
- Wired: "`0x88`, `0x8b`, `0x8e`, `0x91` return firmware code and are never sent; wired `0x06` is not the wireless factory reset" — [aula-f75-hub protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md)
- SinoWealth ISP / firmware update on RK (Update.exe, "Sinowealth 8805 USB update tool"):
  - Control channel is feature report 0x05 (6 B); bulk is feature report 0x06 (2050 B).
  - The keyboard enters the bootloader on `[0x05, 0x75]`. The dongle/"BLE" upgrade entry is `[0x05, 0xC9, 0x60, …]`.
  - "`'E'` (`[0x05, 0x45*5]`) **erases the entire user firmware** … not a benign 'enter ISP' handshake".
  - Other control ops: 'R'/'W'/'e'/'r'/'w'/'U'/'Z' (0x5A = reset).
  - The RK dongle MCU is a SinoWealth SH68F90A with an integrated 2.4 GHz radio.

  — [rk-m87-sync PROTOCOL.md](https://github.com/ElXreno/rk-m87-sync/blob/main/docs/PROTOCOL.md)
- Sleep "never" (LED offset 24 = 0) is refused by aula-f75-hub because "a keyboard that never sleeps drains its battery with the lights on" — [aula-f75-hub README](https://github.com/bakiakyol/aula-f75-hub/blob/main/README.md)
- The LED block and pages carry a `5A A5` signature. Tools refuse to write a block without it, and the firmware overwrites bytes 126-127 of the macro store with `5A A5` — [aula-f75-hub protocol.md](https://github.com/bakiakyol/aula-f75-hub/blob/main/docs/protocol.md); `test_damaged_led_block_refused`, `test_page_without_signature_refused` in [aula-f75-hub tests/test_safety.py](https://github.com/bakiakyol/aula-f75-hub/blob/main/tests/test_safety.py)
- A third-party tool's claim that 3554:F51A-D were AJAZZ mouse PIDs turned out to be "fictional". This shows that community PID tables on this VID can be wrong — [ajazz-control-center devices.yaml](https://github.com/Aiacos/ajazz-control-center/blob/develop/docs/_data/devices.yaml)

### Inferences
- The safe read-only set for a first macOS prototype is 0x05, 0x4A, and 0x44 (plus 0x41/0x42/0x49 for backup). The 0x0B version read is safe only after 0x05 has returned a known AULA code.
  - Live 0x88 frames are non-persistent and low risk.
  - Persistent writes (0x04/0x09/0x02) have been done over 2.4 GHz with per-chunk echo ACK and read-back (OpenKey, lumen75), but aula-f75-hub deliberately avoids radio writes. Keymap/macro writes over radio should be avoided.
- The user's receiver exposes a **feature report 0x06** on vendor page 0xFF04. On SinoWealth parts, report 0x06 is the ISP bulk channel, though that is a different device and size. Its purpose on the Compx dongle is undocumented, so SET_FEATURE on 0x06 should be considered potentially dangerous. Only GET_FEATURE has been observed in public (dnviti).

### Gaps
- No public documentation of the Compx FA09 dongle's firmware-update / DFU entry sequence or pairing commands was found.
- No list exists of which 0x13 opcodes the dongle itself handles versus forwards to the keyboard.
- No source covers recovery for a Compx dongle that has been mis-flashed.
