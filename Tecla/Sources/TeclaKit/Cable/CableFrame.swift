import Foundation

/// The keyboard's own cable link (258A:010C, page 0xFF00): one feature report, ID 0x06, 520 bytes
/// with the ID: `[06][cmd][sub][0][total][index][lenLo][lenHi][data 512]` (PCH §3.1). The only
/// requests Tecla can build are these twelve; `CableSafetyGate` checks every one again, byte by byte.
public enum CableRequest: Equatable, Sendable {
    /// `82 01 00 01 00 06 00`: model code (PCH §4.1).
    case identity
    /// `87 00 00 01 00 02 00`: battery level and flags (PCH §10).
    case battery
    /// `84 00 00 01 00 80 00`: the 128-byte lighting block (PCH §5.1).
    case readLighting
    /// `8A 00 00 01 00 E3 01`: the 483-byte single-colour palette (PCH §7.9.2).
    case readPalette
    /// `04 00 00 01 00 80 00` + the 128-byte block (PCH §6.4).
    case writeLighting([UInt8])
    /// `0A 00 00 00 00 00 02` + the 483-byte palette, `5A A5` at 514–515 (PCH §7.9.3).
    case writePalette([UInt8])
    /// `86 00 00 01 00 7A 01`: the 378 per-key colour bytes (PCH §8.1, CPT §1.1).
    case readPerKey
    /// `83 00 00 01 00 F8 01`: the 504-byte keymap of layer 0 (CPT §2.4, PTM §A.1): which key
    /// each colour index lights, and the block a keymap save starts from.
    case readKeymap
    /// `06 00 00 01 00 7A 01` + the 378 per-key bytes, zeros after (PCH §8.2, CPT §1.4). The
    /// command byte is 0x06, like the report ID.
    case writePerKey([UInt8])
    /// `03 00 00 01 00 F8 01` + the 504-byte block of layer 0, then `tail` (6 bytes, frame
    /// 512–517: what the same save's 0x83 reply carried there, or zeros) and `5A A5` at 518–519
    /// (PTM §C.1–C.2, §H.1). Base layer only.
    case writeKeymap(block: [UInt8], tail: [UInt8])
    /// `85 00 00 01 00 00 02`: the 512-byte macro page (PTM §D.1).
    case readMacros
    /// `05 00 00 01 00 00 00` + the 512-byte page, which fills the frame: the HUB's length field
    /// is 0 (`512 & 0xFF`), and there is no `5A A5` (PTM §D.9, §H.2).
    case writeMacros([UInt8])

    public static let reportID: UInt8 = 0x06
    /// Bytes of a frame, the report ID included.
    public static let frameLength = 520
    public static let blockLength = 128
    /// A palette read by cable. The receiver's palettes block (490) carries a trailer and is never written.
    public static let paletteLength = 483
    public static let perKeyLength = PerKeyColors.byteCount
    public static let keymapLength = KeyIndexMap.byteCount
    /// Frame bytes 512–517 of a keymap write.
    public static let keymapTailLength = 6
    public static let macroPageLength = MacroPage.byteCount

    public var command: UInt8 {
        switch self {
        case .identity: 0x82
        case .battery: 0x87
        case .readLighting: 0x84
        case .readPalette: 0x8A
        case .writeLighting: 0x04
        case .writePalette: 0x0A
        case .readPerKey: 0x86
        case .readKeymap: 0x83
        case .writePerKey: 0x06
        case .writeKeymap: 0x03
        case .readMacros: 0x85
        case .writeMacros: 0x05
        }
    }

    /// The seven bytes after the report ID.
    var header: [UInt8] {
        switch self {
        case .identity: [0x82, 0x01, 0x00, 0x01, 0x00, 0x06, 0x00]
        case .battery: [0x87, 0x00, 0x00, 0x01, 0x00, 0x02, 0x00]
        case .readLighting: [0x84, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00]
        case .readPalette: [0x8A, 0x00, 0x00, 0x01, 0x00, 0xE3, 0x01]
        case .writeLighting: [0x04, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00]
        case .writePalette: [0x0A, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02]
        case .readPerKey: [0x86, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01]
        case .readKeymap: [0x83, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01]
        case .writePerKey: [0x06, 0x00, 0x00, 0x01, 0x00, 0x7A, 0x01]
        case .writeKeymap: [0x03, 0x00, 0x00, 0x01, 0x00, 0xF8, 0x01]
        case .readMacros: [0x85, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02]
        case .writeMacros: [0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00]
        }
    }

    /// Whether a write carries exactly 128 (block), 483 (palette), 378 (per-key), 504 + 6
    /// (keymap and tail) or 512 (macro page) bytes. Reads always do.
    public var hasValidPayload: Bool {
        switch self {
        case .writeLighting(let block): block.count == Self.blockLength
        case .writePalette(let palette): palette.count == Self.paletteLength
        case .writePerKey(let colors): colors.count == Self.perKeyLength
        case .writeKeymap(let block, let tail): block.count == Self.keymapLength && tail.count == Self.keymapTailLength
        case .writeMacros(let page): page.count == Self.macroPageLength
        default: true
        }
    }

    /// The whole frame, exactly 520 bytes, ID first. A write whose payload has the wrong length
    /// gives 520 zeros instead: no report ID, so `CableSafetyGate` and the transport refuse it.
    public var bytes: [UInt8] {
        var frame = [UInt8](repeating: 0, count: Self.frameLength)
        guard hasValidPayload else { return frame }
        frame[0] = Self.reportID
        frame.replaceSubrange(1..<8, with: header)
        switch self {
        case .writeLighting(let block):
            frame.replaceSubrange(8..<8 + Self.blockLength, with: block)
        case .writePalette(let palette):
            frame.replaceSubrange(8..<8 + Self.paletteLength, with: palette)
            frame[514] = 0x5A
            frame[515] = 0xA5
        case .writePerKey(let colors):
            frame.replaceSubrange(8..<8 + Self.perKeyLength, with: colors)
        case .writeKeymap(let block, let tail):
            frame.replaceSubrange(8..<512, with: block)
            frame.replaceSubrange(512..<518, with: tail)
            frame[518] = 0x5A
            frame[519] = 0xA5
        case .writeMacros(let page):
            frame.replaceSubrange(8..<520, with: page)
        default:
            break
        }
        return frame
    }
}

/// Failures talking to the keyboard by cable. None of them is retried.
public enum CableError: Error, Equatable, Sendable {
    /// No identity read by cable on this connection yet.
    case notIdentified
    /// The model identified by cable does not share the F99 Pro's effect list.
    case modelNotSupported
    /// An effect number outside the F99 Pro list.
    case effectNotAllowed(Int)
    /// Brightness outside 0…9 or speed outside 0…4.
    case settingsOutOfRange
    /// The block read is not 128 bytes with the `FF FF`/`FF F0` marker and a sensible mode.
    case badBlock
    /// The palette read is not 483 bytes, or is all 0x00 or all 0xFF.
    case badPalette
    /// A save gave up waiting for the user to stop typing before anything was written.
    case notSavedWhileTyping
    /// Something failed after the first write, or the reread differs from what was written
    /// (`mismatch`). Nothing more was sent; `backup` holds what the keyboard had before.
    case writeNotConfirmed(backup: URL, mismatch: Bool)
    /// A SET or GET did not finish within 3 s.
    case noResponse
    /// The GET did not start with `06 <cmd>`, was too short, or its data made no sense.
    case unexpectedReply(command: UInt8)
    /// A key stayed held, or typing went on, for the whole wait before a send.
    case userTyping
    /// The cable went away (the transport is closed).
    case disconnected
    /// Any other IOKit failure.
    case transport(code: Int32)
    case blocked(CableSafetyError)
}

public enum CableReply {
    /// The `length` data bytes of a GET reply to `request`: checks `06 <cmd>` and that the reply
    /// holds `8 + length` bytes (longer is fine, PCH §3.8), then returns `reply[8 ..< 8+length]`.
    public static func data(_ reply: [UInt8], for request: CableRequest, length: Int) throws(CableError) -> [UInt8] {
        guard length >= 0, reply.count >= 8 + length, reply[0] == CableRequest.reportID, reply[1] == request.command
        else { throw .unexpectedReply(command: request.command) }
        return Array(reply[8 ..< 8 + length])
    }
}

extension Identity {
    /// Data of the cable identity reply: the 6-byte model code (PCH §4.2). The request asks for
    /// 6 bytes, so there is no firmware version (PCH §4.4).
    public static func fromCable(_ data: [UInt8]) -> Identity? {
        guard data.count >= 6 else { return nil }
        return Identity(code: ModelCode(bytes: Array(data.prefix(6))), firmware: [])
    }
}

extension BatteryStatus {
    /// Data of the cable battery reply, `[level, flags]`: charging is `0x10`, full is `0x01`
    /// (PCH §10). A level above 100 is not one.
    public static func fromCable(_ data: [UInt8]) -> BatteryStatus? {
        guard data.count >= 2, data[0] <= 100 else { return nil }
        return BatteryStatus(percent: Int(data[0]), isCharging: data[1] & 0x10 != 0, isFull: data[1] & 0x01 != 0)
    }
}
