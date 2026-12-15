/// Anything that reports the receiver and the cable coming and going (`DeviceEvent`), as
/// `PlatformDeviceMonitor` does: what `AppModel(monitor:)` takes. Each `events()` starts a new
/// watch from a clean slate; ending the iteration ends it.
public protocol DeviceEventSource {
    func events() -> AsyncStream<DeviceEvent>
}

extension PlatformDeviceMonitor: DeviceEventSource {}
extension SimulatedDeviceMonitor: DeviceEventSource {}
