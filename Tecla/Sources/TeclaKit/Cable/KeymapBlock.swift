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
/// was decided (the draft's read); `nil` does not check it.
public struct KeymapChange: Equatable, Sendable {
    public let index: Int
    public let action: KeyAction
    public let expected: KeyAction?

    public init(index: Int, action: KeyAction, expected: KeyAction?) {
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
    /// Fn (now or in the reference) or empty in the reference: never changed.
    case locked(index: Int)
    /// Not one of the 126 entries.
    case outOfRange(index: Int)
    /// The keyboard's map no longer has, at these keys, what the change was decided on.
    case changedMeanwhile(indices: [Int])
    /// The key would point at a macro the page read in the same save does not have.
    case macroMissing(index: Int)
    /// The keyboard already holds every change.
    case nothingToChange
}

/// The block to write, worked out from the block just read (`fresh`): pure, so every rule can be
/// tested without a keyboard (Global Constraints of plan 2; PTM §B, §F).
public enum KeymapPlan {
    /// `fresh` with each change applied (a later change of the same key wins), or why not:
    ///
    /// 1. every index is one of the 126 (`outOfRange`);
    /// 2. every key with an `expected` still does that in `fresh` (`changedMeanwhile`, listing
    ///    them all, ascending), so a draft made on an older read never overwrites blindly;
    /// 3. no key is Fn in `fresh` or in `reference`, or empty in `reference` (`locked`);
    /// 4. each action is (a) in `KeyActionCatalog`, (b) a macro `03 01 NN II` with `NN` 1…255
    ///    and `II < macroCount` (else `macroMissing`), or (c) exactly the reference's value for
    ///    that key (`notAssignable` otherwise), compared by the four bytes written;
    /// 5. something changes (`nothingToChange`).
    public static func apply(_ changes: [KeymapChange], to fresh: KeymapBlock, reference: KeymapBlock,
                             macroCount: Int) throws(KeymapError) -> KeymapBlock {
        let range = 0..<KeymapBlock.entryCount
        if let outside = changes.first(where: { !range.contains($0.index) }) { throw .outOfRange(index: outside.index) }
        let moved = Set(changes.filter { change in
            change.expected.map { $0.raw != fresh[change.index].raw } ?? false
        }.map(\.index))
        guard moved.isEmpty else { throw .changedMeanwhile(indices: moved.sorted()) }
        var planned = fresh
        for change in changes {
            let index = change.index
            let original = reference[index]
            guard fresh[index] != .fn, original != .fn, original != .empty else { throw .locked(index: index) }
            try check(change.action, at: index, reference: original, macroCount: macroCount)
            planned = planned.setting(index, to: change.action)
        }
        guard planned != fresh else { throw .nothingToChange }
        return planned
    }

    private static func check(_ action: KeyAction, at index: Int, reference: KeyAction,
                              macroCount: Int) throws(KeymapError) {
        if action.raw == reference.raw || KeyActionCatalog.isAssignable(action) { return }
        // By the bytes written: only mode 1 with a count of 1…255 reads back as `.macro`.
        if case .macro(let macro, _) = KeyAction(raw: action.raw) {
            guard Int(macro) < macroCount else { throw .macroMissing(index: index) }
            return
        }
        throw .notAssignable(index: index)
    }
}
