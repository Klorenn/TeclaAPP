import Foundation
import TeclaKit

/// «Macros»: the macro page being edited, starting from the one read from the keyboard
/// (`base`). Up to `MacroPage.maxMacros`, added at the end and removed only from the end, so no
/// macro a key points at moves. Steps are added and removed as press/release pairs, so a macro
/// stays balanced; `page()` builds what «Aplicar» saves, with the library's own checks.
struct MacroDraft: Equatable {
    struct Item: Equatable {
        var name: String
        var events: [MacroEvent]
    }

    /// Why the draft cannot be saved as it is, by macro index.
    enum Problem: Equatable {
        /// Not 1…8 printable ASCII characters, or the same as another macro's.
        case badName(macro: Int)
        case noSteps(macro: Int)
        /// More than `MacroPage.safeCapacity` bytes.
        case tooLong(used: Int)
        /// The text typed as the wait of a step is not a whole number of ms in the library's range.
        case badDelay(macro: Int, step: Int)
        /// A key of layer 0 points at this macro index, and the page would move, remove or
        /// newly create the macro there.
        case inUse(macro: Int)
        /// Any other reason the library refuses the page (`MacroPage`, `MacroPlan.check`).
        case refused(MacroError)
    }

    private struct StepID: Hashable {
        let macro: Int
        let step: Int
    }

    /// The wait each step added by hand gets, in ms.
    static let defaultDelay: UInt32 = 50

    /// The page as read from the keyboard (or confirmed by the last save).
    private(set) var base: MacroPage
    private(set) var items: [Item]
    /// The macro being edited.
    var selection: Int?
    /// Wait texts as typed that are not a valid wait, by step. A valid one goes straight into
    /// the step's event.
    private var badDelays: [StepID: String] = [:]

    init(base: MacroPage, selection: Int? = nil) {
        self.base = base
        items = Self.items(of: base)
        self.selection = selection ?? (items.isEmpty ? nil : 0)
    }

    private static func items(of page: MacroPage) -> [Item] {
        page.macros.map { Item(name: $0.name, events: $0.events) }
    }

    var hasChanges: Bool { items != Self.items(of: base) || !badDelays.isEmpty }

    // MARK: - Macros

    var canAdd: Bool { items.count < MacroPage.maxMacros }

    /// A new macro at the end, named «M1»…«M4» (the first free), with no steps yet; selected.
    mutating func add() {
        guard canAdd else { return }
        let names = Set(items.map(\.name))
        let name = (1...MacroPage.maxMacros + 1).lazy.map { "M\($0)" }.first { !names.contains($0) } ?? "M"
        items.append(Item(name: name, events: []))
        selection = items.count - 1
    }

    /// The key of layer 0 that points at the last macro, if it is on the keyboard: then it
    /// cannot be removed. Macros added in the draft are not on the keyboard.
    func keyUsingLast(keymap: KeymapBlock?) -> Int? {
        guard let keymap, let last = items.indices.last, last < base.macros.count else { return nil }
        return MacroPlan.references(in: keymap).first { $0.macro == last }?.key
    }

    mutating func removeLast() {
        guard !items.isEmpty else { return }
        forgetTyping(in: items.count - 1)
        items.removeLast()
        if let selection, selection >= items.count { self.selection = items.isEmpty ? nil : items.count - 1 }
    }

    mutating func rename(_ macro: Int, to name: String) {
        guard items.indices.contains(macro) else { return }
        items[macro].name = name
    }

    /// 1…8 printable ASCII characters, not another macro's name.
    func nameIsValid(_ macro: Int) -> Bool {
        guard items.indices.contains(macro) else { return false }
        let name = items[macro].name
        let scalars = name.unicodeScalars
        guard (1...Macro.maxNameLength).contains(scalars.count),
              scalars.allSatisfy({ (0x20...0x7E).contains($0.value) }) else { return false }
        return !items.indices.contains { $0 != macro && items[$0].name == name }
    }

    // MARK: - Steps

    /// A press and its release of `code`, at the end of `macro`.
    mutating func addPress(_ kind: MacroEvent.Kind, code: UInt8, to macro: Int) {
        guard items.indices.contains(macro) else { return }
        items[macro].events += [MacroEvent(kind: kind, down: true, code: code, delay: Self.defaultDelay),
                                MacroEvent(kind: kind, down: false, code: code, delay: Self.defaultDelay)]
    }

    /// The other half of the step's pair: the release of a press, or the press of a release.
    func partner(of step: Int, in macro: Int) -> Int? {
        guard items.indices.contains(macro) else { return nil }
        let events = items[macro].events
        guard events.indices.contains(step) else { return nil }
        let event = events[step]
        let same = { (other: MacroEvent) in other.kind == event.kind && other.code == event.code }
        return event.down ? events[(step + 1)...].firstIndex(where: same)
                          : events[..<step].lastIndex(where: same)
    }

    /// The step and its partner.
    mutating func removePair(at step: Int, in macro: Int) {
        guard items.indices.contains(macro), items[macro].events.indices.contains(step) else { return }
        forgetTyping(in: macro)
        let indices = [step, partner(of: step, in: macro)].compactMap { $0 }.sorted(by: >)
        for index in indices { items[macro].events.remove(at: index) }
    }

    /// The wait after the step, clamped to what the library writes.
    mutating func setDelay(_ ms: UInt32, at step: Int, in macro: Int) {
        guard items.indices.contains(macro), items[macro].events.indices.contains(step) else { return }
        let event = items[macro].events[step]
        items[macro].events[step] = MacroEvent(kind: event.kind, down: event.down, code: event.code,
                                               delay: min(max(ms, MacroEvent.minDelay), MacroEvent.maxDelay))
    }

    /// What the wait field of a step shows: the text typed if it is not a valid wait yet,
    /// otherwise the step's delay.
    func delayText(at step: Int, in macro: Int) -> String {
        if let typed = badDelays[StepID(macro: macro, step: step)] { return typed }
        guard items.indices.contains(macro), items[macro].events.indices.contains(step) else { return "" }
        return String(items[macro].events[step].delay)
    }

    /// Each keystroke in a wait field: a valid wait goes into the step at once; anything else
    /// is kept as typed and keeps the draft from being saved (`Problem.badDelay`).
    mutating func setDelayText(_ text: String, at step: Int, in macro: Int) {
        guard items.indices.contains(macro), items[macro].events.indices.contains(step) else { return }
        let id = StepID(macro: macro, step: step)
        if let delay = Self.parseDelay(text) {
            badDelays[id] = nil
            setDelay(delay, at: step, in: macro)
        } else {
            badDelays[id] = text
        }
    }

    /// A wait as typed: digits only (spaces around are ignored), within the library's range;
    /// `nil` otherwise.
    static func parseDelay(_ text: String) -> UInt32? {
        let digits = text.trimmingCharacters(in: .whitespaces)
        guard !digits.isEmpty, digits.unicodeScalars.allSatisfy({ (48...57).contains($0.value) }), digits.count <= 10,
              let value = UInt64(digits), value >= MacroEvent.minDelay, value <= MacroEvent.maxDelay else { return nil }
        return UInt32(value)
    }

    /// Steps moved or went: what was typed in their fields no longer belongs to them.
    private mutating func forgetTyping(in macro: Int) {
        badDelays = badDelays.filter { $0.key.macro != macro }
    }

    /// The step can swap places with the one `offset` (±1) away and the macro stays balanced.
    func canMove(_ step: Int, by offset: Int, in macro: Int) -> Bool {
        guard items.indices.contains(macro) else { return false }
        var events = items[macro].events
        guard events.indices.contains(step), events.indices.contains(step + offset) else { return false }
        events.swapAt(step, step + offset)
        return Self.isBalanced(events)
    }

    mutating func move(_ step: Int, by offset: Int, in macro: Int) {
        guard canMove(step, by: offset, in: macro) else { return }
        // What was typed moves with its step.
        let here = StepID(macro: macro, step: step), there = StepID(macro: macro, step: step + offset)
        (badDelays[here], badDelays[there]) = (badDelays[there], badDelays[here])
        items[macro].events.swapAt(step, step + offset)
    }

    /// The recorded steps, in place of the macro's.
    mutating func setEvents(_ events: [MacroEvent], in macro: Int) {
        guard items.indices.contains(macro) else { return }
        forgetTyping(in: macro)
        items[macro].events = events
    }

    private static func isBalanced(_ events: [MacroEvent]) -> Bool {
        var held: [(MacroEvent.Kind, UInt8)] = []
        for event in events {
            let index = held.firstIndex { $0.0 == event.kind && $0.1 == event.code }
            if event.down {
                guard index == nil else { return false }
                held.append((event.kind, event.code))
            } else {
                guard let index else { return false }
                held.remove(at: index)
            }
        }
        return held.isEmpty
    }

    // MARK: - Size and saving

    /// Bytes the page would use: the directory and each `[L][name][events]`.
    var usedBytes: Int {
        items.reduce(4 * items.count) { $0 + 1 + $1.name.utf8.count + 4 * $1.events.count }
    }

    /// Bytes `macro`'s events may take with everything else as it is.
    func eventCapacity(of macro: Int) -> Int {
        guard items.indices.contains(macro) else { return 0 }
        return MacroPage.safeCapacity - (usedBytes - 4 * items[macro].events.count)
    }

    /// The first thing that keeps the draft from being saved: the draft's own checks, then
    /// whatever the library refuses (`MacroPage`, then `MacroPlan.check` against `keymap`, layer
    /// 0 on the keyboard; without it, against a map with no macro keys, which still catches a
    /// macro that moves). `nil` exactly when the library would take the page.
    func problem(keymap: KeymapBlock?) -> Problem? {
        if let bad = items.indices.first(where: { !nameIsValid($0) }) { return .badName(macro: bad) }
        if let empty = items.indices.first(where: { items[$0].events.isEmpty }) { return .noSteps(macro: empty) }
        if let typed = badDelays.keys.min(by: { ($0.macro, $0.step) < ($1.macro, $1.step) }) {
            return .badDelay(macro: typed.macro, step: typed.step)
        }
        if usedBytes > MacroPage.safeCapacity { return .tooLong(used: usedBytes) }
        do {
            let page = try page()
            try MacroPlan.check(page, replacing: base, keymap: keymap ?? Self.noMacroKeys)
        } catch {
            if case .inUse(let index) = error { return .inUse(macro: index) }
            if case .tooLong(let used) = error { return .tooLong(used: used) }
            return .refused(error)
        }
        return nil
    }

    /// A layer 0 where no key points at a macro.
    private static let noMacroKeys = KeymapBlock([UInt8](repeating: 0, count: KeymapBlock.byteCount))!

    /// The page to save, as the library builds and checks it.
    func page() throws(MacroError) -> MacroPage {
        var macros: [Macro] = []
        for item in items { macros.append(try Macro(name: item.name, events: item.events)) }
        return try MacroPage(macros: macros)
    }

    /// Back to the page read; the selection stays where it can.
    mutating func discard() {
        badDelays = [:]
        items = Self.items(of: base)
        if let selection, selection >= items.count { self.selection = items.isEmpty ? nil : items.count - 1 }
    }

    /// There is something to save and the library would take it (with «Aplicar» ready).
    func canSave(keymap: KeymapBlock?) -> Bool { hasChanges && problem(keymap: keymap) == nil }

    /// What «Macros» holds once the keyboard's page is `state`: the draft moved onto it
    /// (`follow`), or a new one. While the page is not known or not readable the draft waits as
    /// it is («Aplicar» is off meanwhile); it is dropped only when the user discards it, a save is
    /// confirmed, or the keyboard goes away (the view's `connection`).
    static func following(_ draft: MacroDraft?, state: MacroPageState) -> MacroDraft? {
        guard let page = state.page else { return draft }
        guard var draft else { return MacroDraft(base: page) }
        draft.follow(base: page)
        return draft
    }

    /// A new read of the keyboard; the same page changes nothing. Without edits the draft is the
    /// new page. With edits it moves onto it: each macro the user did not touch takes the
    /// keyboard's (and one the keyboard no longer has at the end goes), macros the keyboard
    /// gained are added while the draft added or removed none, and what the user renamed,
    /// changed, added or removed stays as edited. `problem` checks the result against the new
    /// page before «Aplicar»; whatever the keyboard already holds as edited is no longer a change.
    mutating func follow(base newBase: MacroPage) {
        guard newBase != base else { return }
        let selection = self.selection
        guard hasChanges else {
            self = MacroDraft(base: newBase, selection: Self.clamp(selection, count: newBase.macros.count))
            return
        }
        let old = Self.items(of: base), new = Self.items(of: newBase)
        let edited = items, typedIn = Set(badDelays.keys.map(\.macro))
        let untouched = { (index: Int) in index < old.count && edited[index] == old[index] && !typedIn.contains(index) }
        var merged = items
        for index in merged.indices where untouched(index) && index < new.count { merged[index] = new[index] }
        while let last = merged.indices.last, last >= new.count, untouched(last) { merged.removeLast() }
        if items.count == old.count, new.count > old.count { merged += new[old.count...] }
        base = newBase
        items = merged
        badDelays = badDelays.filter { items.indices.contains($0.key.macro) }
        self.selection = Self.clamp(selection, count: items.count)
    }

    private static func clamp(_ selection: Int?, count: Int) -> Int? {
        selection.map { min($0, count - 1) }.flatMap { $0 >= 0 ? $0 : nil }
    }
}
