# Tecla plan 2: teclas y macros por cable — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task.

**Goal:** Remap keys (base layer) and edit macros on AULA keyboards over the USB cable, and restore both from a backup.

**Architecture:** TeclaKit gains a key-entry codec, a macro-page codec, three new exact cable frame shapes (`0x03`, `0x85`, `0x05`) and writer methods that follow the existing pattern (backup → read on the same channel → change only what is asked → write → reread and compare). TeclaApp replaces the two placeholder tabs («Teclas», «Macros») with editors and adds «Restaurar» to «Copias».

**Tech Stack:** Swift 6, SwiftPM, SwiftUI, Swift Testing. No new dependencies.

**Spec:** `docs/2026-12-12-tecla-design.md` (§6.5 safety rules, §6.6 phases 3–4). **Protocol:** `docs/protocolo-cable-teclas-macros.md` (cited below as PTM §x): read it before writing any encoder; its §H examples are the byte-exact test vectors.

## Global Constraints

- Never run the app, the `tecla` CLI or anything that opens a HID device. `swift build` and `swift test` (in `Tecla/`) are safe: tests use fakes. Finish with `swift build --build-tests` at 0 warnings and `swift test` green.
- **Cable only.** Key map and macro writes never go over the receiver: `SafetyGate.neverOnReceiver` keeps `0x01` and `0x03`, and its tests stay untouched.
- **Base layer only.** `LL` is pinned to `0x00` in the gate for `0x83` and `0x03`. The Fn layer is never read by cable nor written.
- **Frames are the HUB's, byte for byte** (PTM §C.1, §D.1, §D.9):
  - read key map `06 83 00 00 01 00 F8 01` + zeros (exists);
  - write key map `06 03 00 00 01 00 F8 01` + 504 B block + 6 B tail + `5A A5` at frame bytes 518–519. The tail (frame 512–517) is what the same save's `0x83` reply carried at reply bytes 512–517, or zeros when the reply is shorter than 518;
  - read macros `06 85 00 00 01 00 00 02` + zeros;
  - write macros `06 05 00 00 01 00 00 00` + 512 B page (length field 0, no `5A A5`).
- **One frame per write, sent once.** ≥ 30 ms between SETs and the existing settle before the reread (reuse `CableLightingWriter.send`/`exchange`).
- **Every write:** backup first (cable backup now also holds `keymap-0` and `macros`), fresh read on the cable in the same save, only the asked entries change, reread and compare (key map: data 0–503; macros: all 512), `CableError.writeNotConfirmed(backup:mismatch:)` on a difference. A started write is never cut by cancellation.
- **What may be written into a key entry** (PTM §B, §F.1): only (a) one of the 150 values of the HUB's `keysMap_f87`, (b) a macro entry `03 01 NN II` with `NN` 1…255 and `II` an index that exists in the macro page read in the same save, or (c) that position's own value in the reference map (below). Never types `07`, `08`, `0D`, `20`–`22`, mouse `01`, or `00 00 00 00`, except through (c).
- **Locked positions:** an entry whose current value or reference value is `0D……` (Fn) is never changed. A position that is `00 00 00 00` in the reference map is never changed.
- **Reference map:** the layer-0 block as Tecla first read it for that model code, kept in `~/Library/Application Support/Tecla/Referencias/keymap-0-<12 hex>.bin`, never overwritten. It gives each physical key its index (so painting and the editor do not move when a key is remapped) and the value «Restaurar» writes back. Never use the HUB's `Device_Pos_*` tables (PTM §E.4: wrong for the real F99 Pro).
- **Macros, first version:** up to 4; names ASCII 1–8 characters; events are key (`F` 0/8) and modifier (`F` 1/9) only, no mouse; delay 10…0xFFFFF; every key pressed must be released later in the same macro; the page uses at most **126 bytes** (`MacroPage.safeCapacity`) until a real keyboard shows the firmware leaves bytes 126–127 alone (PTM §D.14); directory offsets are correct u16 LE (PTM §D.11). Only repeat mode 1 («N veces»). Only the last macro can be deleted, and only when no layer-0 key points at it.
- **Models:** the same set as lighting, `CableSafetyGate.writableModels`.
- **Experimental:** the first key map save and the first macro save each ask for confirmation, and the text says it has not been tested on a real keyboard yet. No release is published from this plan.
- **Text:** every UI string is `tr("<Spanish>")` with entries in all four tables (`Strings+en/pt/zhHans/ja.swift`); follow the conventions the tests enforce (`LocalizationTests`). Comments and identifiers in English. Commit messages in Spanish, conventional prefix, ending with `Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>`.
- Never write a local path, user name or e-mail into the repository.

## What exists (verified 2026-12-13)

- `Cable/CableFrame.swift`: `CableRequest` (cases incl. `.readKeymap`, `.writePerKey`), `header`, `hasValidPayload`, `bytes`; `CableReply.data(_:for:length:)` returns `reply[8..<8+length]`.
- `Cable/CableSafetyGate.swift`: `allowedCommands`, `checkShape` (a `switch` with `header(...)`/`zero(...)`), `writableModels`. `CableSafetyGateTests` today **require** `0x03`, `0x05`, `0x85` to be refused: those expectations change with this plan, and the "everything else refused" sweep stays.
- `Cable/CableLightingWriter.swift` (actor): `apply`, `applyPerKey`, `readKeymap`, private `exchange`/`send`/`backUp`/`confirming`, `requireWritableModel`. `CableSaveReceipt` is lighting-specific.
- `Cable/CableConnection.swift`: `protocol CableLink`, `CableConnection.applyLighting/applyPerKey`, `save(...)`; test fake `FakeCableLink` in `CableConnectionTests.swift`; scripted keyboard `FakeCableTransport` in `CableFakes.swift`.
- `Cable/KeyIndexMap.swift`: parses a 504 B block into key code → index; used for per-key colours from the **live** map.
- `Backup/BackupStore.swift`: `save(identity:model:blocks:lighting:date:channel:)`, `CableBlock { lighting, palette, perKey }`, `BackupManifest` (no folder URL), no restore code.
- App: `SettingsWindow.swift` shows `PendingSectionView` for `.keys` and `.macros`; `LightingView.swift` has the footer («Deshacer» / «Aplicar»), `KeyboardSave`, the first-save alert; `KeyboardCanvas.swift` has `KeyPainting { colors; paint }` and `KeyboardStage`; `BackupsView.swift` is a table without row actions; `AppModel.swift` runs saves through `RunningSaves`.
- Real data for tests: `docs/datos-reales/f99pro-receptor-keymap0.bin` (same layout as the cable block, PTM §G.6).

## Review Focus

- A draft made on one read and applied on a keyboard whose map changed meanwhile: the plan is computed from the fresh read; positions whose fresh value differs from what the draft saw are reported, not overwritten blindly.
- A `0x83` reply of exactly 512 bytes (no tail) and one of 520: both build a valid `0x03` frame.
- A macro page from the keyboard that does not parse (garbage, or made by the HUB with broken offsets): shown as «no se puede leer», never rewritten unless the user replaces it knowingly; a non-empty unreadable page blocks macro saves.
- A key that points at a macro index that no longer exists: shown as such; cannot be created by Tecla.
- Quitting or unplugging mid-save: same guarantees as lighting (`RunningSaves`, block in flight finishes).

---

### Task 20: Mapa de teclas en TeclaKit (códec, candado, escritura)

**Files:** create `Cable/KeyAction.swift`, `Cable/KeyActionCatalog.swift`, `Cable/KeymapBlock.swift`, `Cable/KeymapReference.swift`; modify `Cable/CableFrame.swift`, `Cable/CableSafetyGate.swift`, `Cable/CableLightingWriter.swift`, `Cable/CableConnection.swift`, `Backup/BackupStore.swift`, `Presentation/ErrorText.swift`, the four string tables; tests in `Tests/TeclaKitTests/` (`KeyActionTests`, `KeymapBlockTests`, `KeymapWriteTests`, updates to `CableSafetyGateTests`, `CableFakes`, `CableConnectionTests`).

**Produces:**
```swift
public enum KeyAction: Equatable, Hashable, Sendable {
    case key(usage: UInt8)                      // 00 00 00 UU
    case modifier(bits: UInt8)                  // 00 MM 00 00
    case combo(modifiers: UInt8, usage: UInt8, usageInLowByte: Bool)   // 00 MM UU 00 / 00 MM 00 UU
    case consumer(usage: UInt16)                // 02 00 HH LL
    case macro(index: UInt8, count: UInt8)      // 03 01 NN II
    case fn                                     // 0D 00 00 00
    case empty                                  // 00 00 00 00
    case other(raw: UInt32)                     // anything else: shown, never written
    public init(raw: UInt32); public var raw: UInt32
}
public enum KeyActionCatalog {            // the HUB's keysMap_f87, extracted from the vendor file named in PTM §B
    public static let assignable: [KeyAction]          // exactly 150, in the HUB's order
    public static func isAssignable(_ action: KeyAction) -> Bool
}
public struct KeymapBlock: Equatable, Sendable {      // one layer: 126 entries
    public static let entryCount = 126, byteCount = 504
    public init?(_ data: [UInt8]); public var bytes: [UInt8]
    public subscript(index: Int) -> KeyAction { get }
    public func changedIndices(from other: KeymapBlock) -> [Int]
}
public struct KeymapChange: Equatable, Sendable { public let index: Int; public let action: KeyAction; public let expected: KeyAction? }
public enum KeymapPlan {   // pure: validates and builds the block to write
    public static func apply(_ changes: [KeymapChange], to fresh: KeymapBlock, reference: KeymapBlock, macroCount: Int) throws(KeymapError) -> KeymapBlock
}
public enum KeymapError: Error, Equatable, Sendable { case notAssignable(index: Int), locked(index: Int), outOfRange(index: Int), changedMeanwhile(indices: [Int]), macroMissing(index: Int), nothingToChange }
public struct KeymapReference: Sendable { public init(root: URL); public static var defaultRoot: URL
    public func load(code: ModelCode) -> KeymapBlock?; public func saveIfAbsent(_ block: KeymapBlock, code: ModelCode) throws }
// CableRequest: + case writeKeymap(block: [UInt8] /*504*/, tail: [UInt8] /*6*/)
// CableLightingWriter: + func readKeymapRaw() async throws -> (block: [UInt8], tail: [UInt8])
//                      + func applyKeymap(_ changes: [KeymapChange], reference: KeymapBlock) async throws -> KeymapSaveReceipt
public struct KeymapSaveReceipt: Sendable { public let backup: URL?; public let keymap: KeymapBlock }
// CableLink / CableConnection: + applyKeymap(_:beforeSending:) -> CableSaveOutcome?, + var keymapBlock: KeymapBlock?, + var keymapReference: KeymapBlock?, + var keymapSaveAvailability: CableSaveAvailability
```
`macroCount` is 0 in this task (no macro page yet): macro entries are refused with `.macroMissing` until Task 21 passes the real count.

- [ ] Tests first, then code, for each bullet:
- [ ] `KeyAction(raw:)`/`.raw` round-trip for every shape in PTM §B; `.other` for `07`, `08`, `01`, `20`–`22`; real layer 0 (`f99pro-receptor-keymap0.bin`) decodes Esc at index 0 = `.key(0x29)`, index 3 = `.key(0x39)`, index 5 = `.modifier(0x01)`, index 59 = `.fn`, index 108 = `.other(0x0700001D)`.
- [ ] `KeyActionCatalog.assignable.count == 150`; contains `0x00042B00`, `0x00011B00`, `0x00054C00`, `0x00010029`, `0x02000192`, `0x020000CD`; contains no `.other`, `.fn`, `.empty`, `.macro`. Extract the values from the vendor file with a throwaway script (do not commit the script or any vendor text; the Swift table is the numbers, with a comment naming the source file and offset).
- [ ] `KeymapPlan.apply`: Caps Lock → Left Control on the real block changes only bytes 12–15 to `00 01 00 00` (PTM §H.1); `.other`, `.fn`, `.empty` targets → `.notAssignable` unless equal to the reference value at that index; index 59 (Fn) → `.locked`; an index that is empty in the reference → `.locked`; `expected` different from the fresh value → `.changedMeanwhile`; `.macro` with `index >= macroCount` → `.macroMissing`; no effective change → `.nothingToChange`.
- [ ] `CableRequest.writeKeymap` builds exactly PTM §H.1 step 2: header `03 00 00 01 00 F8 01`, block at 8–511, tail at 512–517, `5A A5` at 518–519; wrong sizes are invalid.
- [ ] Gate: `0x03` allowed only with that header, `5A A5` at 518–519, a listed model; `LL ≠ 0` refused; update the literal tests (`0x03` moves from refused to allowed-with-shape; `0x05`, `0x85` still refused in this task).
- [ ] Writer `applyKeymap`: sequence on `FakeCableTransport` is read `0x83` → backup (blocks `lighting`, `palette`, `keymap-0`) → SET `0x03` → read `0x83` → compare; tail copied from a 520-byte reply and zeros for a 512-byte reply; mismatch → `.writeNotConfirmed`; typing → waits like lighting; cancellation after the SET does not skip the reread; model not writable → `.modelNotSupported`.
- [ ] `KeymapReference`: `saveIfAbsent` never overwrites; `CableConnection` saves the reference on its first layer-0 read and exposes `keymapBlock`/`keymapReference`; `ReceiverConnection`'s layer-0 read also calls `saveIfAbsent`.
- [ ] Per-key colours take their indices from the reference map when one exists (a remapped key keeps its colour index): test with a block where Caps Lock is remapped.
- [ ] `ErrorText` for the new errors, in five languages.
- [ ] Commit.

### Task 21: Macros en TeclaKit y motor de restauración

**Files:** create `Cable/Macro.swift`, `Cable/MacroPage.swift`, `Backup/BackupRestore.swift`; modify `Cable/CableFrame.swift`, `Cable/CableSafetyGate.swift`, `Cable/CableLightingWriter.swift`, `Cable/CableConnection.swift`, `Backup/BackupStore.swift`, `Presentation/ErrorText.swift`, string tables; tests `MacroPageTests`, `MacroWriteTests`, `BackupRestoreTests`, gate and fake updates.

**Consumes:** Task 20's `KeymapPlan`, `KeymapBlock`, `applyKeymap`, `readKeymapRaw`.

**Produces:**
```swift
public struct MacroEvent: Equatable, Sendable { public enum Kind: Sendable { case key, modifier }
    public let kind: Kind; public let down: Bool; public let code: UInt8; public let delay: UInt32 }
public struct Macro: Equatable, Sendable { public let name: String; public let events: [MacroEvent]
    public init(name: String, events: [MacroEvent]) throws(MacroError) }   // validates name, codes, delays, balance
public struct MacroPage: Equatable, Sendable { public static let byteCount = 512, safeCapacity = 126, maxMacros = 4
    public let macros: [Macro]; public init(macros: [Macro]) throws(MacroError)
    public static func parse(_ data: [UInt8]) -> MacroPage?      // nil when it is not a page Tecla could have written
    public static func isEmpty(_ data: [UInt8]) -> Bool
    public var bytes: [UInt8]; public var usedBytes: Int }
public enum MacroError: Error, Equatable, Sendable { case badName, tooManyMacros, tooLong(used: Int), badEvent(index: Int), unbalanced, unreadablePage, inUse(index: Int), notLast }
// CableRequest: + case readMacros, + case writeMacros([UInt8] /*512*/)
// CableLightingWriter: + func readMacros() async throws -> [UInt8]
//                      + func applyMacros(_ page: MacroPage) async throws -> MacroSaveReceipt
//                      + func restore(keymap: KeymapBlock?, macros: [UInt8]?, reference: KeymapBlock) async throws -> RestoreReceipt
// CableLink / CableConnection: + applyMacros, + restore, + var macroPage: MacroPageState  (.unknown, .empty, .page(MacroPage), .unreadable)
// BackupStore: BackupManifest gains `folder: URL` (not encoded); + func blocks(of manifest: BackupManifest) throws -> [String: [UInt8]]
```
- [ ] Verify the modifier codes of macro events against the vendor table `Ti` (PTM §D.4 gives the order ShiftLeft, ControlLeft, MetaLeft, AltLeft, AltRight, ShiftRight, ControlRight for `E0…E6`, which is not the HID order): read the raw file, write the table with a comment citing file and offset, and report what you found. If the table cannot be established with certainty, leave modifier events out and say so.
- [ ] `MacroPage(macros:).bytes` for one macro `M1` = a↓10, a↑50, b↓10, b↑10 is exactly PTM §H.2 step 4 (`04 00 13 00 02 4D 31 00 00 0A 04 80 00 32 04 00 00 0A 05 80 00 0A 05`, then zeros to 512); two macros: second directory entry offset = 8 + size of the first; `parse(bytes)` round-trips; 512 zeros → `isEmpty`, `parse` gives an empty page; garbage → `nil`.
- [ ] Limits: 5 macros → `.tooManyMacros`; used > 126 → `.tooLong`; name empty, > 8 or non-ASCII → `.badName`; delay < 10 or > 0xFFFFF, code 0 → `.badEvent`; a press without release, or a release without press → `.unbalanced`.
- [ ] Frames: `readMacros` = `06 85 00 00 01 00 00 02` + zeros; `writeMacros` = `06 05 00 00 01 00 00 00` + 512 B. Gate: `0x85` exact and all-zero data; `0x05` exact header and the page must satisfy `MacroPage.parse(data)?.bytes == data` (so only canonical pages pass); listed model.
- [ ] `applyMacros`: read `0x85` → if the page on the keyboard is not empty and does not parse → `.unreadablePage` (nothing sent) → read `0x83` and refuse (`.inUse`) when a macro that would disappear or change position is referenced by a key → backup (now also `macros`) → SET `0x05` → read `0x85` → compare all 512 bytes.
- [ ] `applyKeymap` now reads `0x85` first and passes the real `macroCount` (an unreadable page counts as 0).
- [ ] `restore`: key map from a backup = `KeymapPlan` with one change per differing index, each value allowed when it is assignable or equals the reference; locked and non-restorable indices are skipped and listed in `RestoreReceipt.skipped`; macros from a backup are written only when the bytes are a canonical page or 512 zeros; order: macros, then key map; each goes through the same backup/reread path. Receiver backups (`keymap-0`, `macros`) and cable backups are both accepted, since the layouts match (PTM §G.6).
- [ ] `ErrorText` for the new errors, in five languages. Commit.

### Task 22: Pestaña «Teclas»

**Files:** create `TeclaApp/KeysView.swift`, `TeclaApp/KeymapDraft.swift`, `TeclaKit/Presentation/KeyActionText.swift`; modify `SettingsWindow.swift`, `AppModel.swift`, `KeyboardCanvas.swift` (only if a selection ring is needed), string tables, `README.md`, `README.es.md`; tests `KeymapDraftTests`, `KeyActionTextTests`, a capture in `CapturesTests`.

**Consumes:** Task 20's `KeymapBlock`, `KeyAction`, `KeyActionCatalog`, `KeymapChange`, `CableConnection.keymapBlock/keymapReference/keymapSaveAvailability/applyKeymap`, and (when Task 21 is merged) `macroPage` for the macro choices.

- [ ] `KeyActionText.label(_:)`: Mac-style names (`⌘ ⌥ ⌃ ⇧`, «Subir volumen», «Bloq Mayús»…) for all 150 assignable actions and for the read-only ones («Fn», «Función del teclado», «Macro 1 ×3»); every label non-empty in five languages.
- [ ] `KeymapDraft` (pure): selection, `assign(_:to:)`, `restore(index)`, `restoreAll()`, `changes: [KeymapChange]` (with `expected` = the value the draft saw), `isLocked(index)`, reset when the keyboard's block changes under it.
- [ ] `KeysView`: the keyboard drawing (reuse `KeyboardStage`/`KeyPainting`: click selects; changed keys are tinted); under it the selected key («Tecla», «Ahora hace», «De fábrica»*), a searchable list of assignable actions grouped (letters and numbers, modifiers, function row, navigation, numeric pad, media, shortcuts, macros), «Restaurar esta tecla», «Restaurar todas»; the same footer as lighting («Deshacer» / «Aplicar»). Over the receiver or without cable the tab is read-only and says «Conecta el cable para cambiar teclas». *Use «Original» rather than «De fábrica»: the reference is what Tecla first saw, not a factory table.
- [ ] First save asks once: title «¿Guardar las teclas en el teclado? (experimental)»; body says a backup is made first, that it has not been tested on a real keyboard yet, and that «Restaurar» puts the keys back.
- [ ] Results and errors reuse the lighting result line («Guardado y comprobado» / the `ErrorText`).
- [ ] READMEs: add the feature to "What it does" and to the Keyboards table, marked experimental and untested.
- [ ] Capture `teclas.png` (English, F99 Pro, one key remapped and selected). Commit.

### Task 23: Pestaña «Macros» y «Restaurar» en Copias

**Files:** create `TeclaApp/MacrosView.swift`, `TeclaApp/MacroDraft.swift`, `TeclaApp/MacroRecorder.swift`, `TeclaApp/RestoreSheet.swift`; modify `SettingsWindow.swift`, `AppModel.swift`, `BackupsView.swift`, `KeysView.swift` (macro choices), string tables, READMEs, `docs/protocolo-cable-hub.md` §9 (the line that says `0x03`/`0x05` are never used); tests `MacroDraftTests`, `MacroRecorderTests`, captures.

**Consumes:** Task 21's `MacroPage`, `Macro`, `MacroEvent`, `MacroPageState`, `applyMacros`, `restore`, `BackupManifest.folder`, `BackupStore.blocks(of:)`.

- [ ] `MacroDraft` (pure): up to 4 macros, add at the end, rename, delete the last, edit steps (add key press+release pair, remove, reorder, set delay), `usedBytes`/`safeCapacity`, `page() throws`.
- [ ] `MacroRecorder`: turns a sequence of (key code, down/up, time) into `[MacroEvent]` with the gap to the next event as each delay (minimum 10, last event 10), using `HIDUsageMap`; keys it cannot map are dropped as a pair. In the view it listens with a local `NSEvent` monitor only while «Grabar» is on and the Tecla window is key; it never uses a global monitor.
- [ ] `MacrosView`: list of macros with name and step count; editor with the steps («Pulsar A», «Soltar A», «esperar 50 ms»), «Grabar»/«Detener», a bar «87 de 126 bytes»; footer «Deshacer» / «Aplicar»; states for an empty page, an unreadable page («Este teclado tiene macros que Tecla no sabe leer. No las tocará.») and no cable.
- [ ] `KeysView`: the «Macros» group lists the macros on the keyboard with a repeat count 1–20.
- [ ] `BackupsView`: a «Restaurar…» action per row that has `keymap-0` or `macros`; `RestoreSheet` lets the user tick «Teclas» / «Macros», says what will change (number of keys), needs the cable, asks for confirmation (experimental text), shows the skipped keys afterwards.
- [ ] First macro save asks once, like Task 22.
- [ ] READMEs and `docs/`: features, limits (4 macros, 126 bytes for now), experimental. Captures `macros.png`. Commit.

## Después de este plan

- Primera prueba real por cable con el usuario delante y su «sí»: una tecla, restaurarla, una macro. Resuelve PTM §I.1–I.3; si el teclado respeta los bytes 126–127, subir `safeCapacity` a 512.
- Capa Fn, modos de repetición 2 y 4, eventos de ratón en macros, perfiles en archivos (fase 5).
