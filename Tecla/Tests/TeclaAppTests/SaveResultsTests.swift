import Testing
@testable import TeclaApp
import TeclaKit

private let saved = CableSaveOutcome(text: "Guardado y comprobado", isError: false, summary: "")
private let failed = CableSaveOutcome(text: "No se pudo", isError: true, summary: "")

@Test func aKeySaveCountsForTheKeysTabOnly() {
    var results = SaveResults()
    results.start(.keys)
    results.finish(saved, subject: .keys, current: true)
    #expect(results.confirmedKeymapSaves == 1 && results.confirmedSaves == 0)
    #expect(results.keysResult?.text == "Guardado y comprobado")
    #expect(results.lightingResult == nil)
}

@Test func aLightingSaveCountsForTheLightingTabOnly() {
    var results = SaveResults()
    results.start(.lighting)
    results.finish(saved, subject: .lighting, current: true)
    #expect(results.confirmedSaves == 1 && results.confirmedKeymapSaves == 0)
    #expect(results.lightingResult?.text == "Guardado y comprobado")
    #expect(results.keysResult == nil)
}

@Test func errorsAndOtherConnectionsAreNotConfirmed() {
    var results = SaveResults()
    results.finish(failed, subject: .keys, current: true)
    results.finish(saved, subject: .keys, current: false)
    #expect(results.confirmedKeymapSaves == 0)
    #expect(results.keysResult?.isError == false)
    results.finish(failed, subject: .keys, current: true)
    #expect(results.keysResult?.isError == true)
}

/// Each save carries its own subject: two that overlap count for their own tab.
@Test func overlappingSavesKeepTheirSubjects() {
    var results = SaveResults()
    results.start(.lighting)
    results.start(.keys)
    results.finish(saved, subject: .lighting, current: true)
    #expect(results.confirmedSaves == 1 && results.confirmedKeymapSaves == 0)
    #expect(results.lightingResult != nil && results.keysResult == nil)
}

/// A save that stops before starting changes nothing on screen: a lighting result stays where it is.
@Test func onlyAStartedSaveMovesTheResult() {
    var results = SaveResults()
    results.finish(saved, subject: .lighting, current: true)
    results.refuse("La conexión cambió", subject: .keys)
    #expect(results.keysResult?.text == "La conexión cambió" && results.keysResult?.isError == true)
    #expect(results.lightingResult == nil)
    results.start(.lighting)
    #expect(results.lightingResult == nil && results.keysResult == nil)
}
