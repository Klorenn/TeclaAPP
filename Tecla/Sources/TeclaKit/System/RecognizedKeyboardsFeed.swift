#if canImport(IOKit)
import Foundation
import IOKit

/// The registry, read in place: `IORegistryEntrySearchCFProperty` on a HID interface's entry,
/// first on it and what hangs from it (macOS puts `BatteryPercent` on the HID event service
/// below the device), then on its parents. Reading the registry opens nothing.
struct IORegistryBatteryProperties: RegistryPropertyReading {
    func value(forKey key: String, registryID: UInt64) -> Any? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registryID))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        for options in [kIORegistryIterateRecursively, kIORegistryIterateRecursively | kIORegistryIterateParents] {
            if let value = IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString,
                                                           kCFAllocatorDefault, IOOptionBits(options)) {
                return value
            }
        }
        return nil
    }
}

/// The recognised keyboards (`IOKitPresenceWatcher`) with their battery
/// (`RecognizedBatteryMonitor`): read on every attach and every 5 minutes.
public final class RecognizedKeyboardsFeed: Sendable {
    public static let pollInterval: Duration = .seconds(300)

    private let watcher: IOKitPresenceWatcher
    private let hidppBattery: Bool

    /// `hidppBattery`: the experimental Logitech HID++ read, off unless the user turned it on
    /// (the app reads it at launch). Off, no HID++ interface is ever opened.
    public init(hidppBattery: Bool) {
        self.hidppBattery = hidppBattery
        watcher = IOKitPresenceWatcher(hidppBattery: hidppBattery)
    }

    /// A list after the first arrival, then after every change (keyboards or batteries).
    /// Ending the stream stops the watch and the polls.
    public func keyboards() -> AsyncStream<[PresentKeyboard]> {
        let (stream, sink) = AsyncStream.makeStream(of: [PresentKeyboard].self, bufferingPolicy: .bufferingNewest(1))
        let monitor = RecognizedBatteryMonitor(registry: IORegistryBatteryProperties(), hidpp: IOKitHIDPPOpener(),
                                               hidppBattery: hidppBattery, sink: { sink.yield($0) })
        let presences = watcher.presences()
        let watch = Task {
            for await list in presences { await monitor.update(list) }
            sink.finish()
        }
        let poll = Task {
            while (try? await Task.sleep(for: Self.pollInterval)) != nil {
                await monitor.pollAll()
            }
        }
        sink.onTermination = { _ in
            watch.cancel()
            poll.cancel()
        }
        return stream
    }
}
#endif
