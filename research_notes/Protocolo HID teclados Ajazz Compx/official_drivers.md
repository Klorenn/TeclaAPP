# Official Ajazz / AULA configuration software (web drivers) as a source of protocol details and model tables

Method note (applies to everything below): all JS bundles were fetched with curl on 2026-12-12 and read as text only, never executed. Downloads are in `/private/tmp/claude-501/s/386927413527/scratchpad/webdrivers/dl1/`. The AULA HUB bundles are obfuscated with javascript-obfuscator (an RC4-encoded string array). I decoded them statically with a Python re-implementation of the decoder (`/private/tmp/claude-501/s/386927413527/scratchpad/tools/deob.py`, output in `/private/tmp/claude-501/s/386927413527/scratchpad/derived/`). The SDK chunk `DPk7Oogo.js` uses a simpler string-array obfuscation, resolved with `tools/simple_deob.py`. Numeric constants (VID/PID, usage pages, command bytes) are plain hex in the shipped files. Only string names needed decoding. Vite asset file names are content hashes and will change on the next deploy, so the URLs below are a 2026-12-12 snapshot.

**Headline finding:** the user's exact dongle (VID 0x3554 / PID 0xFA09, usagePage 0xFF02, usage 2) is in the official **AULA HUB** web driver (https://hub.aulacn.com/). It appears there as the shared "2.4G Wireless Receiver" of AULA's "BytechMechanical" keyboard family (F75, F87, F87 Pro, F99, F99 Pro). The model behind the dongle is identified by a 6-byte UUID read with command `0x05 0x01`. The bundle also contains the full 19-byte packet protocol: battery `0x4A`, profile/lighting `0x44`/`0x04`, keymap `0x41`/`0x01`, macros `0x43`/`0x03`, per-key RGB `0x42`/`0x02`, and others.

## What are the URLs of Ajazz's and AULA's online drivers, and which are WebHID vs Windows-only?

### Takeaway
AULA's official WebHID driver is "AULA HUB" at https://hub.aulacn.com/, linked from https://www.aulastar.com/aula-hub/. An older AULA web driver page still exists at https://hed.aulacn.com/. Ajazz's web drivers are hosted on a third-party OEM platform, `*.driveall.cn` (e.g. https://ajazz.driveall.cn/, and https://a-jazz-es.driveall.cn/, which Epomaker links for the AK820 Pro ISO-ES). Epomaker runs its own multi-brand WebHID hub at https://hub.epomaker.com/. Some older products, such as the Epomaker x AULA F75, still ship Windows-only installers. Only AULA HUB contains VID 0x3554 / PID 0xFA09.

### Cited Findings
- AULA's own "AULA HUB" landing page (www.aulastar.com/aula-hub/) links to `https://hub.aulacn.com/` and `https://hub.aulacn.com/setting` (from the fetched HTML). It also lists regional AULA sites (aulagaming.ru, aulakeyboard.co.jp, aula.co.id, etc.) — [AULA HUB page](https://www.aulastar.com/aula-hub/)
- `https://hub.aulacn.com/` is a Vite single-page app. Its entry is `/assets/index-DMkxgLyk.js`, with preloads `/assets/CIRMQpxL.js`, `/assets/DPk7Oogo.js` and `/assets/DziNxeDg.js`. Device access goes through `navigator['hid']['requestDevice']`, i.e. WebHID (Chrome/Edge only) — [hub.aulacn.com](https://hub.aulacn.com/); [index bundle](https://hub.aulacn.com/assets/index-DMkxgLyk.js)
- `https://hed.aulacn.com/` is an older, non-Vite AULA web driver page (`js/wmIndex.min.js`, `js/variable.min.js`, `js/gamePadKey.min.js`, `css/mainIndex8.min.css`). I did not analyze its JS — [hed.aulacn.com](https://hed.aulacn.com/)
- A third-party guide (Technobezz, seen only as a search snippet because Cloudflare blocked the fetch) says the product-page "Web Driver" button opens AULA HUB at hub.aulacn.com, and that standard WIN60 HE boards use the hed.aulacn.com route. Third-party manuals list "bit.ly/m/AULA" as the driver address (unverified) — [Technobezz](https://www.technobezz.com/how-to-download-and-use-aula-win60-he-software); [manuals.plus](https://manuals.plus/asin/B0F193Z26T)
- AULA's news post announcing an online configuration platform for its magnetic-switch keyboards (aulastar.com/news/441.html) returned 404 when fetched on 2026-12-12. Its content is known only from a search snippet — [aulastar.com news 441](https://aulastar.com/news/441.html)
- Epomaker's "AJAZZ AK820 Pro ISO-ES Online Driver" page links to `https://a-jazz-es.driveall.cn` and says the online driver needs Chrome or Edge on desktop — [Epomaker AK820 Pro ISO-ES online driver](https://epomaker.com/blogs/software/ajazz-ak820-pro-iso-es-online-driver)
- `https://ajazz.driveall.cn/` serves an "AJAZZ" Vite app (`/assets/main-C2Wct4ps.js`, `/assets/layout-classic-7emdNSzZ.js`) with its favicon at `cp.driveall.cn/logo/ajazz/`. The a-jazz-es instance loads its favicon from `config.driveall.cn/logo/ajazz/` — [ajazz.driveall.cn](https://ajazz.driveall.cn/); [a-jazz-es.driveall.cn](https://a-jazz-es.driveall.cn/)
- https://www.ajazz.com/ returned HTTP 403 to curl, so I could not find an Ajazz-hosted driver hub there — [ajazz.com](https://www.ajazz.com/)
- The Epomaker x AULA F75 driver page offers a Windows installer, `https://orders.epomaker.com/software/AULA_F75_Setup_v2.zip` (not downloaded) — [Epomaker x AULA F75 Driver](https://epomaker.com/blogs/software/epomaker-x-aula-f75-driver)
- Epomaker HUB (`https://hub.epomaker.com/`, title "EPOMAKER HUB") is a WebHID app whose entry is `/assets/index-CIUPa00y.js` — [hub.epomaker.com](https://hub.epomaker.com/)

### Inferences
- For a 0x3554:0xFA09 AULA dongle, the authoritative official reference is AULA HUB (hub.aulacn.com). The driveall.cn Ajazz instances and Epomaker HUB contain no 0xFA09 entry (see the next sections).
- The user calls this an Ajazz/AULA keyboard, but in the official AULA HUB the 0x3554:0xFA09 receiver belongs only to AULA's F75/F87/F87 Pro/F99/F99 Pro ("BytechMechanical" family). If the user's board is branded Ajazz, it may be an OEM sibling of that family (unverified).

### Gaps
- I found no Ajazz-branded (ajazz.com) WebHID hub listing 0x3554. ajazz.com returned 403.
- I did not analyze hed.aulacn.com's JS, so it may contain additional device tables.
- I did not download or inspect the AULA F75 Windows installer (AULA_F75_Setup_v2.zip).

## Which WebHID filters do those pages request, and which device lists do they include?

### Takeaway
AULA HUB builds its `requestDevice` filters from one large device table: every entry contributes `{vendorId, productId, usagePage, usage}`, plus optional `filterAlias` usage pages. Five entries have `vId:0x3554, pId:0xFA09`, mostly with `usagePage:0xff02, usage:0x2`. These are the dongle variants of F75/F87/F87 Pro/F99/F99 Pro, which are 0x258A:0x010C when wired. The table also contains a separate "JM" vendor family of 0x3554 mice. Epomaker HUB lists 0x3554 only for the Epomaker Nex Pro mouse (PID 0xF515/0xF517). The driveall.cn platform is built around Sonix VID 0x0C45 and has no 0x3554 entries.

### Cited Findings
- **AULA HUB filter builder** (decoded): `requestDevice()` maps every table entry `Ie` to `{'vendorId':vId,'productId':pId,'usage':[usage],'usagePage':[usagePage]}`. It merges any `filterAlias` arrays into these, expands the cartesian product of usagePage × usage, and calls `navigator['hid']['requestDevice']({'filters':[..._0x4fe57d,...R7]})`. `R7` is one extra `{vendorId,productId}` filter — [hub.aulacn.com index-DMkxgLyk.js](https://hub.aulacn.com/assets/index-DMkxgLyk.js)
- **AULA HUB "BytechMechanical" keyboard table (`kw`)**, exact decoded entries (wired = 0x258A:0x010C "Gaming Keyboard" usagePage 0xff00/usage 1; dongle = 0x3554:0xFA09 "2.4G Wireless Receiver"). Every entry has `'vendor':'BytechMechanical'` and `'deviceType':0x1` — [index-DMkxgLyk.js](https://hub.aulacn.com/assets/index-DMkxgLyk.js):

  | customName | uuid | dongle entry (vId:pId) | usagePage / usage | filterAlias |
  |---|---|---|---|---|
  | F75 | `0x300000000cd` | 0x3554:0xfa09 | 0xff02 / 0x2 | `{'usagePage':[0xff02]}` |
  | F87 | `0x3000000008f` | 0x3554:0xfa09 | 0xff00 / 0x1 | — |
  | F87Pro | `0x300000003e3` | 0x3554:0xfa09 | 0xff02 / 0x2 | `{'usagePage':[0xff02]}` |
  | F99 | `0x300000000a4` | 0x3554:0xfa09 | 0xff02 / 0x2 | — |
  | F99 Pro | `0x30000000158` | 0x3554:0xfa09 | 0xff02 / 0x2 | — |
  | F68 | (Info class: `0x600000000b6`) | 0x258a:0x150 "Game-1002-0202"/"AULA Receiver" | 0xff02 / 0x2 | — |

  Decoded example: `{'uuid':[0x300000000cd],'pName':['2.4G Wireless Receiver'],'customName':'F75',...,'pId':0xfa09,'vId':0x3554,'usage':0x2,'usagePage':0xff02,'filterAlias':{'usagePage':[0xff02]},'supportAcc':0x0,'wireless':0x1,'vendor':'BytechMechanical','deviceType':0x1,...}`
- **AULA HUB "JM" 0x3554 mice table (`AE`)**: PIDs 0xf511 (wired), 0xf5d5 (wireless), 0xfb36 (wired), 0xfb35 (wireless), 0xf515 (wired), 0xf517 (wireless). All have `'vendor':'JM','deviceType':0x2,'usage':0x2,'usagePage':0xff02`. Decoded pNames include "2.4G Wireless Receiver", "Gaming Mouse", "2.4G Dual Mode Mouse", "Axis"/"SAREPO", and "Lang Tu Dongle"/"2.4G Wireless 8K Recei…" — [index-DMkxgLyk.js](https://hub.aulacn.com/assets/index-DMkxgLyk.js)
- **Other AULA HUB families** (vendor tag → VID, with example models from the decoded table) — [index-DMkxgLyk.js](https://hub.aulacn.com/assets/index-DMkxgLyk.js):
  - HX → 0x38a6 (mice, e.g. AULA SC880 / SC900V2 / L9)
  - SparkLinkV2 → 0x38a6 (AG60/AG63/AG75, AULA 60/66, BOX 63)
  - HFDMechanical → 0x38a6 and 0x0c45 (F75 V2, F87ProV2C/D/Z, F108ProV2, NOVA75 Pro/87/98, F87S 8K)
  - Vision → 0x320f (AULA V9/X9 mice)
  - Bytech → 0x372e (HERO 68/75/84/87/108 HE, 8K receiver)
  - HFD → 0x0c45 / 0x38a6 (MINI 60/68 HE, F75 HE dongles)
  - SparkLinkV1 → 0x1ca2 / 0x1ca5 (WIN 60/68 HE PRO/MAX, HERO 68 HE PRO/ULTRA)
  - RLW → 0x2e3c (WIN 60 HE, WIN 68 HE)
  - PhotonLink → 0x38a6 (WIN 60 SE, WIN60 V2, with `filterAlias {'usagePage':[0xc]}`)
  - JZ → 0x3302 / 0x5ac1
  - YB → 0x1ea7 / 0x6d67
- **Epomaker HUB**: the only 0x3554 entries are `{vendorId:13652,productId:62741,name:"Epomaker Nex Pro",...,id:"3554-F515-NexPro",reportId:8,usagePage:65285,usage:0,category:"mouse",connectionMode:"direct"}` and the receiver `productId:62743` (0xF517) with `reportId:8,usagePage:65282 (0xFF02),usage:2`, `connectionMode:"receiver"`. VID counts in the bundle: 0x3151 ×55, 0x342D ×8, 0x2E3C ×4, 0x39AB ×3, 0x3554 ×2, 0xB6A4 ×2, among others. There is no 0xFA09. Its `requestAuthorizedDevices()` also uses VID-only filters ("任意（方案身份探测）" = any PID, scheme-identity probe) plus `exclusionFilters` — [hub.epomaker.com index-CIUPa00y.js](https://hub.epomaker.com/assets/index-CIUPa00y.js)
- **driveall.cn (a-jazz-es instance)**: the table `ll` is `{vendorId,productId,suppliers:[...]}` with 146 entries for VID 3141 (0x0C45), plus 14502 (0x38A6) ×6, 1452 ×6, 10406 ×2, 13357, 1046, 6700, 6790 and 3504. The UI filters it by supplier before calling `navigator.hid.requestDevice({filters:O})`: `ll.filter(g=>g.suppliers?.includes("a-jazz-es"))`. The a-jazz-es build ships only two configs, `3141-32778-AK820.ts` (0x0C45:0x800A, "AK820", USB) and `3141-65278-2.4G Dongle-1-44.ts` (0x0C45:0xFEFE, "2.4G Dongle"). Neither 13652 nor 0x3554 appears — [a-jazz-es layout-default-BPN_LeDm.js](https://a-jazz-es.driveall.cn/assets/layout-default-BPN_LeDm.js)
- **ajazz.driveall.cn** bundle: VID counts are 3141 ×386, 14502 ×72, 1452 ×6, plus a few others. No 13652/0x3554 — [ajazz.driveall.cn layout-classic-7emdNSzZ.js](https://ajazz.driveall.cn/assets/layout-classic-7emdNSzZ.js)

### Inferences
- A native app can copy AULA HUB's matching logic directly. Open the HID interface with VID 0x3554, PID 0xFA09, usagePage 0xFF02 and usage 0x02; it should carry the user's Report ID 0x13 (19-byte in/out). One table entry (F87) instead uses usagePage 0xFF00/usage 1 for the same dongle, so a robust app should check both.
- AULA HUB matches the `pName` list against the HID productName string. For this dongle that is "2.4G Wireless Receiver" (unverified for the user's unit: the user reports manufacturer "Compx", and productName must be read on the device).

### Gaps
- I did not verify that the user's dongle reports productName "2.4G Wireless Receiver".
- I did not decode `R7`'s constants (`I7`/`B7`). It appears to be an unrelated screen/accessory filter.

## What command constants and packet builders appear in the JS?

### Takeaway
AULA HUB's SDK chunk `DPk7Oogo.js` exports two transport classes used by the BytechMechanical family: `cy` = class `i3t` (wireless/dongle) and `cz` = class `jpt` (wired). The Info class picks between them with `this['ServiceDevice']=_0x5c5f80['wireless']?new cy([dev]):new cz([dev])`. The wireless class implements the user's exact frame: 19-byte output reports on the collection that has both input and output reports (Report ID 0x13). Read commands are bytes 0x41–0x52. Write commands are multi-packet bulk transfers with opcodes 0x01–0x09, each packet `[cmd, total, index, len, 14 data bytes, checksum]`, where checksum = (reportId + Σ bytes) & 0xFF.

### Cited Findings
All items below come from [hub.aulacn.com/assets/DPk7Oogo.js](https://hub.aulacn.com/assets/DPk7Oogo.js) (class `i3t`, starting at about char offset 2,028,517; method names resolved statically), unless marked otherwise.

**Transport**
- Constructor:
  - picks the first collection with `outputReports.length>0 && inputReports.length>0`
  - sets `this.reportId = outputReports[0].reportId`
  - sets `this.payloadBuffer = new Uint8Array(19)`
- `sendCommand(e)`: zero-fills the 19-byte buffer, copies the command in at offset 0, then calls `device.sendReport(this.reportId, this.payloadBuffer)`. Commands are queued and sent one at a time with `met=50` ms between them. Constants: `u8=5e3` (5 s input timeout), `vet=2e4` (20 s multi-packet timeout), `uc=5` (retries).
- `calculateChecksum(e)`: `let r=0; for(...) r+=e[i]; return r&255`. Write commands call it over `[this.reportId, ...packet]`.
- Keep-alive/status input packets: `isKeepAlivePacket(e)` returns true when `e.length>=19 && e[0]===10 && e[1]===1 && e[2]===0 && e[3]===4 && e[4]===2` (`0A 01 00 04 02 …`). These go to status listeners:
  - `deviceStatus(1)`: `{online: a[5]==1}`
  - `deviceStatus(2)`: `{remaining:a[5], full:(a[6]&1)!==0, isCharging:(a[6]&16)!==0}`
- Multi-packet responses (`parseKeyboardProfile`): byte[1] = total packets, byte[2] = packet index. Payload is `slice(4, len-1)`, i.e. 14 data bytes per 19-byte packet, with the last byte a checksum.

**Read commands** (first 7 bytes sent; the rest of the 19-byte buffer is zero)

| Function | Bytes sent | Response decoding |
|---|---|---|
| `getDeviceBasicAttributes` | `new Uint8Array([5,1,0,0,0,0,0])` + checksum over `[reportId, ...]`, appended as byte 7 | `parseUUIDFromResponse`: `uuid = "0x"+hex(bytes[4..10))`, `version = "0x"+hex(bytes[10..12))`, `screenSize = h5e[bytes[12]]` |
| `getKeyboardPower` (battery) | `[74,1,0,0,0,0,0]` → **0x4A 0x01** | `parseKeyboardPower`: `r = pkt.slice(4)`; `{level:r[0], charging:(r[1]>>4&15)===1, full:(r[1]&15)===1}` |
| `getKeyboardProfile` (config table) | `[68,0,0,0,0,0,0]` → **0x44** | multi-packet. Profile byte `[3]` = debounce count, `[9..10]` = light mode (16-bit), `[24]` = sleep time |
| `getKeyboardKeys` | `[65,0,(system)<<7, layer<<4,0,0,0]` → **0x41** | multi-packet; 32-bit big-endian key values. `system`: 0 = Win, 1 = Mac; `layer`: 0 normal, 1 fn, 2 fn1 |
| `getKeyboardCustomLightColor` (per-key RGB) | `[66,0,0,0,0,0,0]` → **0x42** | 378 bytes = 126 R, then 126 G, then 126 B. Key `pos = 8 + i*4` |
| `getKeyBoardMacroKey` | `[67,0,0,0,0,0,0]` → **0x43** | multi-packet macro blob (512 bytes) |
| `getKeyboardLightColor` | `[73,0,0,0,0,0,0]` → **0x49** | multi-packet light-group color data |
| `getKeyboardAdvancedKey` | `[82,0,0,0,0,0,0]` → **0x52** | 512 bytes: SOCD `[0..200)`, MT `[200..400)`, TGL `[400..512)` |

**Write commands** (every packet is `[...18 bytes, checksum]`, checksum = (reportId + Σ 18 bytes) & 0xFF)

- `setKeyboardReset(e)` → **0x06**:
  - packet: `[6,1,0,e&255]`, zero-padded to 18 bytes, + checksum
- Profile writes → **0x04**. Used by `setKeyboardLight`, `setKeyboardSleepTime` (`r[24]=e`) and `setKeyboardDebouncingCount` (`r[3]=e`):
  - packets: `[4, total&255, idx&255, 14, ...14 bytes]`
  - on the last packet, `f[3] = (len%14==0 ? 2 : len%14)`
- Keymap → **0x01** (`setKeyboardKeys`):
  - payload: 512 bytes (`formatKeyPayload`: 32-bit big-endian per key)
  - packets: `[1, total&255, (system<<7)|idx&127, layer<<4|14, ...14 bytes]`
  - on the last packet, `g[3]=layer<<4|A.length%14`, `g[C+1]=90 (0x5A)`, `g[C+2]=165 (0xA5)` with `C=3+A.length%14`
- Per-key RGB → **0x02** (`sendCustomLightPayload`):
  - payload: 378-byte RGB planes zero-padded to 512
  - packets: `[2,total,idx,14,...]`
- Macros → **0x03** (`deleteKeyBoardMacroKey`, `setKeyBoardMacroKey`): 512-byte macro blob, packets `[3,total,idx,14,...]`
- Light-group colors → **0x09**:
  - packets: `[9,total,idx,14,...]`
  - on the last packet, `D[3]=(len%14==0?8:len%14)`, `D[6]=90`, `D[7]=165`
- Lighting fields (`setKeyboardLight`), written into the profile:
  - mode: `r[9]=(mode&0xFF00)>>8`, `r[10]=mode&0xFF`
  - per-mode brightness: `r[second0xFF + mode*2 - 2] = bright`
  - per-mode speed/type: `r[second0xFF + mode*2 - 1] = (speed&15)<<4 | (type==1?0:7)`
  - modes `[277,0,19,275]` skip the bright/speed write
  - throws "The value of speed or brightness is too large" if `speed>20 || bright>20`
  - the UI's Light class sets `maxLightly:0x15, maxSpeed:0x15` — [D7lq4Ywq.js](https://hub.aulacn.com/assets/D7lq4Ywq.js)
  - `getKeyboardLight` decodes `mode = t[9]!=0 ? t[9]<<8|t[10] : t[10]`
- Key value semantics:
  - macro keys: `(value & 0xFF000000) === 0x03000000`
  - `getKeyBoardMacroIndex` returns `{id:a>>>16&255, type:a>>>8&255, num:a&255}`
  - top bytes `[3,32,33,34]` mark keys already assigned as macro/SOCD/MT/TGL
- Macro events are 4 bytes `[C,b,v,m]`:
  - action = `C>>4&15` (map `{0:0,1:0,8:1,9:1,2:0,10:1}`)
  - duration = `(C&15)<<16|b<<8|v`
  - keycode = `m`
  - mouse forward/back = `m==8` / `m==16` when `(C>>4&15)` is 2 or 10
  - the macro name is a length-prefixed UTF-8 string inside the header

**Pre-identification UUID probe** (in the index bundle, used before a model class is loaded) — [index-DMkxgLyk.js](https://hub.aulacn.com/assets/index-DMkxgLyk.js)
- `sendAndListenUuid`:
  - output payload `[...[0x5,0x1,0x0,0x0],...new Array(0xe).fill(0x0)]` plus a checksum = sum of the payload & 0xFF, **without** the report ID. That gives 19 bytes: `05 01 00 00 00…00 06`.
  - sent via `sendReport(outputReportId, buf)`; the buffer length is `max(reportLen||0x14, 19)`
  - waits up to `0x5dc` (1500 ms) for an input report with the matching reportId, then reads `uuid = +('0x'+hex(data.slice(0x4,0xa)))`
- Wired variant (feature reports in the same collection):
  - `sendFeatureReport(reportId, [0x82,0x1,0x0,0x1,0x0,0x6,0x0] padded to len||0x207)`, then `receiveFeatureReport`
  - `parseUuid` = hex of `bytes.slice(0x8)`

**Other SDK classes in the same chunk** (not necessarily this family)
- A feature-report class (`e3t`, 519-byte buffer) uses:
  - `[130,1,0,1,0,8,0]` (0x82) for UUID
  - `[135,0,0,1,0,2]` (0x87) for power
  - `[132,0,0,1,0,128]` (0x84) for profile
  - `[138,0,0,1,0,227,1]` (0x8A) for light color
  - `[134,0,0,1,0,122,1]` (0x86) for custom color
  - `[131, layer|system<<2,0,1,0,248,1]` (0x83) for keys
  - writes `[3,…]`, `[4,0,0,1,0,128,0,…]`, `[6,0,0,1,0,122,1,…]`, `[10,0,0,1,0,0,2,…]`, with `5A A5` trailers
- This looks like the wired (0x80-flagged) form of the same opcodes. I did not confirm that it is the exact class (`jpt`) exported for the 0x258A:0x010C wired boards.

### Inferences
- Reads on the dongle are `cmd | 0x40` (0x41 keys, 0x42 RGB, 0x43 macro, 0x44 profile, 0x49 light, 0x4A battery, 0x52 advanced). Bulk writes use the low opcodes 0x01–0x09. On wired feature reports, reads appear as `cmd | 0x80` (0x82–0x8A). The opcode families line up (e.g. 0x44/0x84 profile, 0x4A/0x87 power is an exception), so treat the mapping as a heuristic.
- The two official UUID-probe implementations put the checksum in different places: right after the 7 bytes and including the report ID (SDK), versus at byte 18 and excluding the report ID (index probe). Both apparently work, which suggests the firmware may not validate checksums on read requests (unverified). Writes should follow the SDK format exactly.
- The user's extra 7-byte feature report 0x06 on usagePage 0xFF04 is not used by this code path, because AULA HUB opens only the 0xFF02/usage-2 collection for the dongle. The UUID-probe feature command is also exactly 7 bytes (`82 01 00 01 00 06 00`). That is a coincidence worth testing, but it is unverified.

### Gaps
- I did not decode `h5e` (the screenSize lookup table) or `Os` (key-value → keycode mapping); both are in DPk7Oogo.js.
- I extracted no lighting-mode name/ID list; the UI chunk uses i18n keys. Mode IDs 0, 19, 275 and 277 are special-cased in code.
- The keymap trailer logic (0x5A 0xA5 written at `g[4]`/`g[5]` of the last packet when the chunk is padded to 14) is quoted as written. Its effect on the last key slots was not verified on hardware.

## How does the official software identify the exact model behind a dongle?

### Takeaway
AULA HUB first matches VID, PID and the HID productName ("2.4G Wireless Receiver"). Because several models share 0x3554:0xFA09, it then sends a UUID request (output report `05 01 00 00 … checksum`) and reads a 6-byte UUID from bytes 4–9 of the input-report reply. It matches that UUID against each table entry's `uuid` array: F75 = 0x0300000000CD, F87 = 0x03000000008F, F87 Pro = 0x0300000003E3, F99 = 0x0300000000A4, F99 Pro = 0x030000000158 (F68 = 0x0600000000B6 on its own receiver). The driveall.cn platform uses an analogous "getDeviceInfo" handshake that appends the firmware's manufacturer/product IDs to the device key.

### Cited Findings
- AULA HUB `addDevice`:
  - candidates = `Ie.filter(e=>!pa(e)&&e.pId===productId&&e.vId===vendorId&&e.pName.includes(productName))`
  - if any candidate has a `uuid`: `const uuids=await this.readDeviceUuids(dev,first)` and `match = candidates.find(c=>(c.uuid||[]).some(u=>uuids.includes(u)))`
  - otherwise it warns `'[DeviceManager] Device unknown: uuid='+…`
  - [index-DMkxgLyk.js](https://hub.aulacn.com/assets/index-DMkxgLyk.js)
- `readDeviceUuids(dev, entry)` uses the report list of the collection whose usage/usagePage equal the entry's. It tries feature reports first (0x82 probe), then the output→input path (0x05 0x01 probe), and collects every UUID > 0 — [index-DMkxgLyk.js](https://hub.aulacn.com/assets/index-DMkxgLyk.js)
- After connecting, the Info class does the following — [CFqtti8j.js](https://hub.aulacn.com/assets/CFqtti8j.js):
  - calls `ServiceDevice.getDeviceBasicAttributes()` (3000 ms timeout, error 'get device basic info timeout')
  - stores `deviceId = uuid` and reads `getKeyboardPower()` for `battery`/`isCharging`
  - maps the UUID to a layout: `[[0x300000000cd,{'name':'F75','rowCount':0x6,…}],[0x300000003e3,{'name':'F87Pro',…}],[0x3000000008f,{'name':'F87',…}],[0x300000000a4,{'name':'F99',…}],[0x30000000158,{'name':'F99 Pro',…}],[0x600000000b6,{'name':'F68','rowCount':0x5,…}]]`
  - for the dongle, subscribes to `deviceStatus(0x1, …)` and throws 'device not online' when the keyboard is off
  - sets `sdkModuleName='bytechMechanical'`
- The UUID string the SDK reports has the form `"0x"+hex(bytes[4..10))` (e.g. `'0x0300000000cd'`). `deviceRoute` switches on these strings: F87 (`0x03000000008f`) and F87Pro (`0x0300000003e3`) get `['lightSet','keySet','highSet','perfSet','versionSet']`, and the others get `['lightSet','keySet','perfSet','versionSet']` — [CFqtti8j.js](https://hub.aulacn.com/assets/CFqtti8j.js)
- driveall.cn: for generic dongle keys in `M=["1452:591:2.4G Dongle","1452:592:2.4G Dongle","1452:591:2.4G Wireless Receiver","3141:65278:2.4G Dongle","3141:65276:HS USB Dongle","3141:65278:2.4G Wireless Receiver","3141:65274:2.4G Wireless Receiver"]`, it calls `xe(P)`. That function runs `f("getDeviceInfo",O,…)` and returns `` `${vendorId}:${productId}:${productName}:${x.manufacturer}:${x.product}` ``, which selects a config file such as `3141-65278-2.4G Dongle-1-44.ts` — [a-jazz-es layout-default-BPN_LeDm.js](https://a-jazz-es.driveall.cn/assets/layout-default-BPN_LeDm.js)
- Epomaker HUB likewise calls `checkDevice()` after opening and matches a model by "productNum". It has VID-level "identity probe" fallbacks for unregistered PIDs: "华奋达键盘增强识别" (Huafenda) and "容园键盘增强识别" (vendor A) — [hub.epomaker.com index-CIUPa00y.js](https://hub.epomaker.com/assets/index-CIUPa00y.js)

### Inferences
- For the native macOS app: open 0x3554:0xFA09 on usagePage 0xFF02, send Report 0x13 with `05 01 00 00 …` and the checksum, and read bytes 4–9 of the 0x13 reply to get the model UUID, bytes 10–11 for firmware version and byte 12 for screen size. Then map the UUID with the table above. An unknown UUID means a model AULA HUB does not list (e.g. an Ajazz-branded sibling); log it.
- The UUID prefix byte (0x03 for the F-series 98/87/75 family vs 0x06 for F68) may encode a platform or layout class (speculative).

### Gaps
- I have no ground-truth capture showing that the user's dongle answers `05 01` with one of these UUIDs. This needs a test on the device by the user/app, which this research did not do.

## Is there a shared OEM driver platform across brands for Compx-based devices?

### Takeaway
Yes, but there are several platforms, not one. (1) driveall.cn is a multi-brand WebHID platform that serves per-brand subdomains for Sonix (0x0C45) boards; its supplier lists include aula, ajazz, a-jazz, epomaker, attackshark, leobog, womier, ganss, xvx and others. It does not cover 0x3554. (2) AULA HUB is a multi-OEM aggregator: one app with per-vendor protocol plug-ins (BytechMechanical, Bytech, HFD/Huafenda, SparkLink, PhotonLink, RLW, HX, Vision, JM, YXT …). It is the one that covers Compx 0x3554 dongles, for both BytechMechanical keyboards and JM mice. (3) Epomaker HUB is a similar multi-vendor aggregator that covers 0x3554 only for the Nex Pro mouse. 0x3554 ("Compx") is the 2.4G radio/dongle vendor, not the keyboard MCU vendor; the same dongle PID 0xFA09 fronts several different keyboards.

### Cited Findings
- driveall.cn device table `ll` lists suppliers per VID/PID, for example:
  - `{vendorId:3141,productId:65278,suppliers:["aula","ajazz","ganss","langtu",…,"epomaker","cidoo","varo",…,"a-jazz-fr","a-jazz-es"]}`
  - `{vendorId:3141,productId:32954,suppliers:["freewolfgaming","ganss","attackshark","dsm"]}`
  - `{vendorId:14502,productId:10001,suppliers:["aula"]}`
  - [a-jazz-es layout-default-BPN_LeDm.js](https://a-jazz-es.driveall.cn/assets/layout-default-BPN_LeDm.js)
- In the driveall.cn bundles, 13652/0x3554 occurs 0 times on both a-jazz-es.driveall.cn and ajazz.driveall.cn — [a-jazz-es bundle](https://a-jazz-es.driveall.cn/assets/layout-default-BPN_LeDm.js); [ajazz bundle](https://ajazz.driveall.cn/assets/layout-classic-7emdNSzZ.js)
- AULA HUB lazy-loads a per-vendor class set for each family. For BytechMechanical, the decoded `Ge` map is — [index-DMkxgLyk.js](https://hub.aulacn.com/assets/index-DMkxgLyk.js):
  - `Info_Class` → `./CFqtti8j.js`
  - `Light_Class` → `./D7lq4Ywq.js`
  - `Key_Class` → `./Bd0l4rHf.js`
  - `High_Class` → `./BRjUxbS6.js`
  - `Perf_Class` → `./CUE33u_l.js`
  - `Version_Class` → `./BNXf5eL7.js`
- AULA HUB's 0x3554 entries are split between two vendors: "BytechMechanical" (keyboards, PID 0xFA09) and "JM" (mice, PIDs 0xF511/0xF5D5/0xFB35/0xFB36/0xF515/0xF517) — [index-DMkxgLyk.js](https://hub.aulacn.com/assets/index-DMkxgLyk.js)
- Epomaker HUB's 0x3554 entries (Nex Pro mouse, 0xF515/0xF517) use report ID 8 on usagePage 0xFF05/0xFF02. AULA HUB's JM table also has 0xF515/0xF517 — [hub.epomaker.com index-CIUPa00y.js](https://hub.epomaker.com/assets/index-CIUPa00y.js)
- A Linux reverse-engineering write-up of the E-YOOSO X-33 mouse mentions a "Compx 2.4G Wireless Receiver" with USB ID 25a7:fa07 (from a search snippet; I did not fetch the page) — [mrpurple666 E-YOOSO write-up](https://mrpurple666.github.io/projects/eyoosore/)

### Inferences
- The same Compx dongle (0x3554, PIDs in the 0xFAxx and 0xF5xx/0xFBxx ranges) is reused by several OEMs. The dongle PID alone therefore does not identify the brand or model; the UUID handshake does. Compx's older VID may be 0x25A7, given the "Compx" receiver at 25a7:fa07 with a similar PID pattern (unverified).
- VXE, MCHOSE and Attack Shark mice with Compx dongles probably use the JM-style mouse protocol (report 8 on 0xFF02) rather than the keyboard protocol above (speculative; this research did not check VXE/MCHOSE drivers).

### Gaps
- I did not inspect VXE, MCHOSE or Attack Shark web drivers. They may hold more 0x3554 keyboard entries or other UUID tables.
- The relationship between the "BytechMechanical" protocol and Compx firmware (who implements the 0x41–0x52 command set: the keyboard MCU or the dongle) is not documented in the JS.
