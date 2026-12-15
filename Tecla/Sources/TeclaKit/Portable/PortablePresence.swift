import Foundation

/// The recognised keyboards off the Mac (`RecognizedKeyboardsFeed` on Linux and Windows): the
/// same recognition as the Mac's (`KnownKeyboards.presences`) over hidapi's list of every other
/// HID device (`HidBackend.enumerateOthers`: all but the receiver and the cable, which are the
/// monitor's), read every `interval`. Nothing is ever opened for use, so nothing reaches these
/// keyboards; no battery is read (the system keeps it to itself there, and there is no HID++
/// read), so it is always `nil`.
///
/// From hidapi's bus type: Bluetooth gives the Mac's «Bluetooth» transport (the link reads
/// Bluetooth); I2C and SPI, the buses of laptops' own keyboards, count as built in, which leaves
/// them out as the Mac leaves out its own keyboard. Interfaces of one device are told by their
/// VID:PID instead of IOKit's location (a keyboard whose name does not say keyboard, next to a
/// mouse interface of its own VID:PID, is taken for a mouse, as on the Mac).
public final class HidapiRecognizedKeyboardsFeed: Sendable {
    /// Linux: listing reads udev and sysfs only. Windows: each listing looks at every HID
    /// interface (`HidapiBackend.enumerateOthers`), which can take seconds with Bluetooth devices,
    /// and `HidBackend.presence()` covers only the receiver and the cable, so it cannot tell when
    /// another keyboard came: a slow fixed period.
    #if os(Windows)
    public static let pollInterval: Duration = .seconds(30)
    #else
    public static let pollInterval: Duration = .seconds(5)
    #endif

    private let backend: any HidBackend
    private let interval: Duration

    public init(backend: any HidBackend, interval: Duration = pollInterval) {
        self.backend = backend
        self.interval = interval
    }

    /// A list at once, then after every change. A failed enumeration counts as no change.
    /// Ending the stream stops the polls.
    public func keyboards() -> AsyncStream<[PresentKeyboard]> {
        let (stream, sink) = AsyncStream.makeStream(of: [PresentKeyboard].self, bufferingPolicy: .bufferingNewest(1))
        let poll = Task.detached { [backend, interval] in
            var reported: [KeyboardPresence]?
            while !Task.isCancelled {
                if let entries = try? backend.enumerateOthers() {
                    let presences = Self.presences(in: entries)
                    if presences != reported {
                        reported = presences
                        sink.yield(presences.map { PresentKeyboard(keyboard: $0.keyboard, battery: nil) })
                    }
                }
                do { try await Task.sleep(for: interval) } catch { break }
            }
            sink.finish()
        }
        sink.onTermination = { _ in poll.cancel() }
        return stream
    }

    /// One presence per keyboard among `entries`, as `KnownKeyboards.presences` makes them.
    static func presences(in entries: [HidDeviceEntry]) -> [KeyboardPresence] {
        KnownKeyboards.presences(in: interfaces(in: entries))
    }

    /// One `HIDInterfaceInfo` per interface (`HidapiDeviceMonitor.interfaceKey`), with all its
    /// usage pairs; the first one listed is taken as the primary.
    static func interfaces(in entries: [HidDeviceEntry]) -> [HIDInterfaceInfo] {
        var keys: [String] = []
        var groups: [String: [HidDeviceEntry]] = [:]
        for entry in entries {
            if entry.vendorID == BladeCatalog.vendorID, BladeCatalog.model(productID: entry.productID) != nil {
                continue
            }
            let key = HidapiDeviceMonitor.interfaceKey(path: entry.path)
            if groups[key] == nil { keys.append(key) }
            groups[key, default: []].append(entry)
        }
        return keys.compactMap { key in
            guard let group = groups[key], let first = group.first,
                  let vendorID = UInt16(exactly: first.vendorID), let productID = UInt16(exactly: first.productID)
            else { return nil }
            return HIDInterfaceInfo(
                vendorID: vendorID, productID: productID, product: first.product.isEmpty ? nil : first.product,
                primaryUsagePage: first.usagePage, primaryUsage: first.usage,
                usagePairs: group.map { HIDUsagePair(page: $0.usagePage, usage: $0.usage) },
                transport: transport(first.bus), builtIn: first.bus == .i2c || first.bus == .spi,
                locationID: Int(vendorID) << 16 | Int(productID),
                registryID: HidapiDeviceMonitor.registryID(path: first.path))
        }
    }

    /// The transport as IOKit names it (`kIOHIDTransportKey`), which `KnownKeyboards` reads.
    static func transport(_ bus: HidBus) -> String? {
        switch bus {
        case .usb: "USB"
        case .bluetooth: "Bluetooth"
        case .i2c: "I2C"
        case .spi: "SPI"
        case .unknown: nil
        }
    }
}

#if !canImport(IOKit)
public typealias RecognizedKeyboardsFeed = HidapiRecognizedKeyboardsFeed
#endif

#if canImport(CHidapi)
extension HidapiRecognizedKeyboardsFeed {
    /// As the Mac's `RecognizedKeyboardsFeed(hidppBattery:)`; `hidppBattery` changes nothing
    /// here (no HID++ read off the Mac).
    public convenience init(hidppBattery: Bool) {
        self.init(backend: HidapiBackend.shared)
    }
}
#endif
