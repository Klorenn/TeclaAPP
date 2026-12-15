import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif os(Windows)
import ucrt
#endif

/// One line from the window, as the reader cut it.
enum BridgeInput: Equatable, Sendable {
    /// A whole line, without its `\n` (nor a `\r` before it).
    case line(String)
    /// A line longer than `LineSplitter.maxLine`: dropped unread, but for its first bytes, where
    /// its `id` may still be found.
    case tooLong(prefix: String)
}

/// Lines in, lines out (desktop/PUENTE.md): standard input and output in the core
/// (`StdioBridgeIO`), memory in the tests. `write` takes one JSON object, without the `\n`.
@MainActor
protocol BridgeIO: AnyObject {
    /// Every line, in arrival order; finishes at the end of the input.
    var lines: AsyncStream<BridgeInput> { get }
    func write(_ line: String)
}

// MARK: - Cutting lines

/// Cuts bytes into lines at `\n`. A line over `maxLine` bytes is not kept: only its first
/// `prefixLength` bytes, and the rest is skipped up to its `\n`.
struct LineSplitter {
    static let maxLine = 1 << 20
    static let prefixLength = 4096

    private var buffer: [UInt8] = []
    private var discarding = false

    mutating func feed(_ bytes: some Sequence<UInt8>) -> [BridgeInput] {
        var out: [BridgeInput] = []
        for byte in bytes {
            if byte == 0x0A {
                if discarding {
                    out.append(.tooLong(prefix: Self.text(buffer)))
                } else {
                    out.append(.line(Self.text(buffer)))
                }
                buffer.removeAll(keepingCapacity: true)
                discarding = false
            } else if discarding {
                continue
            } else {
                buffer.append(byte)
                if buffer.count > Self.maxLine {
                    buffer = Array(buffer.prefix(Self.prefixLength))
                    discarding = true
                }
            }
        }
        return out
    }

    /// The end of the input: a last line without `\n` still counts.
    mutating func finish() -> [BridgeInput] {
        defer {
            buffer = []
            discarding = false
        }
        if discarding { return [.tooLong(prefix: Self.text(buffer))] }
        return buffer.isEmpty ? [] : [.line(Self.text(buffer))]
    }

    private static func text(_ bytes: [UInt8]) -> String {
        var bytes = bytes[...]
        if bytes.last == 0x0D { bytes = bytes.dropLast() }
        return String(decoding: bytes, as: UTF8.self)
    }
}

// MARK: - Standard input and output

/// The core's real input and output. Only protocol lines ever reach the standard output: at
/// start its descriptor is duplicated for the protocol and descriptor 1 is pointed at the
/// standard error, so a stray `print` anywhere in the process goes to the log. Both are in
/// binary mode on Windows (no `\r\n`). The input is read on a thread of its own.
@MainActor
final class StdioBridgeIO: BridgeIO {
    let lines: AsyncStream<BridgeInput>
    private let output: FileHandle

    init() {
        #if os(Windows)
        _ = _setmode(0, 0x8000)  // _O_BINARY
        _ = _setmode(1, 0x8000)
        _ = _setmode(2, 0x8000)
        let protocolFD = _dup(1)
        _ = _dup2(2, 1)
        #else
        signal(SIGPIPE, SIG_IGN)  // a closed window is seen as the end of the input, not a crash
        let protocolFD = dup(1)
        _ = dup2(2, 1)
        #endif
        output = FileHandle(fileDescriptor: protocolFD >= 0 ? protocolFD : 1, closeOnDealloc: false)
        let (stream, sink) = AsyncStream.makeStream(of: BridgeInput.self)
        lines = stream
        let reader = Thread {
            var splitter = LineSplitter()
            let input = FileHandle.standardInput
            while true {
                let data = input.availableData
                if data.isEmpty { break }
                for line in splitter.feed(data) { sink.yield(line) }
            }
            for line in splitter.finish() { sink.yield(line) }
            sink.finish()
        }
        reader.name = "tecla-stdin"
        reader.start()
    }

    /// One line, `\n`, written at once (a `FileHandle` does not buffer). A window that went away
    /// is not an error here: the end of the input follows.
    func write(_ line: String) {
        try? output.write(contentsOf: Data((line + "\n").utf8))
    }
}

/// The log: standard error, never the protocol.
enum BridgeLog {
    static func write(_ text: String) {
        try? FileHandle.standardError.write(contentsOf: Data("tecla-core: \(text)\n".utf8))
    }
}

// MARK: - JSON

/// A JSON value: what the window sends is parsed into it (`parse`), what the core sends is
/// built from it (`encoded`). Integers and fractions are kept apart, so `1.5` is never an id.
enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    subscript(key: String) -> JSONValue? {
        if case .object(let fields) = self { fields[key] } else { nil }
    }

    var intValue: Int? { if case .int(let value) = self { value } else { nil } }
    var stringValue: String? { if case .string(let value) = self { value } else { nil } }
    var boolValue: Bool? { if case .bool(let value) = self { value } else { nil } }
    var arrayValue: [JSONValue]? { if case .array(let value) = self { value } else { nil } }
    var objectValue: [String: JSONValue]? { if case .object(let value) = self { value } else { nil } }

    /// One line: keys sorted, no spaces, UTF-8 as is (only `"`, `\` and control characters are
    /// escaped, so no line break can get into it).
    var encoded: String {
        var out = ""
        encode(into: &out)
        return out
    }

    private func encode(into out: inout String) {
        switch self {
        case .null: out += "null"
        case .bool(let value): out += value ? "true" : "false"
        case .int(let value): out += String(value)
        case .double(let value):
            if !value.isFinite {
                out += "null"
            } else if value == value.rounded(), abs(value) < 1e15 {
                out += String(Int(value))
            } else {
                out += "\(value)"
            }
        case .string(let value): Self.encode(value, into: &out)
        case .array(let values):
            out += "["
            for (n, value) in values.enumerated() {
                if n > 0 { out += "," }
                value.encode(into: &out)
            }
            out += "]"
        case .object(let fields):
            out += "{"
            for (n, key) in fields.keys.sorted().enumerated() {
                if n > 0 { out += "," }
                Self.encode(key, into: &out)
                out += ":"
                fields[key]!.encode(into: &out)
            }
            out += "}"
        }
    }

    private static func encode(_ text: String, into out: inout String) {
        out += "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{2028}": out += "\\u2028"
            case "\u{2029}": out += "\\u2029"
            default:
                if scalar.value < 0x20 {
                    let hex = String(scalar.value, radix: 16)
                    out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }

    /// Strict JSON (RFC 8259), one value with only whitespace around it; `nil` otherwise. Nesting
    /// deeper than 64 is refused.
    static func parse(_ text: String) -> JSONValue? {
        var parser = JSONParser(bytes: Array(text.utf8))
        guard let value = parser.value(depth: 0) else { return nil }
        parser.skipSpace()
        return parser.atEnd ? value : nil
    }
}

private struct JSONParser {
    let bytes: [UInt8]
    var at = 0

    var atEnd: Bool { at == bytes.count }

    mutating func skipSpace() {
        while at < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[at]) { at += 1 }
    }

    mutating func value(depth: Int) -> JSONValue? {
        guard depth < 64 else { return nil }
        skipSpace()
        guard at < bytes.count else { return nil }
        switch bytes[at] {
        case UInt8(ascii: "{"): return object(depth: depth)
        case UInt8(ascii: "["): return array(depth: depth)
        case UInt8(ascii: "\""): return string().map(JSONValue.string)
        case UInt8(ascii: "t"): return literal("true", .bool(true))
        case UInt8(ascii: "f"): return literal("false", .bool(false))
        case UInt8(ascii: "n"): return literal("null", .null)
        default: return number()
        }
    }

    private mutating func literal(_ word: String, _ value: JSONValue) -> JSONValue? {
        let word = Array(word.utf8)
        guard bytes.count - at >= word.count, Array(bytes[at ..< at + word.count]) == word else { return nil }
        at += word.count
        return value
    }

    private mutating func object(depth: Int) -> JSONValue? {
        at += 1
        var fields: [String: JSONValue] = [:]
        skipSpace()
        if at < bytes.count, bytes[at] == UInt8(ascii: "}") {
            at += 1
            return .object(fields)
        }
        while true {
            skipSpace()
            guard at < bytes.count, bytes[at] == UInt8(ascii: "\""), let key = string() else { return nil }
            skipSpace()
            guard at < bytes.count, bytes[at] == UInt8(ascii: ":") else { return nil }
            at += 1
            guard let value = value(depth: depth + 1) else { return nil }
            fields[key] = value
            skipSpace()
            guard at < bytes.count else { return nil }
            if bytes[at] == UInt8(ascii: ",") { at += 1; continue }
            guard bytes[at] == UInt8(ascii: "}") else { return nil }
            at += 1
            return .object(fields)
        }
    }

    private mutating func array(depth: Int) -> JSONValue? {
        at += 1
        var values: [JSONValue] = []
        skipSpace()
        if at < bytes.count, bytes[at] == UInt8(ascii: "]") {
            at += 1
            return .array(values)
        }
        while true {
            guard let value = value(depth: depth + 1) else { return nil }
            values.append(value)
            skipSpace()
            guard at < bytes.count else { return nil }
            if bytes[at] == UInt8(ascii: ",") { at += 1; continue }
            guard bytes[at] == UInt8(ascii: "]") else { return nil }
            at += 1
            return .array(values)
        }
    }

    private mutating func string() -> String? {
        at += 1
        var scalars = String.UnicodeScalarView()
        var raw: [UInt8] = []
        func flush() -> Bool {
            guard !raw.isEmpty else { return true }
            guard let text = String(validating: raw, as: UTF8.self) else { return false }
            scalars.append(contentsOf: text.unicodeScalars)
            raw.removeAll()
            return true
        }
        while at < bytes.count {
            let byte = bytes[at]
            at += 1
            switch byte {
            case UInt8(ascii: "\""):
                guard flush() else { return nil }
                return String(scalars)
            case UInt8(ascii: "\\"):
                guard flush(), at < bytes.count else { return nil }
                let escape = bytes[at]
                at += 1
                switch escape {
                case UInt8(ascii: "\""): scalars.append("\"")
                case UInt8(ascii: "\\"): scalars.append("\\")
                case UInt8(ascii: "/"): scalars.append("/")
                case UInt8(ascii: "b"): scalars.append("\u{08}")
                case UInt8(ascii: "f"): scalars.append("\u{0C}")
                case UInt8(ascii: "n"): scalars.append("\n")
                case UInt8(ascii: "r"): scalars.append("\r")
                case UInt8(ascii: "t"): scalars.append("\t")
                case UInt8(ascii: "u"):
                    guard var unit = hex4() else { return nil }
                    if (0xD800 ..< 0xDC00).contains(unit) {
                        guard at + 1 < bytes.count, bytes[at] == UInt8(ascii: "\\"), bytes[at + 1] == UInt8(ascii: "u")
                        else { return nil }
                        at += 2
                        guard let low = hex4(), (0xDC00 ..< 0xE000).contains(low) else { return nil }
                        unit = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
                    }
                    guard let scalar = Unicode.Scalar(unit) else { return nil }
                    scalars.append(scalar)
                default:
                    return nil
                }
            default:
                guard byte >= 0x20 else { return nil }
                raw.append(byte)
            }
        }
        return nil
    }

    private mutating func hex4() -> UInt32? {
        guard bytes.count - at >= 4,
              let value = UInt32(String(decoding: bytes[at ..< at + 4], as: UTF8.self), radix: 16) else { return nil }
        at += 4
        return value
    }

    private mutating func number() -> JSONValue? {
        let start = at
        if at < bytes.count, bytes[at] == UInt8(ascii: "-") { at += 1 }
        func digits() -> Int {
            let from = at
            while at < bytes.count, (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(bytes[at]) { at += 1 }
            return at - from
        }
        let intStart = at
        let intDigits = digits()
        guard intDigits > 0, !(intDigits > 1 && bytes[intStart] == UInt8(ascii: "0")) else { return nil }
        var integral = true
        if at < bytes.count, bytes[at] == UInt8(ascii: ".") {
            at += 1
            integral = false
            guard digits() > 0 else { return nil }
        }
        if at < bytes.count, bytes[at] == UInt8(ascii: "e") || bytes[at] == UInt8(ascii: "E") {
            at += 1
            integral = false
            if at < bytes.count, bytes[at] == UInt8(ascii: "+") || bytes[at] == UInt8(ascii: "-") { at += 1 }
            guard digits() > 0 else { return nil }
        }
        let text = String(decoding: bytes[start ..< at], as: UTF8.self)
        if integral, let value = Int(text) { return .int(value) }
        return Double(text).map(JSONValue.double)
    }
}
