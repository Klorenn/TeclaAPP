import Foundation
import Testing
@testable import TeclaApp
import TeclaKit

/// Layer 0 of the user's F99 Pro: index 3 is Caps Lock, 59 Fn, 6 empty, 108 a «special» 07….
private func realBlock() throws -> KeymapBlock {
    try #require(KeymapBlock(realData("f99pro-receptor-keymap0.bin")))
}

private func block(_ base: KeymapBlock, setting index: Int, to action: KeyAction) throws -> KeymapBlock {
    var bytes = base.bytes
    let raw = action.raw
    bytes.replaceSubrange(4 * index ..< 4 * index + 4,
                          with: [UInt8(raw >> 24), UInt8((raw >> 16) & 0xFF), UInt8((raw >> 8) & 0xFF), UInt8(raw & 0xFF)])
    return try #require(KeymapBlock(bytes))
}

private let control = KeyAction.modifier(bits: 0x01)
private let capsLock = KeyAction.key(usage: 0x39)

@Test func aNewDraftHasNoChanges() throws {
    let draft = KeymapDraft(base: try realBlock(), reference: try realBlock())
    #expect(draft.changes.isEmpty && !draft.hasChanges)
    #expect(draft.action(at: 3) == capsLock)
    #expect(draft.selection == nil)
}

@Test func assigningRecordsTheChangeWithWhatTheDraftSaw() throws {
    var draft = KeymapDraft(base: try realBlock(), reference: try realBlock())
    draft.assign(control, to: 3)
    #expect(draft.action(at: 3) == control)
    #expect(draft.isPending(3) && draft.differsFromReference(3))
    #expect(draft.changes == [KeymapChange(index: 3, action: control, expected: capsLock)])
    // Back to what the keyboard has: no change left.
    draft.assign(capsLock, to: 3)
    #expect(draft.changes.isEmpty)
}

@Test func changesAreSortedByIndexAndTheLastAssignmentWins() throws {
    var draft = KeymapDraft(base: try realBlock(), reference: try realBlock())
    draft.assign(.key(usage: 0x05), to: 9)
    draft.assign(control, to: 3)
    draft.assign(.key(usage: 0x06), to: 9)
    #expect(draft.changes.map(\.index) == [3, 9])
    #expect(draft.changes.last?.action == .key(usage: 0x06))
}

@Test func lockedKeysCannotBeChanged() throws {
    let base = try realBlock()
    var draft = KeymapDraft(base: base, reference: base)
    #expect(draft.lock(at: 59) == .fn)
    #expect(draft.lock(at: 6) == .noKey)
    #expect(draft.lock(at: 3) == nil)
    draft.assign(control, to: 59)
    draft.assign(control, to: 6)
    #expect(draft.changes.isEmpty)
    // Fn on the keyboard now, though not in the reference: locked too.
    let fnNow = try block(base, setting: 3, to: .fn)
    #expect(KeymapDraft(base: fnNow, reference: base).isLocked(3))
    // Without a reference nothing can be decided: locked until it is known.
    #expect(KeymapDraft(base: base, reference: nil).lock(at: 3) == .noReference)
}

@Test func onlyCatalogActionsOrTheOriginalCanBeAssigned() throws {
    let base = try realBlock()
    var draft = KeymapDraft(base: base, reference: base)
    draft.assign(.fn, to: 3)
    draft.assign(.other(raw: 0x0700_001D), to: 3)
    draft.assign(.empty, to: 3)
    draft.assign(.macro(index: 0, count: 1), to: 3)
    #expect(draft.changes.isEmpty)
    // A remapped key can go back to its original, even when that is outside the catalog.
    let remapped = try block(base, setting: 70, to: .key(usage: 0x04))
    var back = KeymapDraft(base: remapped, reference: base)
    back.restore(70)
    #expect(back.changes == [KeymapChange(index: 70, action: .key(usage: 0x87), expected: .key(usage: 0x04))])
}

@Test func restoreAndRestoreAll() throws {
    let reference = try realBlock()
    let remapped = try block(try block(reference, setting: 3, to: control), setting: 9, to: .key(usage: 0x05))
    var draft = KeymapDraft(base: remapped, reference: reference)
    #expect(draft.differsFromReference(3) && !draft.isPending(3))
    #expect(draft.remappedCount == 2)
    draft.restore(3)
    #expect(draft.changes == [KeymapChange(index: 3, action: capsLock, expected: control)])
    draft.restoreAll()
    #expect(draft.changes.map(\.index) == [3, 9])
    #expect(draft.remappedCount == 0)
    // A pending change on a key that was not remapped goes too.
    var fresh = KeymapDraft(base: reference, reference: reference)
    fresh.assign(control, to: 3)
    fresh.restoreAll()
    #expect(fresh.changes.isEmpty)
}

@Test func discardKeepsTheSelection() throws {
    var draft = KeymapDraft(base: try realBlock(), reference: try realBlock())
    draft.selection = 3
    draft.assign(control, to: 3)
    draft.discard()
    #expect(draft.changes.isEmpty && draft.selection == 3)
}

@Test func aNewBlockUnderTheDraftStartsItAgain() throws {
    let base = try realBlock()
    var draft = KeymapDraft(base: base, reference: base)
    draft.selection = 3
    draft.assign(control, to: 3)
    // The same block again (a view update): nothing lost.
    draft.follow(base: base, reference: base)
    #expect(draft.changes.count == 1)
    // The keyboard's map changed (a save, a reread): the draft starts from it, keeping the key.
    let saved = try block(base, setting: 3, to: control)
    draft.follow(base: saved, reference: base)
    #expect(draft.changes.isEmpty && draft.selection == 3 && draft.action(at: 3) == control)
    // The reference arrives later: the same.
    var early = KeymapDraft(base: base, reference: nil)
    early.follow(base: base, reference: base)
    #expect(early.reference == base)
}

/// A new block that differs elsewhere keeps the edits of the keys it did not change; a key the
/// keyboard changed starts from what it has now.
@Test func aNewBlockKeepsTheEditsOfTheKeysItDidNotChange() throws {
    let base = try realBlock()
    var draft = KeymapDraft(base: base, reference: base)
    draft.assign(control, to: 3)
    draft.assign(capsLock, to: 2)   // Tab
    #expect(draft.changes.count == 2)
    let moved = try block(base, setting: 2, to: .key(usage: 0x05))
    draft.follow(base: moved, reference: base)
    #expect(draft.changes.map(\.index) == [3] && draft.action(at: 2) == .key(usage: 0x05))
    #expect(draft.changes.first?.expected == capsLock)
}

@Test func fn1IsLockedLikeFn() throws {
    let base = try realBlock()
    let fn1 = KeyAction(raw: 0x0D01_0000)
    var draft = KeymapDraft(base: try block(base, setting: 3, to: fn1), reference: base)
    #expect(draft.lock(at: 3) == .fn)
    draft.assign(control, to: 3)
    #expect(draft.changes.isEmpty)
}

@Test func aMapThatDoesNotMatchTheReferenceLocksEveryKey() throws {
    let reference = try realBlock()
    // A key emptied on the keyboard: `KeymapPlan` would refuse any save.
    let emptied = try block(reference, setting: 9, to: .empty)
    var draft = KeymapDraft(base: emptied, reference: reference)
    #expect(!draft.isPlausible)
    #expect(draft.lock(at: 3) == .mapMismatch)
    draft.assign(control, to: 3)
    #expect(draft.changes.isEmpty)
    #expect(KeymapDraft(base: reference, reference: reference).isPlausible)
}

/// A macro on the keyboard can go on a key, 1 to 20 times; one that is not there cannot.
@Test func macrosOnTheKeyboardCanBeAssigned() throws {
    let base = try realBlock()
    var draft = KeymapDraft(base: base, reference: base, macroCount: 2)
    draft.assign(.macro(index: 2, count: 1), to: 3)
    draft.assign(.macro(index: 0, count: 21), to: 3)
    #expect(draft.changes.isEmpty)
    draft.assign(.macro(index: 1, count: 20), to: 3)
    #expect(draft.changes == [KeymapChange(index: 3, action: .macro(index: 1, count: 20), expected: capsLock)])
    // Fewer macros on the keyboard after a new read: the draft starts again with the new count.
    draft.follow(base: base, reference: base, macroCount: 1)
    #expect(draft.changes.isEmpty && draft.macroCount == 1)
    #expect(!draft.canAssign(.macro(index: 1, count: 1), to: 3))
    #expect(draft.canAssign(.macro(index: 0, count: 1), to: 3))
    // Fn stays locked.
    #expect(!draft.canAssign(.macro(index: 0, count: 1), to: 59))
}

/// A key whose original is a macro can always get it back while that macro is on the keyboard,
/// as the library allows; when it is not, the draft says why.
@Test func anOriginalMacroComesBackOnlyIfTheMacroIsThere() throws {
    let base = try realBlock()
    let reference = try block(base, setting: 9, to: .macro(index: 1, count: 30))
    var draft = KeymapDraft(base: base, reference: reference, macroCount: 2)
    draft.restore(9)
    #expect(draft.changes == [KeymapChange(index: 9, action: .macro(index: 1, count: 30), expected: base[9])])
    #expect(draft.originalRefusal(at: 9) == nil)
    var missing = KeymapDraft(base: base, reference: reference, macroCount: 1)
    missing.restore(9)
    #expect(missing.changes.isEmpty)
    #expect(missing.originalRefusal(at: 9) == .macroMissing(index: 9))
}

/// When only the number of macros changes, the key edits stay; only those pointing at a macro
/// that is gone are dropped.
@Test func aNewMacroCountKeepsTheEditsThatStillHold() throws {
    let base = try realBlock()
    var draft = KeymapDraft(base: base, reference: base, macroCount: 2, selection: 3)
    draft.assign(control, to: 3)
    draft.assign(.macro(index: 1, count: 2), to: 9)
    draft.assign(.macro(index: 0, count: 1), to: 10)
    draft.follow(base: base, reference: base, macroCount: 1)
    #expect(draft.macroCount == 1 && draft.selection == 3)
    #expect(draft.changes.map(\.index) == [3, 10])
    draft.follow(base: base, reference: base, macroCount: 3)
    #expect(draft.changes.map(\.index) == [3, 10])
}
