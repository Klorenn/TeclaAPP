public struct BladeKey: Equatable, Sendable {
    public let id: Int
    public let label: String
    public let x: Double
    public let row: Int
    public let width: Double
    /// The editable cell first, then the other lights covered by the same cap.
    public let cells: [Int]
}

/// Approximate 15" geometry. The 2021 cell assignments still need testing on 2020 hardware.
public enum BladeLayout {
    public static let columns = 15.0
    public static let rows = 6

    public static func physical(forLayoutID id: Int) -> PhysicalLayout { id == 1 ? .ansi : .iso }

    public static func keys(physical: PhysicalLayout) -> [BladeKey] {
        let iso = physical == .iso
        var result: [BladeKey] = []
        var row = 0
        var x = 0.0
        func cap(_ label: String, _ column: Int, _ width: Double = 1, extra: [Int] = []) {
            let cells = ([column] + extra).map { row * BladeLighting.columns + $0 }
            result.append(BladeKey(id: result.count, label: label, x: x, row: row, width: width, cells: cells))
            x += width
        }
        func run(_ labels: [String], from column: Int) {
            for (offset, label) in labels.enumerated() {
                cap(label, column + offset)
            }
        }
        func next() {
            row += 1
            x = 0
        }

        run(["Esc", "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12", "Ins", "Del"], from: 1)
        next()
        run(["`", "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "="], from: 1)
        cap("Bksp", 15, 2)
        next()
        cap("Tab", 1, 1.5)
        run(["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "[", "]"], from: 2)
        cap(iso ? "Enter" : "\\", iso ? 14 : 15, 1.5)
        next()
        cap("Caps", 1, 1.75)
        run(["A", "S", "D", "F", "G", "H", "J", "K", "L", ";", "'"], from: 2)
        if iso { cap("#", 13, 1.25) } else { cap("Enter", 15, 2.25) }
        next()
        cap("Shift", 1, iso ? 1.25 : 2.25)
        if iso { cap("\\", 2) }
        run(["Z", "X", "C", "V", "B", "N", "M", ",", ".", "/"], from: 3)
        cap("Shift", 15, 2.75)
        next()
        run(["Ctrl", "Fn", "Win"], from: 1)
        cap("Alt", 5)
        cap("Space", 7, 4, extra: [6, 8])
        cap(iso ? "Alt Gr" : "Alt", 9)
        run(["Fn", "Ctrl", "←", "↑", "→", "↓"], from: 10)
        return result
    }
}
