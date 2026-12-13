import Testing
@testable import TeclaApp
import TeclaKit

private func tap(_ code: UInt8, delay: UInt32 = 50) -> [MacroEvent] {
    [MacroEvent(kind: .key, down: true, code: code, delay: delay), MacroEvent(kind: .key, down: false, code: code, delay: delay)]
}

private func page(_ macros: [(String, [MacroEvent])]) throws -> MacroPage {
    try MacroPage(macros: macros.map { try Macro(name: $0.0, events: $0.1) })
}

/// Layer 0 of the user's F99 Pro with key 3 pointing at macro `index`.
private func keymap(pointingAt index: UInt8) throws -> KeymapBlock {
    var bytes = realData("f99pro-receptor-keymap0.bin")
    bytes.replaceSubrange(12 ..< 16, with: [0x03, 0x01, 0x01, index])
    return try #require(KeymapBlock(bytes))
}

@Test func aNewDraftShowsThePageAndHasNoChanges() throws {
    let draft = MacroDraft(base: try page([("M1", tap(0x04)), ("M2", tap(0x05))]))
    #expect(draft.items.map(\.name) == ["M1", "M2"])
    #expect(draft.selection == 0)
    #expect(!draft.hasChanges)
    #expect(try draft.page() == draft.base)
    #expect(MacroDraft(base: try page([])).selection == nil)
}

@Test func addingGoesAtTheEndWithAFreeNameUpToFour() throws {
    var draft = MacroDraft(base: try page([("M2", tap(0x04))]))
    draft.add()
    #expect(draft.items.map(\.name) == ["M2", "M1"])
    #expect(draft.selection == 1 && draft.hasChanges)
    draft.add()
    draft.add()
    #expect(draft.items.map(\.name) == ["M2", "M1", "M3", "M4"])
    #expect(!draft.canAdd)
    draft.add()
    #expect(draft.items.count == 4)
}

@Test func onlyTheLastCanBeRemovedAndNotWhenAKeyUsesIt() throws {
    var draft = MacroDraft(base: try page([("M1", tap(0x04)), ("M2", tap(0x05))]), selection: 0)
    #expect(draft.keyUsingLast(keymap: try keymap(pointingAt: 1)) == 3)
    #expect(draft.keyUsingLast(keymap: try keymap(pointingAt: 0)) == nil)
    #expect(draft.keyUsingLast(keymap: nil) == nil)
    draft.removeLast()
    #expect(draft.items.map(\.name) == ["M1"])
    #expect(draft.selection == 0)
    draft.removeLast()
    #expect(draft.items.isEmpty && draft.selection == nil)
    #expect(try draft.page().macros.isEmpty)
}

@Test func namesAreCheckedAsTheyAreTyped() throws {
    var draft = MacroDraft(base: try page([("M1", tap(0x04)), ("M2", tap(0x05))]))
    draft.rename(0, to: "Copiar")
    #expect(draft.nameIsValid(0))
    for bad in ["", "Demasiado", "Añadir", "M2"] {
        draft.rename(0, to: bad)
        #expect(!draft.nameIsValid(0), "\(bad)")
        #expect(draft.problem(keymap: nil) == .badName(macro: 0))
    }
}

@Test func addingAKeyAddsAPressAndARelease() throws {
    var draft = MacroDraft(base: try page([]))
    draft.add()
    #expect(draft.problem(keymap: nil) == .noSteps(macro: 0))
    draft.addPress(.key, code: 0x04, to: 0)
    draft.addPress(.modifier, code: 0xE1, to: 0)
    #expect(draft.items[0].events == tap(0x04) + [MacroEvent(kind: .modifier, down: true, code: 0xE1, delay: 50),
                                                   MacroEvent(kind: .modifier, down: false, code: 0xE1, delay: 50)])
    #expect(draft.problem(keymap: nil) == nil)
    #expect(try draft.page().macros.first?.events.count == 4)
}

/// Removing one step removes its partner too, so the macro stays balanced.
@Test func removingAStepRemovesItsPair() throws {
    let shiftA: [MacroEvent] = [MacroEvent(kind: .modifier, down: true, code: 0xE1, delay: 20)] + tap(0x04)
        + [MacroEvent(kind: .modifier, down: false, code: 0xE1, delay: 10)] + tap(0x04)
    var draft = MacroDraft(base: try page([("M1", shiftA)]))
    #expect(draft.partner(of: 0, in: 0) == 3)
    #expect(draft.partner(of: 2, in: 0) == 1)
    #expect(draft.partner(of: 5, in: 0) == 4)
    draft.removePair(at: 3, in: 0)
    #expect(draft.items[0].events == tap(0x04) + tap(0x04))
    draft.removePair(at: 2, in: 0)
    #expect(draft.items[0].events == tap(0x04))
    _ = try draft.page()
}

@Test func delaysAreClampedAndStepsMoveOnlyIfStillBalanced() throws {
    var draft = MacroDraft(base: try page([("M1", tap(0x04) + tap(0x05))]))
    draft.setDelay(3, at: 0, in: 0)
    #expect(draft.items[0].events[0].delay == MacroEvent.minDelay)
    draft.setDelay(5_000_000, at: 0, in: 0)
    #expect(draft.items[0].events[0].delay == MacroEvent.maxDelay)
    // A down before its own release cannot move past it.
    #expect(!draft.canMove(0, by: 1, in: 0))
    // A's release and B's press can swap: A, B held together.
    #expect(draft.canMove(1, by: 1, in: 0))
    draft.move(1, by: 1, in: 0)
    #expect(draft.items[0].events.map(\.down) == [true, true, false, false])
    #expect(!draft.canMove(0, by: -1, in: 0))
    _ = try draft.page()
}

@Test func bytesAreCountedAsThePageWouldUseThem() throws {
    var draft = MacroDraft(base: try page([("M1", tap(0x04))]))
    #expect(draft.usedBytes == 4 + 1 + 2 + 8)
    #expect(draft.usedBytes == draft.base.usedBytes)
    // What one macro's events may take with everything else as it is.
    #expect(draft.eventCapacity(of: 0) == MacroPage.safeCapacity - (4 + 1 + 2))
    for _ in 0 ..< 14 { draft.addPress(.key, code: 0x05, to: 0) }
    #expect(draft.problem(keymap: nil) == .tooLong(used: draft.usedBytes))
}

@Test func recordedStepsReplaceTheMacros() throws {
    var draft = MacroDraft(base: try page([("M1", tap(0x04))]))
    draft.setEvents(tap(0x05) + tap(0x06), in: 0)
    #expect(draft.items[0].events == tap(0x05) + tap(0x06))
    draft.discard()
    #expect(!draft.hasChanges && draft.items[0].events == tap(0x04))
}

/// A key pointing past the macros on the keyboard would start running a macro added there.
@Test func aMacroAKeyAlreadyPointsAtCannotBeAdded() throws {
    var draft = MacroDraft(base: try page([("M1", tap(0x04))]))
    draft.add()
    draft.addPress(.key, code: 0x05, to: 1)
    #expect(draft.problem(keymap: try keymap(pointingAt: 1)) == .inUse(macro: 1))
    #expect(draft.problem(keymap: try keymap(pointingAt: 0)) == nil)
}

@Test func aNewReadStartsAgainOnlyWhenThePageChanged() throws {
    let first = try page([("M1", tap(0x04))])
    var draft = MacroDraft(base: first)
    draft.follow(base: first)
    #expect(!draft.hasChanges)
    draft.follow(base: try page([("M1", tap(0x04)), ("M2", tap(0x05))]))
    #expect(draft.items.map(\.name) == ["M1", "M2"] && !draft.hasChanges && draft.selection == 0)
}

/// A new read under a draft with edits moves the draft onto it: the macros the user did not
/// touch take the keyboard's, the edited, added and removed ones stay as edited, and whatever
/// the keyboard already holds as edited is no longer a change.
@Test func aNewReadKeepsTheEditsAndFollowsTheRest() throws {
    let first = try page([("M1", tap(0x04)), ("M2", tap(0x05))])
    var draft = MacroDraft(base: first, selection: 1)
    draft.rename(1, to: "X")
    draft.follow(base: first)
    #expect(draft.items[1].name == "X")
    // The keyboard's M1 changed meanwhile: it is followed; the renamed M2 is kept.
    draft.follow(base: try page([("M1", tap(0x06)), ("M2", tap(0x05))]))
    #expect(draft.items.map(\.name) == ["M1", "X"] && draft.items[0].events == tap(0x06))
    #expect(draft.hasChanges && draft.selection == 1)
    // A macro added in the draft stays; macros the keyboard gained are followed while the
    // draft added or removed none.
    var other = MacroDraft(base: first)
    other.rename(0, to: "Y")
    other.follow(base: try page([("M1", tap(0x04)), ("M2", tap(0x05)), ("M3", tap(0x07))]))
    #expect(other.items.map(\.name) == ["Y", "M2", "M3"])
    other.add()
    other.addPress(.key, code: 0x08, to: 3)
    other.follow(base: try page([("M1", tap(0x04)), ("M2", tap(0x05)), ("M3", tap(0x09))]))
    #expect(other.items.map(\.name) == ["Y", "M2", "M3", "M1"] && other.items[2].events == tap(0x09))
    // The keyboard now holds the edit: nothing left to save.
    draft.follow(base: try page([("M1", tap(0x06)), ("X", tap(0x05))]))
    #expect(!draft.hasChanges)
}

@Test func delaysAreParsedOnlyWhenInRange() {
    #expect(MacroDraft.parseDelay("500") == 500)
    #expect(MacroDraft.parseDelay(" 1048575 ") == MacroEvent.maxDelay)
    #expect(MacroDraft.parseDelay("10") == MacroEvent.minDelay)
    for bad in ["", " ", "9", "1048576", "abc", "1.000", "-50", "99999999999999999999"] {
        #expect(MacroDraft.parseDelay(bad) == nil, "\(bad)")
    }
}

/// Every keystroke in a wait field reaches the draft; text that is not a valid wait keeps
/// «Aplicar» off with the step named, never the old value.
@Test func typedWaitsReachTheDraftAtOnce() throws {
    var draft = MacroDraft(base: try page([("M1", tap(0x04))]))
    draft.setDelayText("5", at: 1, in: 0)
    #expect(draft.delayText(at: 1, in: 0) == "5")
    #expect(draft.problem(keymap: nil) == .badDelay(macro: 0, step: 1))
    #expect(draft.hasChanges)
    draft.setDelayText("500", at: 1, in: 0)
    #expect(draft.delayText(at: 1, in: 0) == "500")
    #expect(draft.items[0].events[1].delay == 500)
    #expect(draft.problem(keymap: nil) == nil)
    #expect(try draft.page().macros[0].events[1].delay == 500)
    draft.setDelayText("", at: 1, in: 0)
    #expect(draft.problem(keymap: nil) == .badDelay(macro: 0, step: 1))
    // Removing the step drops what was typed in it.
    draft.removePair(at: 1, in: 0)
    #expect(draft.problem(keymap: nil) == .noSteps(macro: 0))
    draft.discard()
    #expect(!draft.hasChanges && draft.delayText(at: 1, in: 0) == "50")
}

/// The draft refuses exactly what the library refuses: removing B and renaming A to «B»
/// would move a macro, which the library calls deleting one that is not the last.
@Test func theDraftAndTheLibraryAgree() throws {
    let keymap = try #require(KeymapBlock(realData("f99pro-receptor-keymap0.bin")))
    var draft = MacroDraft(base: try page([("A", tap(0x04)), ("B", tap(0x05))]))
    draft.removeLast()
    draft.rename(0, to: "B")
    let built = try draft.page()
    #expect(throws: MacroError.notLast) { try MacroPlan.check(built, replacing: draft.base, keymap: keymap) }
    #expect(draft.problem(keymap: keymap) == .refused(.notLast))
    #expect(draft.problem(keymap: nil) == .refused(.notLast))
    // Agreement on a few drafts: no problem exactly when the library takes the page.
    var drafts: [MacroDraft] = [draft]
    var renamed = MacroDraft(base: try page([("A", tap(0x04)), ("B", tap(0x05))]))
    renamed.rename(1, to: "C")
    drafts.append(renamed)
    var added = MacroDraft(base: try page([("A", tap(0x04))]))
    added.add()
    added.addPress(.key, code: 0x06, to: 1)
    drafts.append(added)
    for draft in drafts {
        let accepted = (try? draft.page()).map { built in
            (try? MacroPlan.check(built, replacing: draft.base, keymap: keymap)) != nil
        } ?? false
        #expect((draft.problem(keymap: keymap) == nil) == accepted)
    }
}
