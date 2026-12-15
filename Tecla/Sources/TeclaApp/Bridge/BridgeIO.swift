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
