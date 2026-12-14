import Foundation
import Synchronization

/// An AULA F99 Pro on its USB cable that exists only in memory, to develop, demo and test the
/// window and its bridge without a keyboard. The real readers and writers
/// (`CableLightingWriter`, `CableConnection`) talk to it through `CableTransport` exactly as to
/// the real one; it never touches a device and does no I/O.
///
/// It is a model of the device, not a recording: it keeps the blocks the cable reads and writes
/// (lighting 128 bytes, palette 483, per-key colours 378, layer 0 of the keymap 504 plus the
/// 6-byte tail of the last 0x03, macro page 512) and answers each GET from them, so a save
/// followed by a reread gives what was saved. Writes are stored whole, reserved bytes included.
///
/// - `setFeature` runs `CableSafetyGate.checkShape` first, as `IOKitCableTransport` does, and
///   throws the same `CableError.blocked` for a refused frame, which changes nothing and is not
///   remembered as a request.
/// - `getFeature` answers the last SET accepted: `06`, the request's seven header bytes, the data,
///   zeros up to 520 bytes (the buffer IOKit fills). Before any SET it answers `[]`, as an empty
///   IOKit read (`CableReply` then reports `unexpectedReply`). After a write it echoes the header
///   with no data (the real code never reads there).
/// - A frame the gate allows that it does not model (none today: the gate allows exactly the
///   twelve it models) is logged in `unknownFrames` and answered with its header and zeros.
///
/// Defaults (`init()`): identity `03 00 00 00 01 58` (F99 Pro), battery 87 %, not charging; the
/// real lighting block, palette and keymap captured from the F99 Pro (docs/datos-reales), with
/// the current effect set to «Estático» (1), brightness 5, speed 3, colour slot 0 (red); every
/// per-key colour lit (blue on A W S D and the arrows as captured, white elsewhere); no macros.
public final class SimulatedCableKeyboard: CableTransport, Sendable {
    /// The F99 Pro's cable model code (0x82 reply, PCH §4.2).
    public static let modelCode = ModelCode(bytes: [0x03, 0x00, 0x00, 0x00, 0x01, 0x58])

    private struct State {
        var block = SimulatedCableKeyboard.defaultBlock
        var palette = SimulatedCableKeyboard.defaultPalette
        var perKey = SimulatedCableKeyboard.defaultPerKey
        var keymap = SimulatedCableKeyboard.defaultKeymap
        var keymapTail = [UInt8](repeating: 0, count: CableRequest.keymapTailLength)
        var macros = [UInt8](repeating: 0, count: CableRequest.macroPageLength)
        var battery = BatteryStatus(percent: 87, isCharging: false)
        /// The last frame accepted: what the next GET answers.
        var lastRequest: [UInt8]?
        var commands: [UInt8] = []
        var unknown: [[UInt8]] = []
    }

    private let state = Mutex(State())

    public init() {}

    // MARK: - CableTransport

    public func setFeature(_ bytes: [UInt8]) async throws {
        do {
            try CableSafetyGate.checkShape(bytes)
        } catch {
            throw CableError.blocked(error)
        }
        state.withLock { state in
            state.lastRequest = bytes
            state.commands.append(bytes[1])
            switch bytes[1] {
            case 0x82, 0x87, 0x84, 0x8A, 0x86, 0x83, 0x85:
                break  // reads: answered by the next GET
            case 0x04:
                state.block = Array(bytes[8 ..< 8 + CableRequest.blockLength])
            case 0x0A:
                state.palette = Array(bytes[8 ..< 8 + CableRequest.paletteLength])
            case 0x06:
                // 378 bytes and 504 bytes: always parse.
                if let colors = PerKeyColors.parse(Array(bytes[8 ..< 8 + CableRequest.perKeyLength])) { state.perKey = colors }
            case 0x03:
                if let block = KeymapBlock(Array(bytes[8 ..< 8 + CableRequest.keymapLength])) { state.keymap = block }
                state.keymapTail = Array(bytes[512 ..< 512 + CableRequest.keymapTailLength])
            case 0x05:
                state.macros = Array(bytes[8 ..< 8 + CableRequest.macroPageLength])
            default:
                state.unknown.append(bytes)
            }
        }
    }

    public func getFeature() async throws -> [UInt8] {
        state.withLock { state in
            guard let request = state.lastRequest else { return [] }
            let data: [UInt8] = switch request[1] {
            case 0x82: Self.modelCode.bytes
            case 0x87: [UInt8(clamping: state.battery.percent),
                        (state.battery.isCharging ? 0x10 : 0) | (state.battery.isFull ? 0x01 : 0)]
            case 0x84: state.block
            case 0x8A: state.palette
            case 0x86: state.perKey.bytes
            case 0x83: state.keymap.bytes + state.keymapTail
            case 0x85: state.macros
            default: []
            }
            var reply = [CableRequest.reportID] + Array(request[1 ..< 8]) + data
            reply += [UInt8](repeating: 0, count: max(0, CableRequest.frameLength - reply.count))
            return reply
        }
    }

    // MARK: - What it holds

    /// The 128-byte lighting block (0x84 / 0x04).
    public var lightingBlock: [UInt8] { state.withLock { $0.block } }
    /// The 483-byte single-colour palette (0x8A / 0x0A).
    public var palette: [UInt8] { state.withLock { $0.palette } }
    /// The current effect and levels of `lightingBlock`.
    public var lightingSettings: LightingSettings? { LightingSettings.parse(lightingBlock) }
    /// `lightingBlock` and `palette` as the app shows them.
    public var lighting: LightingSummary? {
        let (block, palette) = state.withLock { ($0.block, $0.palette) }
        return LightingSummary.parse(block, palette: palette)
    }
    /// The per-key colours of «Personalizado» (0x86 / 0x06).
    public var perKeyColors: PerKeyColors { state.withLock { $0.perKey } }
    /// Layer 0 of the keymap (0x83 / 0x03).
    public var keymap: KeymapBlock { state.withLock { $0.keymap } }
    /// The 512-byte macro page (0x85 / 0x05).
    public var macroPage: [UInt8] { state.withLock { $0.macros } }
    /// What the 0x87 reply says.
    public var battery: BatteryStatus { state.withLock { $0.battery } }
    /// The command byte of every SET accepted, in order.
    public var receivedCommands: [UInt8] { state.withLock { $0.commands } }
    /// Frames the gate allowed that this model does not understand; empty when driven by the
    /// real code.
    public var unknownFrames: [[UInt8]] { state.withLock { $0.unknown } }

    // MARK: - Defaults

    /// The real F99 Pro block (docs/datos-reales/f99pro-receptor-lighting.bin; marker at 56, so
    /// `c` = 58), on effect 1 with brightness 5, speed 3 and colour slot 0.
    static let defaultBlock: [UInt8] = {
        var block = bytes(fromHex: """
            000303020000040407000d200100010000000100020100ff0200010101000301000000000000000000000000000000000000\
            000000000000ffff09370937093709370937093709370937093709370937093709370937093709370937093709370937\
            074707470744074407440744074407440744040904040404040404045aa5
            """)
        block[9] = 0x00
        block[10] = 0x01
        block[58] = 5
        block[59] = 0x30
        return block
    }()

    /// The real F99 Pro palette by cable: 23 groups of 7 RGB slots (red, green, blue, yellow,
    /// magenta, cyan, white), 483 bytes (docs/datos-reales/f99pro-receptor-palettes.bin without
    /// the receiver's trailer).
    static let defaultPalette: [UInt8] = {
        let group: [UInt8] = [0xFF, 0x00, 0x00, 0x00, 0xFF, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0x00,
                              0xFF, 0x00, 0xFF, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]
        return Array(repeating: group, count: CableRequest.paletteLength / group.count).flatMap { $0 }
    }()

    /// Blue on A W S D (9, 14, 15, 21) and the arrows (83, 88, 89, 95), as captured
    /// (docs/datos-reales/f99pro-receptor-perkey.bin); white on every other index, so the drawing
    /// of «Personalizado» is lit.
    static let defaultPerKey: PerKeyColors = {
        let blue: Set<Int> = [9, 14, 15, 21, 83, 88, 89, 95]
        return (0..<PerKeyColors.count).reduce(PerKeyColors.black) { colors, index in
            colors.with(index: index, color: blue.contains(index) ? KeyColor(r: 0, g: 0, b: 0xFF)
                                                                  : KeyColor(r: 0xFF, g: 0xFF, b: 0xFF))
        }
    }()

    /// The real F99 Pro layer 0 (docs/datos-reales/f99pro-receptor-keymap0.bin): 126 big-endian
    /// entries, Fn at entry 59.
    static let defaultKeymap: KeymapBlock = KeymapBlock(bytes(fromHex: """
        00000029000000350000002b000000390002000000010000000000000000001e00000014000000040000001d00080000\
        0000003a0000001f0000001a000000160000001b000400000000003b0000002000000008000000070000000600000000\
        0000003c00000021000000150000000900000019000000000000003d00000022000000170000000a000000050000002c\
        0000003e000000230000001c0000000b00000011000000000000003f00000024000000180000000d0000001000000000\
        00000040000000250000000c0000000e00000036004000000000004100000026000000120000000f000000370d000000\
        000000420000002700000013000000330000003800000000000000430000002d0000002f000000340000008700000000\
        000000440000002e00000030000000310000006400100000000000450000002a00000031000000280020000000000050\
        0000004c0000004a0000004b0000004e000000520000005100000047000000530000005f0000005c000000590000004f\
        0200019200000054000000600000005d0000005a000000620000000000000055000000610000005e0000005b00000063\
        0700001d0000005600000057000000000000005800000000000000000000000000000000000000000000000000000000\
        000000000000000000000000000000000000000000000000
        """)) ?? KeymapBlock([UInt8](repeating: 0, count: KeymapBlock.byteCount))!

    private static func bytes(fromHex hex: String) -> [UInt8] {
        let digits = Array(hex.filter(\.isHexDigit))
        return stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
    }
}
