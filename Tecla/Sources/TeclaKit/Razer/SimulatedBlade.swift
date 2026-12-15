import Synchronization

/// In-memory feature reports only. Test controls and display state share one lock.
public final class SimulatedBlade: RazerTransport {
    private let model: BladeModel
    private let firmware: [UInt8]
    private let layoutID: UInt8
    private let state: Mutex<State>

    private struct State {
        var received: [RazerReport] = []
        var shown: BladeCommand?
        var rows = Array(repeating: Array(repeating: KeyColor.black, count: 16), count: 6)
        var brightness: UInt8
        var supportsBladeBrightness = true
        var statuses: [UInt8] = []
        var brightnessMask: UInt8 = 0xFF
        var replyTransactionID: UInt8?
        var corruptReplyChecksum = false

        mutating func answer(_ request: RazerReport, firmware: [UInt8], layout: UInt8) -> [UInt8] {
            let data = request.arguments
            func color(_ index: Int) -> KeyColor {
                KeyColor(r: data[index], g: data[index + 1], b: data[index + 2])
            }
            switch (request.commandClass, request.commandID) {
            case (0, 0x81): return firmware
            case (0, 0x86): return [layout, 0]
            case (0x0E, 0x84): return [1, brightness]
            case (3, 0x83): return [0, 5, brightness]
            case (0x0E, 4): brightness = data[1] & brightnessMask
            case (3, 3): brightness = data[2] & brightnessMask
            case (3, 11):
                rows[Int(data[1])] = (0..<16).map { color(4 + 3 * $0) }
            case (3, 10):
                switch data[0] {
                case 0: shown = .off
                case 1: shown = .wave(direction: data[1])
                case 2: shown = .reactive(speed: data[1], color: color(2))
                case 3: shown = data[1] == 3 ? .breathingRandom : .breathing(color(2))
                case 4: shown = .spectrum
                case 5: shown = .show
                case 6: shown = .staticColor(color(1))
                default: break  // Rejected by the gate.
                }
            default: break
            }
            return data
        }
    }

    public init(model: BladeModel, firmware: (Int, Int) = (1, 5), layoutID: Int = 1, brightness: UInt8 = 128) {
        self.model = model
        self.firmware = [UInt8(clamping: firmware.0), UInt8(clamping: firmware.1)]
        self.layoutID = UInt8(clamping: layoutID)
        state = Mutex(State(brightness: brightness))
    }

    public var received: [RazerReport] { state.withLock { $0.received } }
    public var shown: BladeCommand? { state.withLock { $0.shown } }
    public var rows: [[KeyColor]] { state.withLock { $0.rows } }
    public var brightness: UInt8 { state.withLock { $0.brightness } }
    public var supportsBladeBrightness: Bool {
        get { state.withLock { $0.supportsBladeBrightness } }
        set { state.withLock { $0.supportsBladeBrightness = newValue } }
    }
    public var statuses: [UInt8] {
        get { state.withLock { $0.statuses } }
        set { state.withLock { $0.statuses = newValue } }
    }
    public var brightnessMask: UInt8 {
        get { state.withLock { $0.brightnessMask } }
        set { state.withLock { $0.brightnessMask = newValue } }
    }
    public var replyTransactionID: UInt8? {
        get { state.withLock { $0.replyTransactionID } }
        set { state.withLock { $0.replyTransactionID = newValue } }
    }
    public var corruptReplyChecksum: Bool {
        get { state.withLock { $0.corruptReplyChecksum } }
        set { state.withLock { $0.corruptReplyChecksum = newValue } }
    }

    public func send(_ wire: [UInt8]) async throws {
        try RazerSafetyGate.check(wire, model: model)
        guard let request = RazerReport.parse(wire) else { throw RazerSafetyError.wrongLength }
        state.withLock { $0.received.append(request) }
    }

    public func receive() async throws -> [UInt8] {
        state.withLock { state in
            guard let request = state.received.last else { return [] }
            let unsupported = request.commandClass == 0x0E && !state.supportsBladeBrightness
            let status: UInt8 = state.statuses.isEmpty ? (unsupported ? 5 : 2) : state.statuses.removeFirst()
            let args = status == 2 || status == 1
                ? state.answer(request, firmware: firmware, layout: layoutID) : request.arguments
            var reply = RazerReport(commandClass: request.commandClass, commandID: request.commandID,
                                    dataSize: request.dataSize, arguments: args).wire
            reply[1] = status
            reply[2] = state.replyTransactionID ?? request.transactionID
            if state.corruptReplyChecksum { reply[89] ^= 1 }
            return reply
        }
    }
}
