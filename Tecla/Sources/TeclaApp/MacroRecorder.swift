import Foundation
import TeclaKit

/// «Grabar» in «Macros», without AppKit: the key presses and releases of the Mac's own keyboard
/// (macOS virtual key codes, by place, `HIDUsageMap`) as macro steps. Each step waits until the
/// next one (10 ms at least, the library's maximum at most), the last one 10 ms. Keys the library
/// cannot write (`MacroEvent.keyCodes`, `modifierCodes`: the ISO key beside ⇧, Right ⌘, Fn…)
/// are left out, press and release. A press is only taken if it and the release of everything
/// held fit in `capacity`; otherwise recording is full. A key pressed again while held is
/// released first (key events only: a flags change that reads as a modifier going down again is
/// ignored). Whatever is still held at the end is
/// released then, so every sequence is balanced.
struct MacroRecorder {
    enum Outcome: Equatable {
        /// A step was added.
        case recorded
        /// Nothing to add: a release of a key not recorded, or after `full`. (Auto-repeats are
        /// left out before: `NSEvent.isARepeat`.)
        case ignored
        /// A key the library cannot write was pressed and is left out.
        case leftOut
        /// The press does not fit: recording should stop.
        case full
    }

    private struct Step {
        let kind: MacroEvent.Kind
        let code: UInt8
        let down: Bool
        let time: TimeInterval
    }

    private struct Held: Equatable {
        let kind: MacroEvent.Kind
        let code: UInt8
    }

    let physical: PhysicalLayout
    /// Bytes the events may take (4 each).
    let capacity: Int
    /// Some key was left out.
    private(set) var leftOut = false
    /// A press did not fit: nothing more is taken.
    private(set) var isFull = false
    private var steps: [Step] = []
    /// In the order pressed.
    private var held: [Held] = []

    init(physical: PhysicalLayout, capacity: Int) {
        self.physical = physical
        self.capacity = capacity
    }

    /// A key down (`down`) or up from a key event, at `time` in seconds.
    mutating func key(_ keyCode: UInt16, down: Bool, at time: TimeInterval) -> Outcome {
        guard !isFull else { return .ignored }
        guard let (kind, code) = Self.code(forKeyCode: keyCode, physical: physical) else {
            guard down else { return .ignored }
            leftOut = true
            return .leftOut
        }
        let id = Held(kind: kind, code: code)
        if down {
            // Pressed again while still held: its key-up never came (AppKit may hold some back
            // while ⌘ is down). It is released first, so both presses stay and the macro balances.
            // Its room was reserved with the press.
            if let at = held.firstIndex(of: id) {
                held.remove(at: at)
                steps.append(Step(kind: kind, code: code, down: false, time: time))
            }
            guard 4 * steps.count + 4 + 4 * (held.count + 1) <= capacity else {
                isFull = true
                return .full
            }
            held.append(id)
        } else {
            guard let at = held.firstIndex(of: id) else { return .ignored }
            held.remove(at: at)
        }
        steps.append(Step(kind: kind, code: code, down: down, time: time))
        return .recorded
    }

    /// A flags-changed event: a modifier pressed or released (told by `flags`, the event's raw
    /// modifier flags), or Caps Lock (one press and release).
    mutating func flagsChanged(_ keyCode: UInt16, flags: UInt, at time: TimeInterval) -> Outcome {
        if keyCode == Self.capsLock {
            let outcome = key(keyCode, down: true, at: time)
            if outcome == .recorded { _ = key(keyCode, down: false, at: time) }
            return outcome
        }
        guard let down = Self.modifierIsDown(keyCode, flags: flags) else {
            // Fn and other flag keys: they have no step.
            return key(keyCode, down: true, at: time) == .leftOut ? .leftOut : .ignored
        }
        // A "down" for a modifier already held: without the device bits the generic flag stays
        // set while the other side is held, so this is that side's release, or nothing new.
        // Not a second press (`key` would release and press it again).
        if down, let (kind, code) = Self.code(forKeyCode: keyCode, physical: physical),
           held.contains(Held(kind: kind, code: code)) {
            return .ignored
        }
        return key(keyCode, down: down, at: time)
    }

    /// The steps, with the releases of whatever is still held at `end`.
    func events(endingAt end: TimeInterval) -> [MacroEvent] {
        let all = steps + held.reversed().map { Step(kind: $0.kind, code: $0.code, down: false, time: end) }
        return all.indices.map { index in
            let delay: UInt32
            if index + 1 < all.count {
                let ms = ((all[index + 1].time - all[index].time) * 1000).rounded()
                delay = UInt32(min(max(ms, Double(MacroEvent.minDelay)), Double(MacroEvent.maxDelay)))
            } else {
                delay = MacroEvent.minDelay
            }
            let step = all[index]
            return MacroEvent(kind: step.kind, down: step.down, code: step.code, delay: delay)
        }
    }

    // MARK: - Key codes

    private static let capsLock: UInt16 = 0x39

    /// For each modifier key code: its own bit in the device-dependent flags (IOLLEvent.h) and
    /// the other side's, and the generic flag (`NSEvent.ModifierFlags`).
    private static let modifierBits: [UInt16: (own: UInt, other: UInt, generic: UInt)] = [
        0x3B: (0x0001, 0x2000, 1 << 18),  // Control
        0x3E: (0x2000, 0x0001, 1 << 18),  // Right Control
        0x38: (0x0002, 0x0004, 1 << 17),  // Shift
        0x3C: (0x0004, 0x0002, 1 << 17),  // Right Shift
        0x3A: (0x0020, 0x0040, 1 << 19),  // Option
        0x3D: (0x0040, 0x0020, 1 << 19),  // Right Option
        0x37: (0x0008, 0x0010, 1 << 20),  // Command
        0x36: (0x0010, 0x0008, 1 << 20),  // Right Command
    ]

    /// Whether the modifier `keyCode` is down after a flags change to `flags`: by its own
    /// device bit, or, when neither side's bit is there, by the generic flag. `nil` for a key
    /// that is not one of the eight modifiers.
    static func modifierIsDown(_ keyCode: UInt16, flags: UInt) -> Bool? {
        guard let bits = modifierBits[keyCode] else { return nil }
        if flags & (bits.own | bits.other) != 0 { return flags & bits.own != 0 }
        return flags & bits.generic != 0
    }

    /// Key code → what the library writes for it, by place (`HIDUsageMap`), only among the codes
    /// it accepts.
    static func code(forKeyCode keyCode: UInt16, physical: PhysicalLayout) -> (MacroEvent.Kind, UInt8)? {
        table(physical)[keyCode]
    }

    private static let tables: [PhysicalLayout: [UInt16: (MacroEvent.Kind, UInt8)]] = Dictionary(
        uniqueKeysWithValues: PhysicalLayout.allCases.map { physical in
            var table: [UInt16: (MacroEvent.Kind, UInt8)] = [:]
            // Lowest usage first, so a key code two usages share (F13 and Print Screen) gets the one written.
            for usage in MacroEvent.keyCodes.sorted() {
                guard let keyCode = HIDUsageMap.keyCode(forUsage: usage, physical: physical),
                      table[keyCode] == nil else { continue }
                table[keyCode] = (.key, usage)
            }
            for usage in MacroEvent.modifierCodes {
                guard let keyCode = HIDUsageMap.keyCode(forUsage: usage, physical: physical) else { continue }
                table[keyCode] = (.modifier, usage)
            }
            return (physical, table)
        })

    private static func table(_ physical: PhysicalLayout) -> [UInt16: (MacroEvent.Kind, UInt8)] {
        tables[physical] ?? [:]
    }
}
