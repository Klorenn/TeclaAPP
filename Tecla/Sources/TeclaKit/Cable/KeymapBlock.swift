/// One layer of the keymap: 126 entries of four big-endian bytes (504 bytes), entry `i` being the
/// key with per-key colour index `i` (PTM §A.3). The cable's `0x83` and the receiver's `0x41`
/// carry the same layout (PTM §G.6).
public struct KeymapBlock: Equatable, Sendable {
    public static let entryCount = 126
    public static let byteCount = 4 * entryCount

    public private(set) var bytes: [UInt8]

    /// `nil` unless `data` is exactly 504 bytes.
    public init?(_ data: [UInt8]) {
        guard data.count == Self.byteCount else { return nil }
        bytes = data
    }

    public subscript(index: Int) -> KeyAction {
        KeyAction(raw: bytes[4 * index ..< 4 * index + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
    }

    /// The indices whose four bytes differ, ascending.
    public func changedIndices(from other: KeymapBlock) -> [Int] {
        (0..<Self.entryCount).filter { bytes[4 * $0 ..< 4 * $0 + 4] != other.bytes[4 * $0 ..< 4 * $0 + 4] }
    }

    /// The block with entry `index` set to `action`'s four bytes.
    func setting(_ index: Int, to action: KeyAction) -> KeymapBlock {
        var copy = self
        copy.bytes.replaceSubrange(4 * index ..< 4 * index + 4, with: action.bytes)
        return copy
    }
}

/// One key to change: entry `index` to `action`. `expected` is what the key did when the change
/// was decided (the draft's read); the change is refused if the keyboard no longer has it.
public struct KeymapChange: Equatable, Sendable {
    public let index: Int
    public let action: KeyAction
    public let expected: KeyAction

    public init(index: Int, action: KeyAction, expected: KeyAction) {
        self.index = index
        self.action = action
        self.expected = expected
    }
}

/// Why a keymap save was refused before anything was sent. Every `index` is a key's entry in
/// the block (its per-key colour index), never a macro's.
public enum KeymapError: Error, Equatable, Sendable {
    /// The action is not in `KeyActionCatalog`, not a macro Tecla may write, and not the
    /// reference's own value for that key.
    case notAssignable(index: Int)
    /// `0D……` (Fn, Fn1) now or in the reference, or empty in the reference: never changed.
    case locked(index: Int)
    /// Not one of the 126 entries.
    case outOfRange(index: Int)
    /// The keyboard's map no longer has, at these keys, what the change was decided on.
    case changedMeanwhile(indices: [Int])
    /// The key would point at a macro the page read in the same save does not have.
    case macroMissing(index: Int)
    /// The keyboard already holds every change.
    case nothingToChange
    /// The block read (or the one that would be written) does not look like this keyboard's map
    /// (`KeymapPlan.implausibleIndices`): these keys differ from the reference in being empty, or
    /// in their `0D……` value. No indices: the reference itself has no Fn.
    case implausibleBlock(indices: [Int])
}

extension KeymapBlock {
    /// Whether the entry holds `0D……` (Fn, Fn1): its type byte.
    func isFnLayer(_ index: Int) -> Bool { bytes[4 * index] == 0x0D }

    /// At least one entry is exactly Fn (`0D 00 00 00`), as on every keyboard of the family.
    public var hasFn: Bool { (0..<Self.entryCount).contains { self[$0] == .fn } }
}

/// The block to write, worked out from the block just read (`fresh`): pure, so every rule can be
/// tested without a keyboard (Global Constraints of plan 2; PTM §B, §F).
public enum KeymapPlan {
    /// `fresh` with each change applied (a later change of the same key wins), or why not:
    ///
    /// 1. every index is one of the 126 (`outOfRange`);
    /// 2. `fresh` is plausible against `reference` (`implausibleBlock`, see `implausibleIndices`),
    ///    so a zeroed or shifted read is never written back whole;
    /// 3. every key still does what the change was decided on (`changedMeanwhile`, listing them
    ///    all, ascending), so a draft made on an older read never overwrites blindly;
    /// 4. no key is `0D……` (Fn, Fn1) in `fresh` or in `reference`, or empty in `reference`
    ///    (`locked`);
    /// 5. each action, by the four bytes written: a `03……` entry only as a macro of mode 1 with
    ///    a count of 1…255 (`notAssignable`) whose index `II < macroCount` (`macroMissing`),
    ///    whatever the reference holds; anything else (a) in `KeyActionCatalog` or (b) exactly
    ///    the reference's value for that key (`notAssignable` otherwise);
    /// 6. the block to write is plausible too (`implausibleBlock`);
    /// 7. something changes (`nothingToChange`).
    public static func apply(_ changes: [KeymapChange], to fresh: KeymapBlock, reference: KeymapBlock,
                             macroCount: Int) throws(KeymapError) -> KeymapBlock {
        let range = 0..<KeymapBlock.entryCount
        if let outside = changes.first(where: { !range.contains($0.index) }) { throw .outOfRange(index: outside.index) }
        try requirePlausible(fresh, reference: reference)
        let moved = Set(changes.filter { $0.expected.raw != fresh[$0.index].raw }.map(\.index))
        guard moved.isEmpty else { throw .changedMeanwhile(indices: moved.sorted()) }
        var planned = fresh
        for change in changes {
            let index = change.index
            guard !fresh.isFnLayer(index), !reference.isFnLayer(index), reference[index] != .empty
            else { throw .locked(index: index) }
            try check(change.action, at: index, reference: reference[index], macroCount: macroCount)
            planned = planned.setting(index, to: change.action)
        }
        try requirePlausible(planned, reference: reference)
        guard planned != fresh else { throw .nothingToChange }
        return planned
    }

    /// The keys where `block` does not look like `reference`: empty in one and not in the other,
    /// or a `0D……` value of the reference that `block` does not hold exactly. `nil` when the
    /// reference has no Fn at all (it is not a reference).
    public static func implausibleIndices(_ block: KeymapBlock, reference: KeymapBlock) -> [Int]? {
        guard reference.hasFn else { return nil }
        return (0..<KeymapBlock.entryCount).filter { index in
            (block[index] == .empty) != (reference[index] == .empty)
                || (reference.isFnLayer(index) && block[index].raw != reference[index].raw)
        }
    }

    private static func requirePlausible(_ block: KeymapBlock, reference: KeymapBlock) throws(KeymapError) {
        guard let indices = implausibleIndices(block, reference: reference) else { throw .implausibleBlock(indices: []) }
        guard indices.isEmpty else { throw .implausibleBlock(indices: indices) }
    }

    private static func check(_ action: KeyAction, at index: Int, reference: KeyAction,
                              macroCount: Int) throws(KeymapError) {
        // Macros first: the reference may hold one the keyboard no longer has.
        if action.raw >> 24 == 0x03 {
            // By the bytes written: only mode 1 with a count of 1…255 reads back as `.macro`.
            guard case .macro(let macro, _) = KeyAction(raw: action.raw) else { throw .notAssignable(index: index) }
            guard Int(macro) < macroCount else { throw .macroMissing(index: index) }
            return
        }
        if action.raw == reference.raw || KeyActionCatalog.isAssignable(action) { return }
        throw .notAssignable(index: index)
    }
}
