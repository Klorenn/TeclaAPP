/// Builders for the live-preview command (0x88), which paints the whole board one colour.
public enum LivePreview {
    public static func wholeBoard(red: UInt8, green: UInt8, blue: UInt8) -> ReceiverFrame {
        ReceiverFrame(command: 0x88, sub: 2, payload: [red, green, blue])
    }
}
