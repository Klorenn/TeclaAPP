import Foundation
import Synchronization
import Testing
@testable import TeclaKit

/// Collects a monitor's events until `stop()`.
private final class EventLog: Sendable {
    private final class Store: Sendable {
        let events = Mutex<[DeviceEvent]>([])
    }

    private let store = Store()
    private let task: Task<Void, Never>

    init(_ stream: AsyncStream<DeviceEvent>) {
        task = Task { [store] in
            for await event in stream { store.events.withLock { $0.append(event) } }
        }
    }

    var all: [DeviceEvent] { store.events.withLock { $0 } }

    /// Short labels: `connected receiver FF02/02 open`, `failed cable FF00/01`, `gone receiver …`.
    var labels: [String] {
        all.map { event in
            func name(_ info: DeviceInfo) -> String {
                "\(info.kind == .receiver ? "receiver" : "cable") \(String(info.usagePage, radix: 16, uppercase: true))/\(info.usage)"
            }
            switch event {
            case .connected(let info, let transport): return "connected \(name(info))\(transport == nil ? "" : " open")"
            case .openFailed(let info, let error): return "failed \(name(info)) \(error.hex)"
            case .disconnected(let info): return "gone \(name(info))"
            }
        }
    }

    func stop() { task.cancel() }
}

private func monitor(_ backend: FakeHidBackend, openCable: Bool = false) -> HidapiDeviceMonitor {
    HidapiDeviceMonitor(openCable: openCable, backend: backend, interval: .milliseconds(20))
}

@Test func hidapiMonitorReportsArrivalOpeningOnlyTheMatchedInterface() async throws {
    let backend = FakeHidBackend()
    let unknown = HidDeviceEntry(path: "/dev/hidraw0", vendorID: 0x3554, productID: 0xF517, usagePage: 0xFF02,
                                 usage: 0x02, product: "Other", interfaceNumber: 1)
    backend.set([unknown] + HidDeviceEntry.linuxReceiver() + HidDeviceEntry.linuxCable())
    let log = EventLog(monitor(backend).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 2 }
    #expect(log.labels == ["connected receiver FF02/2 open", "connected cable FF00/1"])
    #expect(backend.opened == ["/dev/hidraw3"])  // not the unknown keyboard, not the cable
    guard case .connected(let info, .receiver?) = log.all[0] else { Issue.record("no receiver transport"); return }
    #expect(info == DeviceInfo(kind: .receiver, vendorID: 0x3554, productID: 0xFA09, usagePage: 0xFF02, usage: 0x02,
                               product: "2.4G Wireless Receiver", registryID: HidapiDeviceMonitor.registryID(path: "/dev/hidraw3")))
    // Later polls change nothing.
    let polls = backend.enumerations
    try await hidWaitUntil { backend.enumerations > polls + 3 }
    #expect(log.all.count == 2)
    #expect(backend.opened.count == 1)
}

@Test func hidapiMonitorOpensTheCableOnlyWithOpenCable() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxCable())
    let log = EventLog(monitor(backend, openCable: true).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    #expect(log.labels == ["connected cable FF00/1 open"])
    #expect(backend.opened == ["/dev/hidraw5"])
}

@Test func hidapiMonitorReportsRemovalAndReplug() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxReceiver())
    let log = EventLog(monitor(backend).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    let first = backend.handles[0]
    backend.set([])
    try await hidWaitUntil { log.all.count == 2 }
    #expect(log.labels[1] == "gone receiver FF02/2")
    try await hidWaitUntil { first.closeCount == 1 }
    backend.set(HidDeviceEntry.linuxReceiver())
    try await hidWaitUntil { log.all.count == 3 }
    #expect(log.labels[2] == "connected receiver FF02/2 open")
    #expect(backend.opened == ["/dev/hidraw3", "/dev/hidraw3"])
    #expect(first.violations.isEmpty)
}

@Test func hidapiMonitorPermissionDeniedIsReportedAndNotRetriedEachPoll() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxReceiver())
    backend.state.withLock { $0.openErrors["/dev/hidraw3"] = .notPermitted }
    let watch = monitor(backend)
    let log = EventLog(watch.events())
    try await hidWaitUntil { log.all.count == 1 }
    guard case .openFailed(_, let error) = log.all[0] else { Issue.record("expected openFailed"); return }
    #expect(error == .notPermitted)
    let polls = backend.enumerations
    try await hidWaitUntil { backend.enumerations > polls + 3 }
    #expect(backend.opened.count == 1)
    #expect(log.all.count == 1)
    // Gone and back: tried again.
    backend.set([])
    try await hidWaitUntil { log.all.count == 2 }
    #expect(log.labels[1] == "gone receiver FF02/2")
    backend.set(HidDeviceEntry.linuxReceiver())
    try await hidWaitUntil { log.all.count == 3 }
    #expect(backend.opened.count == 2)
    log.stop()
    // A new stream (the app's «recheck») tries again at once.
    backend.state.withLock { $0.openErrors = [:] }
    let again = EventLog(watch.events())
    defer { again.stop() }
    try await hidWaitUntil { again.all.count == 1 }
    #expect(again.labels == ["connected receiver FF02/2 open"])
    #expect(backend.opened.count == 3)
}

@Test func hidapiMonitorOtherOpenFailuresKeepTheirCode() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxCable())
    backend.state.withLock { $0.openErrors["/dev/hidraw5"] = .hidOpenFailed }
    let log = EventLog(monitor(backend, openCable: true).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    guard case .openFailed(let info, let error) = log.all[0] else { Issue.record("expected openFailed"); return }
    #expect(info.kind == .cable && error == .hidOpenFailed && error != .notPermitted && error.code != 0)
}

@Test func hidapiMonitorFailedEnumerationChangesNothing() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxReceiver())
    let log = EventLog(monitor(backend).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    backend.state.withLock { $0.enumerateFails = true }
    let polls = backend.enumerations
    try await hidWaitUntil { backend.enumerations > polls + 3 }
    #expect(log.all.count == 1)
    #expect(backend.handles[0].closeCount == 0)
}

@Test func hidapiMonitorStoppingClosesWhatItOpened() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxReceiver() + HidDeviceEntry.linuxCable())
    let log = EventLog(monitor(backend, openCable: true).events())
    try await hidWaitUntil { log.all.count == 2 }
    log.stop()
    try await hidWaitUntil { backend.handles.count == 2 && backend.handles.allSatisfy { $0.closeCount == 1 } }
    let polls = backend.enumerations
    try await Task.sleep(for: .milliseconds(100))
    #expect(backend.enumerations <= polls + 1)  // polling stopped
}

// MARK: - Windows: one entry per top-level collection, each with its own path

private func windowsEntry(_ instance: String, _ collection: Int, page: Int, usage: Int,
                          vendorID: Int = 0x3554, productID: Int = 0xFA09) -> HidDeviceEntry {
    func hex(_ value: Int, _ width: Int) -> String {
        let digits = String(value, radix: 16)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }
    let path = #"\\?\hid#vid_"# + hex(vendorID, 4) + "&pid_" + hex(productID, 4) + "&mi_01&col" + hex(collection, 2)
        + "#" + instance + "&" + hex(collection - 1, 4) + "#{4d1e55b2-f16f-11cf-88cb-001111000030}"
    return HidDeviceEntry(path: path, vendorID: vendorID, productID: productID, usagePage: page, usage: usage,
                          product: "2.4G Wireless Receiver", interfaceNumber: 1)
}

private func windowsReceiver(_ instance: String) -> [HidDeviceEntry] {
    [windowsEntry(instance, 1, page: 0x01, usage: 0x06), windowsEntry(instance, 2, page: 0xFF00, usage: 0x01),
     windowsEntry(instance, 3, page: 0xFF02, usage: 0x02)]
}

@Test func hidapiMonitorGroupsWindowsCollectionsByInterface() async throws {
    let backend = FakeHidBackend()
    backend.set(windowsReceiver("8&2b7d4a6&0"))
    let log = EventLog(monitor(backend).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    #expect(log.labels == ["connected receiver FF02/2 open"])  // one interface, its preferred pair
    #expect(backend.opened == [windowsReceiver("8&2b7d4a6&0")[2].path])
    // A second identical receiver is another interface.
    backend.set(windowsReceiver("8&2b7d4a6&0") + windowsReceiver("8&11aa22bb&0"))
    try await hidWaitUntil { log.all.count == 2 }
    #expect(backend.opened.count == 2 && backend.opened[1] == windowsReceiver("8&11aa22bb&0")[2].path)
}

@Test func hidapiInterfaceKeys() {
    let windows = windowsReceiver("8&2b7d4a6&0")
    let keys = Set(windows.map { HidapiDeviceMonitor.interfaceKey(path: $0.path) })
    #expect(keys.count == 1)
    #expect(HidapiDeviceMonitor.interfaceKey(path: windows[0].path.uppercased())
            == HidapiDeviceMonitor.interfaceKey(path: windows[0].path))
    #expect(HidapiDeviceMonitor.interfaceKey(path: windowsReceiver("8&11aa22bb&0")[0].path) != keys.first)
    // Linux: the path itself.
    #expect(HidapiDeviceMonitor.interfaceKey(path: "/dev/hidraw3") == "/dev/hidraw3")
    // Windows path of a device with a single collection: as it is (lowercased).
    let single = #"\\?\hid#vid_258a&pid_010c&mi_01#7&1a2b3c4d&0&0000#{4d1e55b2-f16f-11cf-88cb-001111000030}"#
    #expect(HidapiDeviceMonitor.interfaceKey(path: single) == single)
}

@Test func hidapiRegistryIDIsFNV1aOfThePath() {
    #expect(HidapiDeviceMonitor.registryID(path: "") == 0xCBF2_9CE4_8422_2325)
    #expect(HidapiDeviceMonitor.registryID(path: "a") == 0xAF63_DC4C_8601_EC8C)
    #expect(HidapiDeviceMonitor.registryID(path: "/dev/hidraw3") != HidapiDeviceMonitor.registryID(path: "/dev/hidraw4"))
}

@Test func hidapiListMatchingOpensNothing() {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxCable() + HidDeviceEntry.linuxReceiver())
    let found = HidapiDeviceMonitor.listMatching(backend: backend)
    #expect(found.map(\.kind) == [.receiver, .cable])
    #expect(found[1].usagePage == 0xFF00 && found[1].usage == 0x01)
    #expect(backend.opened.isEmpty)
    backend.state.withLock { $0.enumerateFails = true }
    #expect(HidapiDeviceMonitor.listMatching(backend: backend).isEmpty)
}

#if canImport(CHidapi)
/// The real hidapi: it links and enumerates without crashing (no HID devices in CI's Docker,
/// so the list may be empty). Opens nothing.
@Test func hidapiBackendEnumerates() throws {
    let entries = try HidapiBackend.shared.enumerate()
    #expect(entries.allSatisfy { !$0.path.isEmpty })
    #expect(HidapiDeviceMonitor.listMatching().count <= entries.count)
}
#endif

/// Each system's monitor is made the same way. Only stores the flag: `events()` is not called,
/// nothing is enumerated or opened.
@Test func platformDeviceMonitorIsMadeWithOpenCable() {
    _ = PlatformDeviceMonitor(openCable: true)
    _ = PlatformDeviceMonitor()
}
