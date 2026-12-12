import Foundation
import IOKit.hid

/// Watches for AULA keyboards that Tecla can only name: every keyboard VID:PID of `AulaCatalog`
/// except the receiver and the cable, which stay with `IOKitDeviceMonitor`.
///
/// Recognition only: it reads `VendorID`, `ProductID` and `Product` from the registry and never
/// opens anything (no `IOHIDDeviceOpen`, no `IOHIDManagerOpen`), so it needs no permission and
/// nothing ever reaches the keyboard.
public final class IOKitPresenceWatcher: Sendable {
    public init() {}

    /// The recognised keyboards present, one entry per keyboard: a list after the first
    /// arrival, then one after every change. Ending the stream stops the watch.
    public func keyboards() -> AsyncStream<[RecognizedKeyboard]> {
        let (stream, sink) = AsyncStream.makeStream(of: [RecognizedKeyboard].self,
                                                    bufferingPolicy: .bufferingNewest(1))
        let watch = PresenceWatch(sink: sink)
        sink.onTermination = { _ in watch.stop() }
        watch.start()
        return stream
    }

    /// Dictionaries for `IOHIDManagerSetDeviceMatchingMultiple`: VID and PID only.
    static var matching: [[String: Int]] {
        AulaCatalog.presencePairs.map { [kIOHIDVendorIDKey: Int($0.vid), kIOHIDProductIDKey: Int($0.pid)] }
    }
}

/// One `IOHIDManager` watch, from `keyboards()` until its stream ends.
///
/// `@unchecked Sendable`: `devices`, `reported` and `stopped` are only touched on `queue`,
/// where IOKit delivers every manager callback and where `stop()` runs.
private final class PresenceWatch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.tecla.presence")
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private let sink: AsyncStream<[RecognizedKeyboard]>.Continuation
    private var devices: [(device: IOHIDDevice, keyboard: RecognizedKeyboard)] = []
    private var reported: [RecognizedKeyboard] = []
    private var stopped = false

    init(sink: AsyncStream<[RecognizedKeyboard]>.Continuation) {
        self.sink = sink
    }

    /// The callback context holds a retain on `self` until the manager's cancel handler.
    func start() {
        IOHIDManagerSetDeviceMatchingMultiple(manager, IOKitPresenceWatcher.matching as CFArray)
        let context = Unmanaged.passRetained(self)
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<PresenceWatch>.fromOpaque(context).takeUnretainedValue().matched(device)
        }, context.toOpaque())
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<PresenceWatch>.fromOpaque(context).takeUnretainedValue().removed(device)
        }, context.toOpaque())
        IOHIDManagerSetDispatchQueue(manager, queue)
        IOHIDManagerSetCancelHandler(manager) {
            context.release()
        }
        IOHIDManagerActivate(manager)
    }

    /// Any thread.
    func stop() {
        queue.async { [self] in
            guard !stopped else { return }
            stopped = true
            devices.removeAll()
            IOHIDManagerCancel(manager)
        }
    }

    // MARK: - On `queue`

    private func matched(_ device: IOHIDDevice) {
        guard !stopped, !devices.contains(where: { $0.device === device }) else { return }
        func number(_ key: String) -> Int? { IOHIDDeviceGetProperty(device, key as CFString) as? Int }
        guard let vendorID = number(kIOHIDVendorIDKey).flatMap(UInt16.init(exactly:)),
              let productID = number(kIOHIDProductIDKey).flatMap(UInt16.init(exactly:)),
              let keyboard = AulaCatalog.recognize(
                  vid: vendorID, pid: productID,
                  product: IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String)
        else { return }
        devices.append((device, keyboard))
        report()
    }

    private func removed(_ device: IOHIDDevice) {
        guard !stopped, let index = devices.firstIndex(where: { $0.device === device }) else { return }
        devices.remove(at: index)
        report()
    }

    private func report() {
        let keyboards = RecognizedKeyboard.unique(devices.map(\.keyboard))
        guard keyboards != reported else { return }
        reported = keyboards
        sink.yield(keyboards)
    }
}
