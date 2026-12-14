import Foundation
@testable import TeclaKit

/// Builds a 20-byte frame: head bytes padded with zeros to 19, then the checksum byte.
func frame(_ head: [UInt8], sum: UInt8) -> [UInt8] {
    var bytes = head
    bytes += Array(repeating: 0, count: 19 - head.count)
    bytes.append(sum)
    return bytes
}

/// A backup's folder as the texts write it (`ErrorText.displayPath`): `written` on the Mac and
/// Linux; on Windows the whole path with backslashes, as that system writes it.
func shownPath(_ written: String, of url: URL) -> String {
    #if os(Windows)
    ErrorText.displayPath(url)
    #else
    written
    #endif
}
