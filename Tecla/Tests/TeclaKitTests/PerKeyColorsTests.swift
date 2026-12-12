import Testing
@testable import TeclaKit

private let blue = KeyColor(r: 0, g: 0, b: 255)
private let wasdAndArrows: Set<Int> = [9, 14, 15, 21, 83, 88, 89, 95]

/// The real vector: A W S D and the four arrows in blue, every other index black.
@Test func perKeyRealVector() throws {
    #expect(realF99ProPerKey.count == 378)
    let colors = try #require(PerKeyColors.parse(realF99ProPerKey))
    #expect(colors.colors.count == 126)
    for index in 0..<126 {
        #expect(colors[index] == (wasdAndArrows.contains(index) ? blue : .black), "índice \(index)")
    }
    #expect(Set(colors.litIndices) == wasdAndArrows)
    #expect(colors.bytes == realF99ProPerKey)
}

/// Planes, not triplets: R of index i is byte i, G is byte 126 + i, B is byte 252 + i.
@Test func perKeyPlanes() throws {
    var bytes = [UInt8](repeating: 0, count: 378)
    bytes[5] = 0x11
    bytes[126 + 5] = 0x22
    bytes[252 + 5] = 0x33
    bytes[125] = 0xA0
    bytes[251] = 0xB0
    bytes[377] = 0xC0
    let colors = try #require(PerKeyColors.parse(bytes))
    #expect(colors[5] == KeyColor(r: 0x11, g: 0x22, b: 0x33))
    #expect(colors[125] == KeyColor(r: 0xA0, g: 0xB0, b: 0xC0))
    #expect(colors[0] == .black)
    #expect(colors.bytes == bytes)
}

@Test func perKeyNeedsExactly378Bytes() {
    for count in [0, 126, 377, 379, 490, 504, 520] {
        #expect(PerKeyColors.parse([UInt8](repeating: 1, count: count)) == nil, "\(count) bytes")
    }
}

/// `with(index:color:)` changes the three bytes of that index and nothing else; an index outside
/// 0…125 changes nothing.
@Test func perKeyWithIndex() throws {
    let original = try #require(PerKeyColors.parse(realF99ProPerKey))
    let red = KeyColor(r: 255, g: 0, b: 0)
    let painted = original.with(index: 0, color: red)
    var expected = realF99ProPerKey
    expected[0] = 255
    #expect(painted.bytes == expected)
    #expect(painted[0] == red)
    #expect(original[0] == .black)  // a value: the original is untouched

    let erased = painted.with(index: 9, color: .black)
    expected[252 + 9] = 0
    #expect(erased.bytes == expected)

    for index in [-1, 126, 500] {
        #expect(original.with(index: index, color: red) == original)
    }
    #expect(original[126] == .black && original[-1] == .black)
}

@Test func perKeyAllBlack() {
    #expect(PerKeyColors.black.bytes == [UInt8](repeating: 0, count: 378))
    #expect(PerKeyColors.black.litIndices.isEmpty)
    #expect(PerKeyColors.black.colors.count == 126)
}
