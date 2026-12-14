import Foundation

/// A device monitor with one keyboard on its cable, the simulated one: what `IOKitDeviceMonitor`
/// reports when an F99 Pro is plugged in, with nothing opened or watched.
public final class SimulatedDeviceMonitor: Sendable {
    /// The cable interface as the real F99 Pro shows it (258A:010C, page 0xFF00, usage 1,
    /// «Gaming Keyboard», `AulaDevices`), with a fixed registry ID.
    public static let cableInfo = DeviceInfo(kind: .cable, vendorID: 0x258A, productID: 0x010C, usagePage: 0xFF00,
                                             usage: 0x01, product: "Gaming Keyboard", registryID: 0x5100_0001)

    public let keyboard: SimulatedCableKeyboard

    public init(keyboard: SimulatedCableKeyboard = .init()) {
        self.keyboard = keyboard
    }

    /// As `IOKitDeviceMonitor.events()`: each call starts a stream that reports the keyboard
    /// connected at once, with its open transport, then stays open (no removal) until the
    /// task iterating it is cancelled or the stream is dropped. Every stream hands out the same
    /// keyboard, so what one connection saves the next one reads.
    public func events() -> AsyncStream<DeviceEvent> {
        let (stream, sink) = AsyncStream.makeStream(of: DeviceEvent.self)
        sink.yield(.connected(Self.cableInfo, .cable(keyboard)))
        return stream
    }
}
