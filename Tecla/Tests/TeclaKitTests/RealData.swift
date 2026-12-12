import Foundation

/// A file of `docs/datos-reales/`, read from the repository at test time (empty if missing, so
/// every test using it fails visibly).
func realData(_ name: String) -> [UInt8] {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    let url = root.appendingPathComponent("docs/datos-reales/\(name)")
    return (try? Data(contentsOf: url)).map { Array($0) } ?? []
}

/// The F99 Pro's layer-0 keymap read by the receiver: 126 big-endian 32-bit values (504 bytes).
let realF99ProKeymap = realData("f99pro-receptor-keymap0.bin")

/// The same keyboard's per-key colours: planes R[126] G[126] B[126] (378 bytes). Blue on
/// A W S D (9, 14, 15, 21) and the arrows (83, 88, 89, 95), black elsewhere.
let realF99ProPerKey = realData("f99pro-receptor-perkey.bin")
