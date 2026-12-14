/// A value `TextFormat` (and, off Apple's systems, `tr`) can put in a text.
public protocol TextArgument: Sendable {
    var textFormatValue: TextFormat.Value { get }
}

extension String: TextArgument {
    public var textFormatValue: TextFormat.Value { .text(self) }
}

extension Int: TextArgument {
    public var textFormatValue: TextFormat.Value { .integer(Int64(self)) }
}

extension Int32: TextArgument {
    public var textFormatValue: TextFormat.Value { .integer(Int64(self)) }
}

extension UInt8: TextArgument {
    public var textFormatValue: TextFormat.Value { .integer(Int64(self)) }
}

extension UInt16: TextArgument {
    public var textFormatValue: TextFormat.Value { .integer(Int64(self)) }
}

extension Double: TextArgument {
    public var textFormatValue: TextFormat.Value { .real(self) }
}

/// The part of `String(format:)` Tecla's texts use, in plain Swift, so it works where Foundation
/// cannot pass a Swift `String` for `%@` (Linux, Windows): `%@`, `%d`, `%ld`, `%lld`, `%u`,
/// `%x`/`%X` with a `0` or `-` flag and a width (`%02X`), positional `%1$@`/`%2$ld`, and `%%`.
/// Integers are read at the width the length modifier says (none: 32 bits; `l`, `ll`: 64), as
/// `String(format:)` does. Anything else is copied as it is and takes no argument; a missing
/// argument writes nothing.
public enum TextFormat {
    public enum Value: Sendable {
        case text(String)
        case integer(Int64)
        case real(Double)
    }

    public static func format(_ format: String, _ arguments: [any TextArgument]) -> String {
        var result = ""
        var scalars = Array(format.unicodeScalars)[...]
        var next = 0
        while let scalar = scalars.popFirst() {
            guard scalar == "%" else {
                result.unicodeScalars.append(scalar)
                continue
            }
            let start = scalars
            guard let spec = Specifier(parsing: &scalars) else {
                // Not one Tecla uses: the `%` and what follows stay as written.
                result.unicodeScalars.append(scalar)
                scalars = start
                continue
            }
            if spec.conversion == "%" {
                result.append("%")
                continue
            }
            let index: Int
            if let position = spec.position {
                index = position - 1
            } else {
                index = next
                next += 1
            }
            guard arguments.indices.contains(index) else { continue }
            result += spec.render(arguments[index].textFormatValue)
        }
        return result
    }

    /// `%` [position `$`] [flags `0` `-`] [width] [length `h` `hh` `l` `ll`] conversion.
    private struct Specifier {
        var position: Int?
        var zeroPadded = false
        var leftAligned = false
        var width = 0
        var wide = false
        var conversion: Unicode.Scalar

        init?(parsing scalars: inout ArraySlice<Unicode.Scalar>) {
            func number() -> Int? {
                var digits = ""
                while let first = scalars.first, ("0"..."9").contains(first) {
                    digits.unicodeScalars.append(first)
                    scalars.removeFirst()
                }
                return Int(digits)
            }
            let beforePosition = scalars
            if let first = scalars.first, ("1"..."9").contains(first), let value = number(), scalars.first == "$" {
                scalars.removeFirst()
                position = value
            } else {
                scalars = beforePosition
            }
            while let flag = scalars.first, flag == "0" || flag == "-" {
                if flag == "0" { zeroPadded = true } else { leftAligned = true }
                scalars.removeFirst()
            }
            width = number() ?? 0
            while let length = scalars.first, length == "l" || length == "h" {
                if length == "l" { wide = true }
                scalars.removeFirst()
            }
            guard let conversion = scalars.popFirst(), "@diuxX%".unicodeScalars.contains(conversion)
            else { return nil }
            self.conversion = conversion
        }

        func render(_ value: Value) -> String {
            let body: String
            var numeric = false
            switch (conversion, value) {
            case (_, .text(let text)):
                body = text
            case ("@", .integer(let integer)):
                body = String(integer)
            case ("@", .real(let real)):
                body = String(real)
            case (_, .integer(let integer)):
                body = digits(integer)
                numeric = true
            case (_, .real(let real)):
                body = digits(Int64(real))
                numeric = true
            }
            return padded(body, numeric: numeric)
        }

        private func digits(_ integer: Int64) -> String {
            switch conversion {
            case "x", "X":
                let bits = wide ? UInt64(bitPattern: integer) : UInt64(UInt32(truncatingIfNeeded: integer))
                return String(bits, radix: 16, uppercase: conversion == "X")
            case "u":
                return wide ? String(UInt64(bitPattern: integer)) : String(UInt32(truncatingIfNeeded: integer))
            default:
                return wide ? String(integer) : String(Int32(truncatingIfNeeded: integer))
            }
        }

        private func padded(_ body: String, numeric: Bool) -> String {
            let missing = width - body.count
            guard missing > 0 else { return body }
            if leftAligned { return body + String(repeating: " ", count: missing) }
            guard zeroPadded && numeric else { return String(repeating: " ", count: missing) + body }
            if body.hasPrefix("-") { return "-" + String(repeating: "0", count: missing) + body.dropFirst() }
            return String(repeating: "0", count: missing) + body
        }
    }
}
