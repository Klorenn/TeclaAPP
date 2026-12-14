/// The device monitor of this system, made with `PlatformDeviceMonitor(openCable:)`: IOKit on
/// the Mac, hidapi on Linux and Windows.
#if canImport(IOKit)
public typealias PlatformDeviceMonitor = IOKitDeviceMonitor
#else
public typealias PlatformDeviceMonitor = HidapiDeviceMonitor
#endif
