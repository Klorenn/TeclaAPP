import TeclaKit

/// «Teclas»: what each key of layer 0 will do, by the keyboard's own indices (0…125). It starts
/// from the block read (`base`) and keeps only the keys that would change; each change carries
/// what the draft saw (`KeymapChange.expected`), so a save on a keyboard whose map moved
/// meanwhile is refused for those keys, not written over them (`KeymapPlan`).
struct KeymapDraft: Equatable {
    /// Why a key cannot be changed. The rules are `KeymapPlan`'s, so «Aplicar» is never offered
    /// for something the save would refuse.
    enum Lock: Equatable {
        /// Fn or Fn1 (any `0D……`), now or in the reference: without it the keyboard loses its Fn layer.
        case fn
        /// No key at this place in the reference map.
        case noKey
        /// The reference map is not known yet, so neither is the original.
        case noReference
        /// The keyboard's map does not match the reference where keys are empty or Fn
        /// (`KeymapPlan.implausibleIndices`): every save would be refused, so nothing changes.
        case mapMismatch
    }

    /// Layer 0 as read from the keyboard (or confirmed by the last save).
    private(set) var base: KeymapBlock
    /// The first layer 0 Tecla read for this model (`KeymapReference`): each key's original.
    private(set) var reference: KeymapBlock?
    /// The keyboard's map looks like the reference (`KeymapPlan.implausibleIndices` is empty):
    /// otherwise `KeymapPlan` refuses any save. Worked out once: `base` and `reference` never
    /// change in place (`follow` makes a new draft and puts the edits back).
    let isPlausible: Bool
    /// How many macros the keyboard has (its macro page): a key may point at those only.
    let macroCount: Int
    /// The key being edited, by its index.
    var selection: Int?
    /// Index → what it will do, only where that differs from `base`.
    private var assigned: [Int: KeyAction] = [:]

    /// The most times a key runs a macro that Tecla offers.
    static let maxMacroRepeat = 20

    init(base: KeymapBlock, reference: KeymapBlock?, macroCount: Int = 0, selection: Int? = nil) {
        self.base = base
        self.reference = reference
        self.macroCount = macroCount
        self.selection = selection
        isPlausible = reference.flatMap { KeymapPlan.implausibleIndices(base, reference: $0)?.isEmpty } == true
    }

    /// What the key at `index` will do: the change, or what the keyboard has.
    func action(at index: Int) -> KeyAction { assigned[index] ?? base[index] }

    /// The key's original, if the reference is known.
    func original(at index: Int) -> KeyAction? { reference?[index] }

    func lock(at index: Int) -> Lock? {
        guard let reference else { return .noReference }
        if Self.isFnLayer(base[index]) || Self.isFnLayer(reference[index]) { return .fn }
        if reference[index] == .empty { return .noKey }
        if !isPlausible { return .mapMismatch }
        return nil
    }

    /// `0D……`, the type byte `KeymapPlan` locks (Fn, Fn1).
    private static func isFnLayer(_ action: KeyAction) -> Bool { action.raw >> 24 == 0x0D }

    func isLocked(_ index: Int) -> Bool { lock(at: index) != nil }

    /// Whether `action` may be put on the key at `index`: exactly what the library would take
    /// (`KeymapPlan.apply` on this key alone: one of `KeyActionCatalog`, its own original, or a
    /// macro the keyboard has), and a macro Tecla offers only 1…`maxMacroRepeat` times unless it
    /// is the key's own original.
    func canAssign(_ action: KeyAction, to index: Int) -> Bool {
        guard KeymapBlock.indices.contains(index), !isLocked(index) else { return false }
        if case .macro(_, let count) = action, Int(count) > Self.maxMacroRepeat, action.raw != reference?[index].raw {
            return false
        }
        return refusal(of: action, at: index) == nil
    }

    /// Why the library would refuse `action` on the key at `index` on its own; `nil` if it takes
    /// it, or if it is what the keyboard already has.
    private func refusal(of action: KeyAction, at index: Int) -> KeymapError? {
        guard let reference else { return .locked(index: index) }
        guard action.raw != base[index].raw else { return nil }
        do {
            _ = try KeymapPlan.apply([KeymapChange(index: index, action: action, expected: base[index])],
                                     to: base, reference: reference, macroCount: macroCount)
            return nil
        } catch {
            return error
        }
    }

    /// Why the key's original cannot be put back (for example a macro the keyboard does not
    /// have); `nil` when it can, or when it is not locked out for another reason.
    func originalRefusal(at index: Int) -> KeymapError? {
        guard !isLocked(index), let original = original(at: index) else { return nil }
        return refusal(of: original, at: index)
    }

    /// Puts `action` on the key; nothing if it is locked or `action` may not be written there.
    mutating func assign(_ action: KeyAction, to index: Int) {
        guard KeymapBlock.indices.contains(index), canAssign(action, to: index) else { return }
        assigned[index] = action.raw == base[index].raw ? nil : action
    }

    /// The key back to its original.
    mutating func restore(_ index: Int) {
        guard let original = original(at: index) else { return }
        assign(original, to: index)
    }

    /// Every key that can be changed back to its original.
    mutating func restoreAll() {
        for index in KeymapBlock.indices { restore(index) }
    }

    /// Back to what the keyboard has; the selection stays.
    mutating func discard() {
        assigned = [:]
    }

    /// A new read of the keyboard (or a reference known at last, or another number of macros):
    /// the draft moves onto it, keeping the key selected and the edits that still hold. An edit
    /// is kept only on a key the keyboard still has as the draft saw it, and only if it may still
    /// be written there (`assign`); a key the keyboard changed starts from what it has now, so an
    /// edit that has landed is no longer a change. The same one changes nothing.
    mutating func follow(base: KeymapBlock, reference: KeymapBlock?, macroCount: Int = 0) {
        guard base != self.base || reference != self.reference || macroCount != self.macroCount else { return }
        let kept = assigned
        let seen = self.base
        self = KeymapDraft(base: base, reference: reference, macroCount: macroCount, selection: selection)
        for (index, action) in kept.sorted(by: { $0.key < $1.key }) where base[index].raw == seen[index].raw {
            assign(action, to: index)
        }
    }

    /// What «Teclas» holds once the keyboard's layer 0 is `block`: the draft moved onto it
    /// (`follow`), or a new one. While the map is not known (`nil`: not read yet, or a reread
    /// that failed) the draft waits as it is; it is dropped only when the user discards it, a
    /// save is confirmed, or the keyboard goes away (the view's `connection`).
    static func following(_ draft: KeymapDraft?, block: KeymapBlock?, reference: KeymapBlock?,
                          macroCount: Int) -> KeymapDraft? {
        guard let block else { return draft }
        guard var draft else { return KeymapDraft(base: block, reference: reference, macroCount: macroCount) }
        draft.follow(base: block, reference: reference, macroCount: macroCount)
        return draft
    }

    /// The change to send, by index.
    var changes: [KeymapChange] {
        assigned.keys.sorted().map { KeymapChange(index: $0, action: assigned[$0]!, expected: base[$0]) }
    }

    var hasChanges: Bool { !assigned.isEmpty }

    /// Changed in the draft, not yet on the keyboard.
    func isPending(_ index: Int) -> Bool { assigned[index] != nil }

    /// Will not do its original (`false` without a reference).
    func differsFromReference(_ index: Int) -> Bool {
        guard let original = original(at: index) else { return false }
        return action(at: index).raw != original.raw
    }

    /// The keys that will not do their original and could be restored.
    var remappedCount: Int {
        KeymapBlock.indices.filter { differsFromReference($0) && !isLocked($0) }.count
    }
}

extension KeymapBlock {
    static var indices: Range<Int> { 0..<entryCount }
}
