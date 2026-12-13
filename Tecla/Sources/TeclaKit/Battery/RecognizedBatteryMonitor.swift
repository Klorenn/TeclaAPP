/// The battery of the recognised keyboards of other brands, read without bothering them:
///
/// - The registry (`BatteryPercent`, nothing opened) for every keyboard, on attach and at
///   every `pollAll()` (every 5 min, `RecognizedKeyboardsFeed`).
/// - HID++ for the catalogued Logitech keyboards that have a target, only when `hidppBattery`
///   (off by default): opened non-exclusively for one poll and closed after it; on attach and at
///   every `pollAll()`, until it gives up. Off, `hidpp` is never called.
///
/// Reports the whole list through `sink` after every change. Nothing here feeds
/// `BatteryHistory`, `ChargeEstimator` or the alerts.
public actor RecognizedBatteryMonitor {
    private let registry: any RegistryPropertyReading
    private let hidpp: any HIDPPOpening
    private let hidppBattery: Bool
    private let sink: @Sendable ([PresentKeyboard]) -> Void
    private var presences: [KeyboardPresence] = []
    private var systemBatteries: [RecognizedKeyboard: RecognizedBattery] = [:]
    /// By the HID++ interface's registry ID: a new one after every re-plug.
    private var readers: [UInt64: HIDPPBatteryReader] = [:]
    private var hidppBatteries: [UInt64: RecognizedBattery] = [:]
    private var polling: Set<UInt64> = []

    public init(registry: any RegistryPropertyReading, hidpp: any HIDPPOpening, hidppBattery: Bool = false,
                sink: @escaping @Sendable ([PresentKeyboard]) -> Void) {
        self.registry = registry
        self.hidpp = hidpp
        self.hidppBattery = hidppBattery
        self.sink = sink
    }

    /// The keyboards present, each with its battery if one is known (HID++ first).
    public var keyboards: [PresentKeyboard] {
        presences.map { presence in
            let hidppBattery = presence.hidpp.flatMap { hidppBatteries[$0.registryID] }
            return PresentKeyboard(keyboard: presence.keyboard, battery: hidppBattery ?? systemBatteries[presence.keyboard])
        }
    }

    /// The keyboards changed: what went away is forgotten, the registry is read again and every
    /// new HID++ target gets its first poll.
    public func update(_ new: [KeyboardPresence]) async {
        // Off: targets are dropped here too, so nothing can reach `hidpp`.
        presences = hidppBattery ? new : new.map {
            KeyboardPresence(keyboard: $0.keyboard, registryIDs: $0.registryIDs, hidpp: nil)
        }
        let keyboards = Set(new.map(\.keyboard))
        let targets = Set(presences.compactMap(\.hidpp?.registryID))
        systemBatteries = systemBatteries.filter { keyboards.contains($0.key) }
        readers = readers.filter { targets.contains($0.key) }
        hidppBatteries = hidppBatteries.filter { targets.contains($0.key) }
        readRegistry()
        sink(self.keyboards)
        for target in presences.compactMap(\.hidpp) where readers[target.registryID] == nil {
            readers[target.registryID] = HIDPPBatteryReader(deviceIndex: target.deviceIndex)
            await pollHIDPP(target)
        }
    }

    /// The 5-minute poll.
    public func pollAll() async {
        readRegistry()
        sink(keyboards)
        for target in presences.compactMap(\.hidpp) {
            await pollHIDPP(target)
        }
    }

    private func readRegistry() {
        for presence in presences {
            systemBatteries[presence.keyboard] = RegistryBattery.read(registryIDs: presence.registryIDs, from: registry)
        }
    }

    /// One HID++ poll: open, read, close. Skipped once the reader gave up, and while another
    /// poll of the same interface is running.
    private func pollHIDPP(_ target: HIDPPTarget) async {
        let id = target.registryID
        guard var reader = readers[id], reader.state != .gaveUp, !polling.contains(id) else { return }
        polling.insert(id)
        defer { polling.remove(id) }
        guard let link = hidpp.open(registryID: id) else {
            // Given up: an earlier reading goes too, at once.
            reader.giveUp()
            readers[id] = reader
            hidppBatteries[id] = nil
            sink(keyboards)
            return
        }
        let battery = await reader.poll(over: link)
        link.close()
        // Removed while it was being read.
        guard readers[id] != nil else { return }
        readers[id] = reader
        hidppBatteries[id] = battery
        sink(keyboards)
    }
}
