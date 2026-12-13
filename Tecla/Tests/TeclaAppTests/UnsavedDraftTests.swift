import Foundation
import Testing
@testable import TeclaApp
import TeclaKit

/// An F99 Pro on its cable for «Teclas» and «Macros»: the real layer 0, an empty macro page, and
/// for each save either the error queued for it or what the writer would do. Only the keymap and
/// the macro page are answered; the rest fails, which a connection takes as «not read yet».
private actor DraftCableLink: CableLink {
    private var keymap = realData("f99pro-receptor-keymap0.bin")
    private var macros = [UInt8](repeating: 0, count: 512)
    private var keymapFailure: (any Error)?
    private var macroFailure: (any Error)?
    /// The save is written before the failure is thrown (a write the reread could not confirm).
    private var writesBeforeFailing = false
    private var onRead: (@Sendable () async -> Void)?

    func failNextSave(with error: any Error, afterWriting: Bool = false) {
        keymapFailure = error
        macroFailure = error
        writesBeforeFailing = afterWriting
    }

    func setOnRead(_ hook: @escaping @Sendable () async -> Void) { onRead = hook }

    func identify() async throws -> Identity {
        Identity(code: ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58]), firmware: [])
    }

    func readBatteryReply() async throws -> (status: BatteryStatus, raw: [UInt8]) { throw CableError.noResponse }
    func read() async throws -> (block: [UInt8], palette: [UInt8]) { throw CableError.noResponse }
    func readPerKey() async throws -> PerKeyColors { throw CableError.noResponse }

    func readKeymap() async throws -> [UInt8] {
        if let onRead { await onRead() }
        return keymap
    }

    func readMacros() async throws -> [UInt8] {
        if let onRead { await onRead() }
        return macros
    }

    func apply(_ change: LightingChange, color: (UInt8, UInt8, UInt8)?) async throws -> CableSaveReceipt {
        throw CableError.noResponse
    }

    func applyPerKey(_ colors: PerKeyColors, ensureCustomMode: Bool) async throws -> CableSaveReceipt {
        throw CableError.noResponse
    }

    func applyKeymap(_ changes: [KeymapChange], reference: KeymapBlock) async throws -> KeymapSaveReceipt {
        let fresh = try #require(KeymapBlock(keymap))
        if let error = keymapFailure, !writesBeforeFailing {
            keymapFailure = nil
            throw error
        }
        let planned = try KeymapPlan.apply(changes, to: fresh, reference: reference, macroCount: 0)
        keymap = planned.bytes
        if let error = keymapFailure {
            keymapFailure = nil
            throw error
        }
        return KeymapSaveReceipt(backup: URL(fileURLWithPath: "/copias/cable/k"), keymap: planned)
    }

    func applyMacros(_ page: MacroPage, reference: KeymapBlock?) async throws -> MacroSaveReceipt {
        if let error = macroFailure, !writesBeforeFailing {
            macroFailure = nil
            throw error
        }
        macros = page.bytes
        if let error = macroFailure {
            macroFailure = nil
            throw error
        }
        return MacroSaveReceipt(backup: URL(fileURLWithPath: "/copias/cable/m"), page: page)
    }

    func restore(keymap: KeymapBlock?, macros: [UInt8]?, restoresMacros: Bool,
                 reference: KeymapBlock) async throws -> RestoreReceipt {
        throw CableError.noResponse
    }
}

/// What the view would hold as the draft, each time the reread starts.
@MainActor private final class Drafts<Draft> {
    var seen: [Draft?] = []
}

@MainActor
private func connected(_ link: DraftCableLink) async -> (CableConnection, URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("tecla-borradores-\(UUID().uuidString)")
    let connection = CableConnection(link: link, reference: KeymapReference(root: root))
    await connection.round()
    return (connection, root)
}

private let notConfirmed = CableError.writeNotConfirmed(backup: URL(fileURLWithPath: "/copias/cable/x"), mismatch: true)

/// What «Grabar» makes of ⇧ held over A.
private func recordedShiftA() -> [MacroEvent] {
    var recorder = MacroRecorder(physical: .ansi, capacity: MacroPage.safeCapacity)
    _ = recorder.flagsChanged(0x38, flags: 0x02 | 1 << 17, at: 0)
    _ = recorder.key(0x00, down: true, at: 0.1)
    _ = recorder.key(0x00, down: false, at: 0.2)
    _ = recorder.flagsChanged(0x38, flags: 0, at: 0.3)
    return recorder.events(endingAt: 0.4)
}

/// A macro save given up while the user is typing sends nothing: the recorded macro stays in the
/// draft, before and after the reread, and «Aplicar» is on again.
@MainActor @Test func aRefusedMacroSaveKeepsTheRecordedMacro() async throws {
    let link = DraftCableLink()
    let (connection, root) = await connected(link)
    defer { try? FileManager.default.removeItem(at: root) }
    var draft = try #require(MacroDraft.following(nil, state: connection.macroPage))
    draft.add()
    draft.setEvents(recordedShiftA(), in: 0)
    #expect(draft.canSave(keymap: connection.keymapBlock) && connection.macroSaveAvailability == .ready)

    let during = Drafts<MacroDraft>()
    let pending = draft
    await link.setOnRead { await MainActor.run { during.seen.append(MacroDraft.following(pending, state: connection.macroPage)) } }
    await link.failNextSave(with: CableError.notSavedWhileTyping)
    let outcome = await connection.applyMacros(try draft.page()) {}
    #expect(outcome?.isError == true && outcome?.text == ErrorText.message(for: CableError.notSavedWhileTyping))
    #expect(during.seen.count == 1 && during.seen.first??.items == draft.items)

    draft = try #require(MacroDraft.following(draft, state: connection.macroPage))
    #expect(draft.items.first?.events == recordedShiftA() && draft.hasChanges)
    #expect(draft.canSave(keymap: connection.keymapBlock) && connection.macroSaveAvailability == .ready)
}

/// A key save that fails keeps every key changed in the draft.
@MainActor @Test func aFailedKeySaveKeepsTheKeyEdits() async throws {
    let link = DraftCableLink()
    let (connection, root) = await connected(link)
    defer { try? FileManager.default.removeItem(at: root) }
    var draft = try #require(KeymapDraft.following(nil, block: connection.keymapBlock,
                                                   reference: connection.keymapReference, macroCount: 0))
    draft.assign(.modifier(bits: 0x01), to: 3)   // Caps Lock → Control
    draft.assign(.key(usage: 0x39), to: 2)       // Tab → Caps Lock
    let edits = draft.changes
    #expect(edits.count == 2 && connection.keymapSaveAvailability == .ready)

    for error: any Error in [CableError.notSavedWhileTyping, CableError.noResponse] {
        let during = Drafts<KeymapDraft>()
        let pending = draft
        await link.setOnRead {
            await MainActor.run {
                during.seen.append(KeymapDraft.following(pending, block: connection.keymapBlock,
                                                         reference: connection.keymapReference, macroCount: 0))
            }
        }
        await link.failNextSave(with: error)
        let outcome = await connection.applyKeymap(draft.changes) {}
        #expect(outcome?.isError == true)
        #expect(during.seen.count == 1 && during.seen.first??.changes == edits, "\(error)")
        draft = try #require(KeymapDraft.following(draft, block: connection.keymapBlock,
                                                   reference: connection.keymapReference, macroCount: 0))
        #expect(draft.changes == edits && connection.keymapSaveAvailability == .ready, "\(error)")
    }
}

/// A save the reread could not confirm, though the write did land: once the reread arrives the
/// draft has nothing left to save, in «Teclas» and in «Macros».
@MainActor @Test func anUnconfirmedSaveThatLandedLeavesNoChanges() async throws {
    let link = DraftCableLink()
    let (connection, root) = await connected(link)
    defer { try? FileManager.default.removeItem(at: root) }
    var keys = try #require(KeymapDraft.following(nil, block: connection.keymapBlock,
                                                  reference: connection.keymapReference, macroCount: 0))
    keys.assign(.modifier(bits: 0x01), to: 3)
    await link.failNextSave(with: notConfirmed, afterWriting: true)
    _ = await connection.applyKeymap(keys.changes) {}
    keys = try #require(KeymapDraft.following(keys, block: connection.keymapBlock,
                                              reference: connection.keymapReference, macroCount: 0))
    #expect(!keys.hasChanges && keys.action(at: 3) == .modifier(bits: 0x01))

    var macros = try #require(MacroDraft.following(nil, state: connection.macroPage))
    macros.add()
    macros.setEvents(recordedShiftA(), in: 0)
    await link.failNextSave(with: notConfirmed, afterWriting: true)
    _ = await connection.applyMacros(try macros.page()) {}
    macros = try #require(MacroDraft.following(macros, state: connection.macroPage))
    #expect(!macros.hasChanges && macros.items.first?.events == recordedShiftA())
}

/// The draft waits while the map or the page is not known (a reread that failed): it is not
/// dropped, and the next read is followed.
@Test func anUnknownValueKeepsTheDraft() throws {
    let block = try #require(KeymapBlock(realData("f99pro-receptor-keymap0.bin")))
    var keys = KeymapDraft(base: block, reference: block)
    keys.assign(.modifier(bits: 0x01), to: 3)
    #expect(KeymapDraft.following(keys, block: nil, reference: block, macroCount: 0) == keys)
    #expect(KeymapDraft.following(nil, block: nil, reference: block, macroCount: 0) == nil)

    var macros = MacroDraft(base: try MacroPage(macros: []))
    macros.add()
    for state in [MacroPageState.unknown, .unreadable] {
        #expect(MacroDraft.following(macros, state: state) == macros)
    }
    #expect(MacroDraft.following(nil, state: .unknown) == nil)
}
