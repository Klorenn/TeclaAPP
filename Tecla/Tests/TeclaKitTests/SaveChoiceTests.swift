import Foundation
import Testing
@testable import TeclaKit

/// Where «Aplicar» saves: by cable whenever one is open, otherwise over the receiver while it
/// reaches a keyboard it can save to, otherwise nowhere.
@Test func saveLinkPrefersTheCable() {
    #expect(SaveLink.preferred(cableOpen: true, receiverReaches: true) == .cable)
    #expect(SaveLink.preferred(cableOpen: true, receiverReaches: false) == .cable)
    #expect(SaveLink.preferred(cableOpen: false, receiverReaches: true) == .receiver)
    #expect(SaveLink.preferred(cableOpen: false, receiverReaches: false) == nil)
}

/// The first save of a run over each link asks first, each on its own: having said yes to the
/// cable says nothing about the radio, nor the other way round.
@Test func eachLinkAsksForItsFirstSave() {
    var confirmations = SaveConfirmations()
    #expect(confirmations.needsConfirmation(.cable))
    #expect(confirmations.needsConfirmation(.receiver))
    #expect(confirmations.needsConfirmation(nil))

    #expect(confirmations.confirm(asked: .cable, current: .cable) == .save(.cable))
    #expect(!confirmations.needsConfirmation(.cable))
    #expect(confirmations.needsConfirmation(.receiver))

    #expect(confirmations.confirm(asked: .receiver, current: .receiver) == .save(.receiver))
    #expect(!confirmations.needsConfirmation(.receiver))
    #expect(!confirmations.needsConfirmation(.cable))
    #expect(confirmations.needsConfirmation(nil))
}

/// The link changed while the question was open (the cable was plugged in or pulled out): the
/// yes was to another text, so nothing is saved and nothing counts as confirmed; the question is
/// put again for the link there is now.
@Test func aYesToAnotherLinkAsksAgain() {
    var confirmations = SaveConfirmations()
    // Asked by radio, the cable was plugged in meanwhile.
    #expect(confirmations.confirm(asked: .receiver, current: .cable) == .askAgain(.cable))
    #expect(confirmations.needsConfirmation(.receiver))
    #expect(confirmations.needsConfirmation(.cable))
    // Asked by cable, it was pulled out and the receiver reaches the keyboard.
    #expect(confirmations.confirm(asked: .cable, current: .receiver) == .askAgain(.receiver))
    #expect(confirmations.needsConfirmation(.receiver))
    #expect(confirmations.needsConfirmation(.cable))
    // The second question, answered with the link still there, saves.
    #expect(confirmations.confirm(asked: .receiver, current: .receiver) == .save(.receiver))
    #expect(!confirmations.needsConfirmation(.receiver))

    // Even to a link confirmed before: the text on screen spoke of the other one.
    #expect(confirmations.confirm(asked: .cable, current: .receiver) == .askAgain(.receiver))
    #expect(confirmations.needsConfirmation(.cable))
    #expect(!confirmations.needsConfirmation(.receiver))
}

/// No link left when the user says yes: nothing to save, nothing confirmed.
@Test func aYesWithNoLinkLeftSavesNothing() {
    var confirmations = SaveConfirmations()
    #expect(confirmations.confirm(asked: .receiver, current: nil) == .unavailable)
    #expect(confirmations.confirm(asked: .cable, current: nil) == .unavailable)
    #expect(confirmations.needsConfirmation(.receiver))
    #expect(confirmations.needsConfirmation(.cable))
}

/// A save started for one link is not made over another.
@Test func aSaveOnlyGoesOverTheLinkItWasStartedFor() {
    #expect(SaveLink.cable.isStill(.cable))
    #expect(SaveLink.receiver.isStill(.receiver))
    #expect(!SaveLink.receiver.isStill(.cable))
    #expect(!SaveLink.cable.isStill(.receiver))
    #expect(!SaveLink.cable.isStill(nil))
}

// MARK: - Quitting while a save runs

/// What `saving()` answers at each virtual time.
@MainActor
private final class RunningSave {
    let clock: VirtualClock
    let ends: Duration?
    private(set) var asked: [Duration] = []

    init(_ clock: VirtualClock, ends: Duration?) {
        self.clock = clock
        self.ends = ends
    }

    func isSaving() -> Bool {
        asked.append(clock.now())
        guard let ends else { return true }
        return clock.now() < ends
    }
}

/// No save: quits at once, without waiting.
@MainActor
@Test func quittingWithNoSaveDoesNotWait() async {
    let clock = VirtualClock()
    let save = RunningSave(clock, ends: .zero)
    #expect(await QuitWhileSaving.wait(clock: clock) { save.isSaving() })
    #expect(clock.now() == .zero)
    #expect(save.asked == [.zero])
}

/// A save running: the quit waits for it to end, and not a moment longer than the next look.
@MainActor
@Test func quittingWaitsForTheSaveToEnd() async {
    let clock = VirtualClock()
    let save = RunningSave(clock, ends: .milliseconds(2850))
    #expect(await QuitWhileSaving.wait(clock: clock) { save.isSaving() })
    #expect(clock.now() == .milliseconds(2900))  // looked every 100 ms
    #expect(save.asked.count == 30)
}

/// A save that does not end: the quit goes ahead after 15 s.
@MainActor
@Test func quittingWaitsNoLongerThanTheCap() async {
    #expect(QuitWhileSaving.cap == .seconds(15))
    let clock = VirtualClock()
    let stuck = RunningSave(clock, ends: nil)
    #expect(!(await QuitWhileSaving.wait(clock: clock) { stuck.isSaving() }))
    #expect(clock.now() == .seconds(15))

    // The cap is the whole wait, also when it is not a multiple of the look.
    let clock2 = VirtualClock()
    let stuck2 = RunningSave(clock2, ends: nil)
    #expect(!(await QuitWhileSaving.wait(clock: clock2, cap: .milliseconds(250)) { stuck2.isSaving() }))
    #expect(clock2.now() == .milliseconds(250))
    // Ending right at the cap still counts as ended.
    let clock3 = VirtualClock()
    let justInTime = RunningSave(clock3, ends: .seconds(15))
    #expect(await QuitWhileSaving.wait(clock: clock3) { justInTime.isSaving() })
    #expect(clock3.now() == .seconds(15))
}

// MARK: - The receiver's periodic work

/// Nothing is asked of the keyboard by radio while a save by cable is writing it, nor while
/// another request of the connection is in flight; the tick is skipped, and the next one asks.
@Test func receiverTickAsksNothingDuringACableSave() {
    #expect(ReceiverTick.mayAsk(requestsInFlight: 0, cableSaving: false))
    #expect(!ReceiverTick.mayAsk(requestsInFlight: 0, cableSaving: true))
    #expect(!ReceiverTick.mayAsk(requestsInFlight: 1, cableSaving: false))
    #expect(!ReceiverTick.mayAsk(requestsInFlight: 2, cableSaving: true))
}
