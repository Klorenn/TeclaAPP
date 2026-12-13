import Foundation
import Testing
@testable import TeclaApp
import TeclaKit

private let code = "03 00 00 00 01 58"

private func tap(_ code: UInt8) -> [MacroEvent] {
    [MacroEvent(kind: .key, down: true, code: code, delay: 10), MacroEvent(kind: .key, down: false, code: code, delay: 10)]
}

private func source(_ blocks: [String: [UInt8]]) -> RestoreSource {
    let manifest = BackupManifest(date: Date(timeIntervalSince1970: 1_800_000_000), model: "F99 Pro", code: code,
                                  firmware: "", channel: "cable", blocks: blocks.keys.sorted(),
                                  folder: URL(fileURLWithPath: "/nonexistent"))
    return RestoreSource(manifest: manifest, blocks: blocks)
}

private func setting(_ index: Int, to raw: [UInt8], in bytes: [UInt8]) -> [UInt8] {
    var copy = bytes
    copy.replaceSubrange(4 * index ..< 4 * index + 4, with: raw)
    return copy
}

private let real = realData("f99pro-receptor-keymap0.bin")

@Test func choicesStartTickedForWhatTheBackupHas() throws {
    let both = RestoreChoice(source: source(["keymap-0": real, "macros": [UInt8](repeating: 0, count: 512)]))
    #expect(both.offersKeys && both.offersMacros && both.keys && both.macros && both.canRestore(macrosNow: .empty))
    var keysOnly = RestoreChoice(source: source(["keymap-0": real, "lighting": [1, 2, 3]]))
    #expect(keysOnly.offersKeys && !keysOnly.offersMacros && keysOnly.keys && !keysOnly.macros)
    keysOnly.keys = false
    #expect(!keysOnly.canRestore(macrosNow: .empty))
    // A page Tecla cannot read is not offered, and said so.
    let garbage = RestoreChoice(source: source(["macros": [UInt8](repeating: 0xAB, count: 512)]))
    #expect(!garbage.offersMacros && !garbage.canRestore(macrosNow: .empty) && garbage.macrosUnusable)
}

@Test func anotherModelIsTold() {
    let choice = RestoreChoice(source: source(["keymap-0": real]))
    #expect(!choice.isOtherKeyboard(code: code))
    #expect(choice.isOtherKeyboard(code: "03 00 00 00 01 59"))
    #expect(!choice.isOtherKeyboard(code: nil))
}

/// How many keys would change, worked out as the library's restore would.
@Test func theKeysThatWouldChange() throws {
    let reference = try #require(KeymapBlock(real))
    let backup = setting(3, to: [0x00, 0x01, 0x00, 0x00], in: setting(9, to: [0x03, 0x01, 0x02, 0x00], in: real))
    let page = try MacroPage(macros: [try Macro(name: "M1", events: tap(0x04))])
    var choice = RestoreChoice(source: source(["keymap-0": backup, "macros": page.bytes]))
    // With the backup's macro, key 9 can point at it.
    #expect(choice.keyPreview(current: reference, reference: reference, macrosNow: .empty)
            == RestoreChoice.Preview(changes: 2, skipped: 0))
    // Keys only, with no macro on the keyboard: key 9 is left as it is.
    choice.macros = false
    #expect(choice.keyPreview(current: reference, reference: reference, macrosNow: .empty)
            == RestoreChoice.Preview(changes: 1, skipped: 1))
    #expect(choice.keyPreview(current: reference, reference: reference, macrosNow: .page(page))
            == RestoreChoice.Preview(changes: 2, skipped: 0))
    // Not known without the keyboard's map and its original, nor when keys are not restored.
    #expect(choice.keyPreview(current: nil, reference: reference, macrosNow: .empty) == nil)
    choice.keys = false
    #expect(choice.keyPreview(current: reference, reference: reference, macrosNow: .empty) == nil)
}

/// With a macro page on the keyboard Tecla cannot read, the library refuses to restore macros:
/// they are not offered, and keys alone still are.
@Test func anUnreadablePageOnTheKeyboardBlocksMacros() throws {
    let page = try MacroPage(macros: [try Macro(name: "M1", events: tap(0x04))])
    let choice = RestoreChoice(source: source(["keymap-0": real, "macros": page.bytes]))
    #expect(choice.restoresMacros(macrosNow: .page(page)))
    #expect(!choice.restoresMacros(macrosNow: .unreadable))
    #expect(choice.macrosBlocked(macrosNow: .unreadable) && !choice.macrosBlocked(macrosNow: .empty))
    #expect(choice.canRestore(macrosNow: .unreadable))
    var macrosOnly = RestoreChoice(source: source(["macros": page.bytes]))
    #expect(!macrosOnly.canRestore(macrosNow: .unreadable))
    macrosOnly.macros = false
    #expect(!macrosOnly.canRestore(macrosNow: .empty))
}
