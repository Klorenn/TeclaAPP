# Razer Blade 2020 built-in keyboard: HID lighting protocol notes

Retrieved 2026-12-15 from the default branches. Line numbers are from that snapshot and will drift; function names are the stable reference.

Labels: **[SRC]** = CONFIRMED-IN-SOURCE (file + function given). **[INF]** = INFERRED (reasoning given). **[NF]** = NOT FOUND.

Short names for sources (all read as raw files):
- OR-kbd = OpenRazer `driver/razerkbd_driver.c` https://github.com/openrazer/openrazer/blob/master/driver/razerkbd_driver.c
- OR-kbdh = OpenRazer `driver/razerkbd_driver.h`
- OR-cc = OpenRazer `driver/razerchromacommon.c`
- OR-common = OpenRazer `driver/razercommon.c` / `razercommon.h`
- OR-d = OpenRazer `daemon/openrazer_daemon/hardware/keyboards.py`, `.../hardware/device_base.py`, `.../dbus_services/dbus_methods/chroma_keyboard.py`, `.../keyboard.py`
- OR-wiki = https://github.com/openrazer/openrazer/wiki/Reverse-Engineering-USB-Protocol and .../wiki/Using-the-keyboard-driver
- ORGB-ctl = OpenRGB `Controllers/RazerController/RazerController/RazerController.cpp` + `.h` https://gitlab.com/CalcProgrammer1/OpenRGB/-/tree/master/Controllers/RazerController
- ORGB-dev = OpenRGB `Controllers/RazerController/RazerDevices.cpp` / `RazerDevices.h`
- ORGB-det = OpenRGB `Controllers/RazerController/RazerControllerDetect.cpp`, `DetectionManager.h/.cpp` (root), `RazerDeviceGuard.cpp`
- RLC-nd = Razer-Linux/razer-laptop-control-no-dkms (archived) `razer_control_gui/src/daemon/device.rs`, `data/devices/laptops.json`, `src/daemon/kbd/board.rs` https://github.com/Razer-Linux/razer-laptop-control-no-dkms
- RLC-old = rnd-ash/razer-laptop-control (archived) `driver/src/core.c`, `chroma.c`, `fancontrol.c` https://github.com/rnd-ash/razer-laptop-control
- POLY = polychromatic `data/devicemaps/*.svg`, `maps.json` https://github.com/polychromatic/polychromatic
- hidapi-win = libusb/hidapi `windows/hid.c` (tag hidapi-0.16.0)

Official spec: Razer publishes no USB/HID protocol specification that I could find; everything below comes from reverse-engineered open-source code. [NF for any official HID doc]

---

## 1. Devices

Vendor id for all: **0x1532** (OR-common `USB_VENDOR_ID_RAZER`). [SRC]

### 1a. The 2020 family

| PID | OpenRazer constant (OR-kbdh) | OpenRazer name (OR-kbd `razer_attr_read_device_type`) | OpenRGB name (ORGB-det) | Lighting per OpenRazer driver probe | Matrix per OpenRazer daemon | OpenRGB zone (ORGB-dev) |
|---|---|---|---|---|---|---|
| 0x0252 | BLADE_STEALTH_EARLY_2020 | Razer Blade Stealth (Early 2020) | Razer Blade Stealth (2020) | single zone | no matrix | SINGLE 1x1 |
| 0x0253 | BLADE_15_ADV_2020 | Razer Blade 15 Advanced (2020) | Razer Blade 15 (2020 Advanced) | per-key + logo | HAS_MATRIX, 6x16 | MATRIX 6x16 |
| 0x0255 | BLADE_EARLY_2020_BASE | Razer Blade 15 Base (Early 2020) | Razer Blade 15 (2020 Base) | single zone | no matrix | LINEAR 1x16 |
| 0x0256 | BLADE_PRO_EARLY_2020 | Razer Blade Pro (Early 2020) | Razer Blade Pro 17 (2020) | per-key + logo | HAS_MATRIX, 6x16 | MATRIX 6x16 |
| 0x0259 | BLADE_STEALTH_LATE_2020 | Razer Blade Stealth (Late 2020) | Razer Blade Stealth (Late 2020) | single zone | no matrix | LINEAR 1x16 |
| 0x0268 | BLADE_LATE_2020_BASE | Razer Blade 15 Base (Late 2020) | Razer Blade 15 (Late 2020) | single zone | no matrix | MATRIX 6x16 |
| 0x026A | BOOK_2020 | Razer Book 13 (2020) | Razer Book 13 (2020) | single zone | no matrix | MATRIX 6x16 (with a laptop key-layout overlay) |

All rows [SRC]. Model numbers seen in issue reports: 0x0253 = RZ09-0330 (openrazer issue #1963 lsusb), 0x0268 = RZ09-0351 (issues #1524, #1608, #2042). [SRC, issue text]

**Blade 15 Advanced "late 2020": no separate PID exists in either OpenRazer or OpenRGB.** The next Advanced PID is 0x026D (Early 2021). [SRC: absence in OR-kbdh and ORGB-dev] Whether a late-2020 Advanced unit enumerates as 0x0253 is [NF].

**Disagreements (important for capability detection):**
- 0x0268 and 0x026A: OpenRazer treats them as single-zone (no custom frame, no wave); OpenRGB treats them as full 6x16 per-key matrices. OpenRazer support for 0x0268 was added in PR #2400 (2025), tested only with static/spectrum/breath/reactive via Polychromatic; Book support (PR #1435) tested brightness, breath, spectrum, static, off. Neither project documents a test of per-key frames on these two. I trust **neither** for per-key: treat per-key on 0x0268/0x026A as unverified until tested on hardware (read-back cannot verify it, see §4). [INF]
- 0x0255 and 0x0259: OpenRGB drives them as a 1x16 "linear" strip through the per-row custom-frame command (row 0, columns 0..15). OpenRazer exposes no custom frame for them. [SRC both] Whether the firmware honours it is [NF]; the hardware is single-zone per both projects' naming and OpenRazer's capability list, so a 16-cell frame is at best equivalent to one colour. [INF]
- 0x0252 vs 0x0259: OpenRGB models Early as 1x1 and Late as 1x16 although OpenRazer treats both identically (PR #1371 copied 0x0252's support verbatim for 0x0259). [SRC]

### 1b. Neighbours (context)

| PID | Constant | Name (OpenRazer) | Notes |
|---|---|---|---|
| 0x023A | BLADE_2019_ADV | Blade 15 (2019) Advanced | 6x16 matrix, same driver paths as 0x0253 (no logo in daemon) |
| 0x0246 | BLADE_2019_BASE | Blade 15 (2019) Base Model | single zone |
| 0x024A | BLADE_STEALTH_LATE_2019 | Blade Stealth (Late 2019) | single zone |
| 0x024B | BLADE_ADV_LATE_2019 | Blade Advanced (Late 2019) | 6x16 + logo |
| 0x024C | BLADE_PRO_LATE_2019 | Blade Pro (Late 2019) | 6x16 + logo |
| 0x024D | BLADE_STUDIO_EDITION_2019 | Blade 15 Studio Edition (2019) | 6x16 |
| 0x026D | BLADE_15_ADV_EARLY_2021 | Blade 15 Advanced (Early 2021) | 6x16 + logo |
| 0x026E | BLADE_17_PRO_EARLY_2021 | Blade 17 Pro (Early 2021) | 6x16 + logo |
| 0x026F | BLADE_15_BASE_EARLY_2021 | Blade Base (Early 2021) | single zone |
| 0x0270 | BLADE_14_2021 | Blade 14 (2021) | 6x16 + logo; OpenRGB runs a keep-alive (see §5) |

[SRC: OR-kbdh, OR-d classes]

### 1c. Effects OpenRazer exposes per 2020 model

Driver = sysfs files created in OR-kbd `razer_kbd_probe` (L5569 onward) for the control interface. Daemon = `METHODS` list of the class in OR-d `keyboards.py`. All [SRC].

| PID | Driver effect files | Daemon methods (besides get_device_type) |
|---|---|---|
| 0x0253 Adv | wave, starlight, spectrum, none, reactive, breath, static, custom, custom_frame, logo_led_state | logo get/set, wave, static, spectrum, reactive, none, breath random/single/dual, custom, key_row, starlight random/single/dual, ripple (software) |
| 0x0256 Pro | wave, spectrum, none, reactive, static, custom, custom_frame, logo_led_state (**no breath, no starlight**) | logo get/set, wave, static, spectrum, reactive, none, custom, key_row, ripple (software) |
| 0x0255, 0x0268 Base | none, static, spectrum, breath, reactive | static, spectrum, reactive, none, breath random/single/dual |
| 0x0252, 0x0259 Stealth; 0x026A Book | none, static, spectrum, breath, reactive | static, spectrum, reactive, none, breath random/single (no dual in daemon; driver accepts dual) |

Common to every model (same probe, before the per-PID switch): version, firmware_version, device_serial, matrix_brightness, test, device_type, device_mode, kbd_layout. [SRC]

No logo_led_state for Base/Stealth/Book in OpenRazer. RLC-nd `laptops.json` lists feature "logo" for 0x0252, 0x0253, 0x0255, 0x0256, 0x0259, 0x0268 and none for 0x026A. [SRC both; they disagree for the Base/Stealth models. Physical presence of a controllable lid logo on Base/Stealth is NF.]

### 1d. Model-specific special cases in the OpenRazer driver

All [SRC, OR-kbd]:
- `is_blade_laptop()` (L285) returns true for all seven 2020 PIDs. Consequences:
  - brightness uses class 0x0E (not 0x03) — `razer_attr_write_matrix_brightness` L4174 / `razer_attr_read_matrix_brightness` L4363;
  - `razer_set_device_mode()` (L536) returns 0 without sending anything; `razer_attr_write_device_mode` (L4553) is a no-op;
  - serial number comes from DMI (system serial), not from the device — `razer_attr_read_device_serial` L2265;
  - logo uses LED *state* (class 0x03 id 0x00/0x80) instead of LED *effect* — `razer_attr_read/write_logo_led_state` L3888/L3921;
  - no key translation in `razer_event` / raw-event handlers (Fn layer is not touched);
  - USB autosuspend is left enabled for laptops (probe, "Leave autosuspend on for laptops", L6148).
- Report routing `razer_get_report_params` (L345): none of the 2020 PIDs is listed, so they take the **default**: report_index 0x01, response_index 0x01, wait 600 µs (`RAZER_BLACKWIDOW_CHROMA_WAIT_US`).
- Transaction id is **0xFF** for every command sent to the 2020 PIDs (all branches checked: none, wave, spectrum, reactive, static, starlight, breath, custom, custom_frame, brightness, logo, firmware, device_mode, kbd_layout).
- Starlight on Blades ignores user input and always sends "single colour, speed 1, colour 00 FF 00" (`razer_attr_write_matrix_effect_starlight` L3286, the Blade branch).
- `has_inverted_led_state` applies only to 2016-era Blades, not to 2020. 

---

## 2. Report format and transport

### 2a. The 90-byte report (OR-common `struct razer_report`, static_assert size 90) [SRC]

| Offset | Size | Field | Notes |
|---|---|---|---|
| 0 | 1 | status | host→device: 0x00 (new). Device reply: 0x01 busy, 0x02 success, 0x03 failure, 0x04 timeout/no response, 0x05 not supported |
| 1 | 1 | transaction_id | bitfield in OpenRazer (3-bit "device", 5-bit id); used as a whole byte. Device echoes it (ORGB-ctl `razer_usb_query` matches on it) |
| 2 | 2 | remaining_packets | big-endian, 0x0000 for everything here |
| 4 | 1 | protocol_type | always 0x00 |
| 5 | 1 | data_size | number of meaningful argument bytes (≤ 80) |
| 6 | 1 | command_class | |
| 7 | 1 | command_id | bit 7 = direction: 0 = set (host→device), 1 = get. E.g. 0x03 = set brightness, 0x83 = get brightness |
| 8 | 80 | arguments | zero-padded |
| 88 | 1 | crc | XOR of bytes **2..87 inclusive** (OR-common `razer_calculate_crc` L111) |
| 89 | 1 | reserved | 0x00 |

Note OR-wiki describes byte 0 as "0x00 PC→device, 0x02 device→PC"; that is the same field seen from a capture (0x02 = success). [SRC]

### 2b. Transaction id — three sources disagree

| Source | Transaction id used for 2020 Blades |
|---|---|
| OpenRazer driver | 0xFF (every command) [SRC] |
| OpenRGB (`razer_device` entries for all 2020 Blades) | 0x3F [SRC ORGB-dev] |
| razer-laptop-control (both) | 0x1F [SRC RLC-nd `RazerPacket::new`, RLC-old `get_razer_report`] |

All three are used in the field on these laptops, so the firmware evidently accepts any of them. [INF] **Use 0xFF** (OpenRazer is the only one whose per-PID code paths for these exact PIDs were reviewed upstream), and match replies on class+id (+ echoed transaction id).

### 2c. USB control transfer (OpenRazer, kernel) [SRC OR-common `razer_send_control_msg` L20, `razer_get_usb_response` L63]

| | Send | Read |
|---|---|---|
| bmRequestType | 0x21 (class, interface, OUT) | 0xA1 (class, interface, IN) |
| bRequest | 0x09 SET_REPORT | 0x01 GET_REPORT |
| wValue | 0x0300 (report type Feature = 3, report id 0) | 0x0300 |
| wIndex | report_index = **0x01** for these laptops (default branch) | response_index = 0x01 |
| wLength | 90 | 90 |

The OpenRazer driver binds its sysfs files to the interface whose bInterfaceProtocol is Mouse (2) — on these laptops that is **interface 2** (sysfs path `...:1.2` in issue #1871 for 0x0256; descriptor in issue #1608 for 0x0268) — yet addresses wIndex 0x01 in the control request. RLC-old uses wIndex 0x02 (`send_control_message`). RLC-nd opens hidraw for **interface 0** (`discover_devices`). OpenRGB opens **interface 2** through hidapi. All four work in practice, so the firmware does not appear to care which interface number the feature request carries. [SRC for each value; INF for the conclusion]

### 2d. hidapi mapping

- Reports are unnumbered (report id 0): OpenRGB's struct prefixes one `report_id` byte set to 0x00 (`razer_create_report`) and sends **91 bytes** with `hid_send_feature_report`, reads 91 with `hid_get_feature_report`; RLC-nd does the same (91-byte buffer, first byte 0). [SRC ORGB-ctl `razer_usb_send` / `razer_usb_receive`, RLC-nd `send_report`]
- In the 91-byte buffer the CRC covers indices **3..88** and sits at index **89** (OpenRGB comment: indices shifted by the report-id byte). [SRC ORGB-ctl `razer_calculate_crc`]
- The reply buffer you pass to `hid_get_feature_report` must have byte 0 = 0x00 (report id). [SRC]
- Interface to open (OpenRGB, both OSes): **interface 2, usage page 0x0001, usage 0x0002** (`REGISTER_HID_DETECTOR_IPU(..., 0x02, 0x01, 0x02)` for every 2020 Blade; matching in `BasicHIDBlock::compare` checks interface_number, usage_page, usage). [SRC ORGB-det]
- Windows: that collection is a system mouse; hidapi first tries read/write and then **reopens with no access rights**, which still allows feature reports ("System devices, such as keyboards and mice, cannot be opened in read-write mode... feature reports can still be sent and received", hidapi-win `hid_open_path`). Also on Windows, `hid_send_feature_report` pads to the collection's FeatureReportByteLength. [SRC hidapi-win]
- Windows coexistence with Razer software: OpenRGB takes a global named mutex **`Global\RazerLinkReadWriteGuardMutex`** around every feature transfer (RazerDeviceGuard.cpp). [SRC] That this is the mutex Synapse itself uses is [INF] (only implied by the name).
- Interface 2 report descriptor (to confirm the feature report length is 90) is [NF]; issue #1608 shows only wDescriptorLength 94 for interface 2.

### 2e. Waits and retries

| Source | Send→read | Between commands | Retry |
|---|---|---|---|
| OpenRazer | 600 µs after SET_REPORT, then GET_REPORT | mutex-serialised, no extra wait | up to 5 tries, 10 ms sleep between; retry if transfer error or reply class/id/remaining_packets mismatch; **status 0x01 (busy) is accepted as success**; 0x03/0x04/0x05 → error after retries (`razer_send_payload` L451) [SRC] |
| OpenRGB | set commands: fire-and-forget (no read) except receivers; queries: 2 ms before send, 2 ms before each read, up to 25 reads × 3 sends, accept only status ≠ 0x00 and ≠ 0x01 | 1 ms before each custom-frame row and before the "apply" command (`SetLEDs`) [SRC] |
| RLC-nd | 1000 µs then read; 3 attempts; 8 ms sleep after a failed sequence [SRC] |
| RLC-old | comment: "If we send packets too quickly, the EC will ignore them" (core.c `send_control_message`) [SRC] |

Safe choice: send, wait ≥ 1 ms, read, accept 0x02 (and 0x01 like OpenRazer), serialise all commands, ~1 ms gap between commands. [INF]

---

## 3. Lighting commands used for the 2020 Blades

**Family: the classic/standard one — class 0x03, id 0x0A (effect) / 0x0B (frame row) — for every 2020 Blade, Base and Advanced alike.** None of the 2020 PIDs uses the extended class-0x0F family. OpenRazer: every 2020 branch calls `razer_chroma_standard_*`; OpenRGB: every 2020 entry has `RAZER_MATRIX_TYPE_STANDARD`. [SRC both] Base vs Advanced differ only in which effects are offered (§1c), not in command family.

### 3a. Effect command: class 0x03, id 0x0A (OR-cc `razer_chroma_standard_matrix_effect_*`, base builder L208) [SRC]

| Effect | data_size | arg0 (effect id) | Following args |
|---|---|---|---|
| none / off | 0x01 | 0x00 | — |
| wave | 0x02 | 0x01 | arg1 direction: 0x01 or 0x02 (driver clamps to 1..2). Daemon doc: 1 = left→right, 2 = right→left; OR-wiki says "Right or Left". Exact on-screen direction on a Blade is [NF] |
| reactive | 0x05 | 0x02 | arg1 speed (driver clamps 1..4), arg2..4 = R,G,B |
| breathing | 0x08 | 0x03 | arg1 type: 0x01 single (arg2..4 RGB), 0x02 dual (arg2..4 RGB1, arg5..7 RGB2), 0x03 random (no colours) |
| spectrum | 0x01 | 0x04 | — |
| custom frame (apply) | 0x02 | 0x05 | arg1 = storage / frame id: OpenRazer sends 0x00 (NOSTORE) for Blades |
| static | 0x04 | 0x06 | arg1..3 = R,G,B |
| starlight | 0x01 (sic) | 0x19 | arg1 type 0x01 single / 0x02 dual / 0x03 random; arg2 speed (clamped 1..3); arg3..5 RGB1; arg6..8 RGB2. OpenRazer leaves data_size at 0x01 even though it fills args 1..8; for Blades it only ever sends type 1, speed 1, RGB 00 FF 00 |

Reactive speed: driver clamps 1..4, OR-wiki says 1..3 ("1 short, 3 long"). Trust 1..3 as the conservative range. [SRC both; conflict noted]
Byte order inside every colour: R, G, B. [SRC]
OpenRGB builds the same bytes (none ds 0x01 [00]; static ds 0x04 [06 R G B]; spectrum ds 0x01 [04]; wave ds 0x02 [01 dir]; breathing ds 0x08 [03 type ...]; custom ds 0x02 [05 00]). [SRC ORGB-ctl `razer_create_mode_*_standard_matrix_report`] OpenRGB does **not** offer reactive or starlight on standard-matrix devices (those go through the extended family only). [SRC ORGB-ctl comment above `SetModeReactive`]

Worked example (static red, tid 0xFF), 90-byte report: `00 FF 00 00 00 04 03 0A 06 FF 00 00` then zeros up to offset 87, CRC at offset 88 = XOR(bytes 2..87) = 00^00^00^04^03^0A^06^FF^00^00 = **0xF4**, offset 89 = 00. (Arithmetic mine, from the rule above, checked with a script.) [INF]

### 3b. Per-key frame row: class 0x03, id 0x0B (OR-cc `razer_chroma_standard_matrix_set_custom_frame` L450) [SRC]

| Arg | Meaning |
|---|---|
| arg0 | 0xFF ("frame id") |
| arg1 | row index (0..5) |
| arg2 | first column |
| arg3 | last column (inclusive) |
| arg4.. | (last−first+1) × 3 bytes, R,G,B per key |

- data_size: OpenRazer always sends **0x46** (70) regardless of row length; OpenRGB sends 4 + 3×columns (= 0x34 for 16 columns); RLC sends 0x34 too. [SRC] Both work in the field. [INF]
- Max columns per report: arguments are 80 bytes, 4 are header → 76/3 = **25 columns**; OpenRazer refuses (zero-length payload) if longer. For a 16-column Blade, one report per row. [SRC + arithmetic]
- RLC-old/RLC-nd variant: start col 0, end col 0x0F, but RGB written from **arg7** (i.e. column 0's three bytes left zero) for 15 keys — consistent with column 0 having no LEDs (§6). [SRC RLC-old `sendRowDataToProfile`, RLC-nd `set_custom_frame_data`]
- Transaction id for the row command on 2020 Blades: OpenRazer 0xFF; OpenRGB 0x3F. OpenRazer waits for a reply per row by default; its comment says some devices dislike responses to frame requests, but no 2020 Blade is in its no-response list. [SRC OR-kbd `razer_attr_write_matrix_custom_frame` L4611]
- **Commit/display**: rows are only stored; they become visible after the effect command `03 0A` ds 0x02 args `05 00` (custom frame, NOSTORE). OpenRazer daemon sends rows then "custom"; OpenRGB sends all rows then `razer_set_mode_custom()` every frame. [SRC] Sending the apply once and then only rows is what Synapse-like streaming implies but is [NF] for these laptops; OpenRGB re-sends the apply after every frame — do the same.
- VARSTORE (0x01) vs NOSTORE (0x00) for arg1 of the apply: OpenRazer and OpenRGB both use NOSTORE for Blades. OR-wiki: storing frames "can wear down flash memory and there's no benefit". **Always NOSTORE.** [SRC]

### 3c. Brightness — two incompatible-looking variants in the wild

| Variant | Set | Get | Reply | Used by |
|---|---|---|---|---|
| Blade-specific | class 0x0E id 0x04, ds 0x02, args `01 <b>` | class 0x0E id 0x84, ds 0x02, args `01` | brightness in **arg1** | OpenRazer for all Blades (`razer_chroma_misc_set/get_blade_brightness` L993) [SRC] |
| Standard LED brightness | class 0x03 id 0x03, ds 0x03, args `<storage> 05 <b>` | class 0x03 id 0x83, ds 0x03, args `<storage> 05` | brightness in **arg2** | OpenRGB (storage 0x00 NOSTORE, LED 0x05 backlight), RLC-nd (storage 0x01 VARSTORE) [SRC]; RLC-old switched from 0x0E to 0x03 with a "bug ?" comment [SRC] |

Range: 0..255 in both (OpenRazer sysfs 0..255; daemon maps 0..100 % → 0..255 with rounding; OpenRGB max 255 for these PIDs). [SRC] Which variant the 2020 firmware treats as canonical (e.g. which one the Fn brightness keys update) is [NF]. Recommendation: use the OpenRazer 0x0E pair (written for laptops specifically, since 2016 Blade Stealth, commit 4718cc85) and verify the read-back matches what you wrote. [INF]

### 3d. Lid logo (only 0x0253 and 0x0256 in OpenRazer) [SRC OR-kbd L3888–L3956, OR-cc `razer_chroma_standard_set_led_state` L83]

- On/off: class 0x03 id 0x00, ds 0x03, args `01 04 <0|1>` (VARSTORE, LOGO_LED 0x04, state; builder clamps state to 0..1).
- Read: class 0x03 id 0x80, ds 0x03, args `01 04`; state in reply **arg2**.
- Mode 2: class 0x03 id 0x02 (set LED effect), ds 0x03, args `01 04 02`. OpenRazer comments call it "blink" and "undocumented"; the classic effect enum names 0x02 "breathing", 0x01 "blinking"; RLC-nd uses it for a "breathing" logo and sends effect 0x00 (static) before state 1. [SRC; naming conflict unresolved → NF what 0x02 looks like]
- No colour or brightness for the logo (OR-wiki: "No brightness control is available"; issue #1963 on 0x0253: only on/off works, and the logo comes back on after every reboot). [SRC]
- 0x0256 logo: OpenRazer issue #1871 says the original contributor's unit had a broken logo, so support was added later without a documented hardware test. [SRC]

---

## 4. Reading back

| What | Command | Reply | Status for 2020 Blades |
|---|---|---|---|
| Firmware version | class 0x00 id 0x81, ds 0x02 | arg0 major, arg1 minor ("v%d.%d") | [SRC OR-kbd L2301, ORGB-ctl `razer_get_firmware`] |
| Serial | class 0x00 id 0x82, ds 0x16 | 22 ASCII bytes in args | OpenRazer **does not ask the device** on Blades (uses DMI system serial); OpenRGB asks the device. Whether the Blade returns a meaningful serial is [NF] |
| Device mode | class 0x00 id 0x84, ds 0x02 | arg0 mode, arg1 param | read is sent normally on Blades [SRC]; OpenRGB uses it as a harmless keep-alive on Blade 14 2021/2022 [SRC] |
| Keyboard layout | class 0x00 id 0x86 (OpenRazer ds 0x02; OpenRGB ds 0x00) | arg0 layout id (1 US, 3 German, 4 French, 6 UK, 7 Nordic, 12 Japan, … per ORGB-ctl enum), arg1 variant (0x00 black, 0x80 quartz, 0x82 mercury) | [SRC OR-kbd `razer_attr_read_kbd_layout` L516, ORGB-ctl `razer_get_keyboard_info`] — use it to choose ANSI vs ISO maps |
| Brightness | see §3c | | [SRC] |
| Logo state | see §3d | | [SRC] |
| Current effect / colour / frame | — | — | **[NF] — no source reads it.** Every effect sysfs file is write-only (OR-wiki marks each "Write only"); the OpenRazer daemon keeps its own persisted copy and re-applies it (`restore_effect` in device_base.py); OpenRGB never reads modes back. Treat effect state as **write-only**. |
| Supported-effects query | class 0x0F id 0x80/0x81 | | OpenRGB uses it only for extended-matrix devices, **not** for these Blades. Do not send. [SRC ORGB-ctl `razer_get_supported_effects`] |

---

## 5. Persistence and device mode

- Effect after reboot/power-off: [NF] as a hardware fact. Evidence that software must re-apply: OpenRazer daemon restores effect and brightness at start and on resume (device_base.py `restore_effect`/`restore_brightness`, `_resume_device`); logo state is lost on every reboot on 0x0253 (issue #1963). [SRC] Assume nothing persists reliably; store state in the app and re-apply. [INF]
- Suspend / lid close / screensaver: OpenRazer daemon itself sets brightness to 0 on screensaver and restores afterwards (`RazerDeviceBrightnessSuspend`, `disable_brightness`); PR #2020 notes "Suspend may power down a keyboard" (desktop context). Laptop-specific suspend behaviour [NF]. [SRC]
- Lighting timeout: OpenRGB polls device mode every 2.5 s only for Blade 14 2021/2022 "to prevent RGB from timing out"; not applied to 2020 models. [SRC] Whether 2020 models time out under custom frames is [NF].
- Fn brightness keys / firmware changing brightness: [NF]. OpenRazer does no key translation on Blades, i.e. the Fn layer is handled below the OS. [SRC/INF]
- Firmware revisions matter: issue #1992 (Blade 15 2022) — static effect broken on keyboard firmware 1.1, fixed after a Razer firmware/BIOS update. [SRC] Read and log firmware version.
- **Device mode (class 0x00 id 0x04)**: OpenRazer never sends it to a Blade — both the probe-time "normal mode" and the daemon's "driver mode" requests are turned into no-ops by `is_blade_laptop`. It is **not needed for lighting**. Known modes: 0x00 normal, 0x03 driver, 0x02 "factory test mode, not recommended" (OR-cc comment; the builder blocks 0x02 and forces param 0x00). On desktop keyboards driver mode moves macro/Fn handling to software; what it would do to a laptop's Fn layer is [NF] — which is exactly why it must not be sent. [SRC]

---

## 6. Key matrix (6 rows × 16 columns, rows 0..5, columns 0..15)

No source maps the 2020 PIDs specifically. OpenRGB has **no** key layout for 0x0253/0x0256 (layout pointer NULL); Polychromatic has maps for "Blade 2018" (en_US, en_GB) and "Blade 2021 Advanced" (en_US), each 6×16. The table below is derived from the element ids (`x<col>-y<row>`) and labels in those SVGs, cross-checked with RLC's choice to start RGB data at column 1. [SRC POLY; applicability to 2020 = INF]

**Column 0 has no LED in any row.** [SRC POLY: no element in column 0; RLC leaves column 0 dark]

Blade 15 2018-style US (ANSI) layout — the 2019 Advanced/2020 Advanced generation is assumed to match this [INF, not confirmed]:

| Row | Col → key |
|---|---|
| 0 | 1 Esc · 2–13 F1–F12 · 14 Insert · 15 Delete |
| 1 | 1 \` · 2–11 digits 1…9, 0 · 12 − · 13 = · 14 (none) · 15 Backspace (icon) |
| 2 | 1 Tab · 2–11 Q W E R T Y U I O P · 12 [ · 13 ] · 14 (none) · 15 \ |
| 3 | 1 Caps · 2–10 A S D F G H J K L · 11 ; · 12 ' · 13 (none) · 14 (none) · 15 Enter |
| 4 | 1 LShift · 2 (none) · 3–9 Z X C V B N M · 10 , · 11 . · 12 / · 13 Up arrow · 14 (none) · 15 RShift |
| 5 | 1 LCtrl · 2 Fn · 3 Win (icon) · 4 (none) · 5 LAlt · 6–8 space bar (see note) · 9 RAlt · 10 (none) · 11 RCtrl · 12 Left · 13 Down · 14 Right · 15 Fn (right) |

ISO (en_GB) differences: row 2 col 14 = Enter, col 15 = none; row 3 col 13 = # , cols 14–15 none; row 4 col 2 = \ (extra ISO key); row 5 col 9 labelled Alt Gr. [SRC POLY blade_2018_en_GB.svg]

2021 Advanced (en_US) differences — use if a 2020 Advanced unit turns out to have the newer arrow cluster: row 4 col 13 = none, col 15 = RShift (full width); row 5 col 10 = Fn, col 12 Left, col 13 Up, col 14 Right, col 15 Down. [SRC POLY blade_advanced_2021_en_US.svg]

Space bar: Polychromatic draws it without a matrix id. OpenRazer's generic keyboard map puts SPACE at (5,7) (`keyboard.py` KEY_MAPPING) and OpenRGB's laptop overlay inserts the space bar at (5,7) (`razer_laptop_with_spacebar_layout`). So (5,7) is the best guess; whether cells (5,6)/(5,8) also light parts of the bar is [NF]. [SRC for the two hints; INF for the conclusion]

Lid logo: not part of the matrix in any source (separate LED id 0x04). [SRC]

Base, Stealth, Book (single zone): no per-key matrix per OpenRazer. Book 13 per-key map: OpenRGB applies `razer_laptop_common_layout` (an overlay of edits on its generic template: Delete and Power after F12, Fn between Ctrl and Win, arrows at the end of row 5) — that is a delta table, not a resolvable cell list without OpenRGB's base template, and per-key on the Book is itself unverified (§1a). [SRC/NF]

Pro 17 2020 (0x0256): no map in any source; Polychromatic has only a de_DE "Blade Pro 2019" map. [NF]

---

## 7. Never send (same USB device, out of scope or dangerous)

| Class / id | What | Source / why |
|---|---|---|
| 0x0D 0x01 | set fan RPM (args `00 <zone 1|2> <rpm/100>`) | RLC-nd `set_rpm`; RLC-old fancontrol.c: "We could throw a higher value at the EC, it may even accept it which would be dangerous" |
| 0x0D 0x02 | set power/fan mode (args `00 <zone> <power> <manual>`) | RLC-nd `set_power`; openrazer PR #3017 (Blade 14 2021): EC drops one zone's target if the second arrives within ~6 ms |
| 0x0D 0x07 | CPU/GPU boost (args `00 <1 cpu|2 gpu> <level>`) | RLC-nd `set_cpu_boost`/`set_gpu_boost` |
| 0x0D 0x82 / 0x87 / 0x88 | read power mode / boost / fan speed | harmless reads but out of scope; RLC sends a 0x82 before every 0x02 |
| 0x07 0x12 | battery health optimizer (BHO) set: byte = threshold, bit 7 = on | RLC-nd `set_bho` (read = 0x07 0x92) |
| 0x00 0x04 | device mode | OpenRazer deliberately never sends it to Blades; mode 0x02 = factory test mode |
| 0x02 0x06 | Fn-key toggle (args `00 <0|1>`) | OR-cc `razer_chroma_misc_fn_key_toggle`; not exposed for 2020 Blades; issue #1154: had no effect on 0x0255 |
| 0x02 0x02 / 0x02 0x15 | keyswitch optimisation | OR-cc; desktop keyboards only |
| 0x00 0x05 / 0x00 0x40 | polling rate | OR-cc; mice |
| 0x00 0x41 / 0x42 / 0x46 | wireless dongle pairing / unpairing | OR-cc |
| 0x0F any | extended-matrix family | not used by any 2020 Blade in either project |
| 0x03 0x0B / 0x0A with arg1 = VARSTORE for custom frames | writes frame to flash | OR-wiki: wears flash memory |
| any class/id not listed in §3–§4 | unknown | no firmware-update/bootloader command is documented anywhere in these sources [NF]; an unknown command could reach the EC |

Reports of damage:
- No report found of a Blade bricked, or left with a dead keyboard or broken Fn layer, by lighting commands. [NF]
- Touchpad buttons stopped working after installing a third-party driver: rnd-ash/razer-laptop-control #43 (Blade 2016, kernel module binding; open, cause unknown) https://github.com/rnd-ash/razer-laptop-control/issues/43 ; openrazer #1173 (Blade, Ubuntu 20.04; later attributed by the reporter to a swollen battery) https://github.com/openrazer/openrazer/issues/1173 . Both are kernel-driver binding issues, not HID commands — not relevant to a hidapi app, but they show why not to install kernel drivers. [SRC]
- Fan stuck in manual after third-party fan commands until power mode is cycled: rnd-ash/razer-laptop-control #58 (Blade 15 Base 2020, Adv 2019/2020, Blade 14 2021) https://github.com/rnd-ash/razer-laptop-control/issues/58 [SRC]
- Firmware update attempts through a VM "semi-bricked" a Firefly mousepad (maintainer comment in openrazer #1992) https://github.com/openrazer/openrazer/issues/1992 — never touch firmware update paths. [SRC]

---

## 8. Interfaces

- The Blade keyboard device exposes **3 HID interfaces** (lsusb for 0x0268 in openrazer #1608): 0 = boot keyboard (protocol 1, EP 0x81, 8 bytes), 1 = keyboard, non-boot (protocol 1, EP 0x82, 16 bytes), 2 = protocol Mouse (EP 0x83, 8 bytes). [SRC] Assumed identical on the other 2020 PIDs [INF].
- OpenRazer: binds the control sysfs files on the **mouse-protocol interface (2)** — same rule as desktop keyboards (`bInterfaceProtocol == USB_INTERFACE_PROTOCOL_MOUSE` in probe) — and sends with wIndex 0x01 (default report index; desktop models in the special lists use 0x02/0x03). [SRC]
- OpenRGB: hidapi, **interface 2, usage page 0x01, usage 0x02** on all OSes (same macro, no OS-specific entry). [SRC]
- RLC-nd: hidapi, interface 0 (Linux only). [SRC]
- Recommendation for Tecla: open interface 2 / usage page 0x01 / usage 0x02, like OpenRGB; on Linux the hidraw node of interface 2 (needs a udev rule for access — RLC-nd ships `99-hidraw-permissions.rules`). [INF]

---

## 9. Licences

| Source | Licence |
|---|---|
| OpenRazer (driver, daemon, pylib) | GPL-2.0-or-later (SPDX headers; repo `LICENSES/GPL-2.0-or-later.txt`, plus CC-BY-SA-4.0 for some non-code files) |
| OpenRazer wiki | no explicit licence on the pages [NF]; treat as all-rights-reserved text |
| OpenRGB | GPL-2.0-or-later (SPDX headers in RazerController files; repo LICENSE = GPL v2 text) |
| razer-laptop-control (rnd-ash) and -no-dkms (Razer-Linux) | GPL-2.0 (GitHub licence metadata) |
| Polychromatic (device maps) | GPL-3.0 |
| hidapi | triple-licensed (BSD-style / GPL-3 / original HIDAPI licence) — usable from MIT code |

Consequence: the protocol facts (byte values, offsets, command ids, timings, which key sits at which cell) can be reimplemented in Tecla's MIT code, written from these notes; no code, struct definitions, device tables, key-map data files or SVGs from OpenRazer, OpenRGB, razer-laptop-control or Polychromatic may be copied into the project.

---

## Quick reference for the simulator

A simulated 2020 Blade should: accept 91-byte feature writes (byte 0 = 0x00) on interface 2; validate CRC (XOR of report bytes 2..87); answer reads with the same report, status 0x02, same class/id/transaction id; implement 03:0A (effects above), 03:0B (rows, columns 0..15, data_size anything ≥ 4+3n), 0E:04/0E:84 (brightness in arg1), 03:03/03:83 with LED 0x05 (arg2), 03:00/03:80 for LED 0x04 (Advanced/Pro only), 00:81, 00:84, 00:86; return status 0x05 for everything else (a design choice for the test double, not observed firmware behaviour [INF]); keep no readable effect state.
