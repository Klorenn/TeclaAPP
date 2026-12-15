import Foundation
import Synchronization
import Testing
@testable import TeclaKit

/// Collects a monitor's events until `stop()`.
private final class EventLog: Sendable {
    private final class Store: Sendable {
        let events = Mutex<[DeviceEvent]>([])
        let finished = Mutex(false)
    }

    private let store = Store()
    private let task: Task<Void, Never>

    init(_ stream: AsyncStream<DeviceEvent>) {
        task = Task { [store] in
            for await event in stream { store.events.withLock { $0.append(event) } }
            store.finished.withLock { $0 = true }
        }
    }

    /// The stream ended.
    var finished: Bool { store.finished.withLock { $0 } }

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

private func monitor(_ backend: FakeHidBackend, openCable: Bool = false,
                     healthyAfter: Duration = .seconds(10)) -> HidapiDeviceMonitor {
    HidapiDeviceMonitor(openCable: openCable, backend: backend, interval: .milliseconds(20), healthyAfter: healthyAfter)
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

#if canImport(CHidapi) && !canImport(Darwin)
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

// MARK: - Follow-up 1: dead receiver handles, recheck, Windows groups

/// No two open handles on one interface, and no path opened twice at once.
private func expectOneOpenPerInterface(_ backend: FakeHidBackend) {
    let keys = backend.openPaths.map { HidapiDeviceMonitor.interfaceKey(path: $0) }
    #expect(Set(keys).count == keys.count)
    #expect(backend.violations.isEmpty)
}

private let receiverFrame = frame([0x13, 0x0A, 0x01, 0x00, 0x03, 0x00, 0x57, 0x00], sum: 0x78)

@Test func hidapiMonitorReceiverReadFailureDisconnectsAndReopensOnce() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxReceiver())
    let log = EventLog(monitor(backend).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    guard case .connected(_, .receiver(let transport)?) = log.all[0] else { Issue.record("no receiver"); return }
    let first = backend.handles[0]

    // The read fails while the device stays listed (sleep and wake, USB reset).
    first.script([.fail(after: .zero)])
    try await hidWaitUntil { log.all.count >= 2 }
    #expect(log.labels[1] == "gone receiver FF02/2")
    #expect(first.closeCount == 1)                  // closed, after the reader stopped
    #expect(first.violations.isEmpty)
    let sentAt = ContinuousClock.now
    await #expect(throws: IOKitError.notOpen) { try await transport.send(receiverFrame) }
    #expect(ContinuousClock.now - sentAt < .milliseconds(250))

    // Still listed at the next poll: opened again, once.
    try await hidWaitUntil { log.all.count == 3 }
    #expect(log.labels[2] == "connected receiver FF02/2 open")
    #expect(backend.opened == ["/dev/hidraw3", "/dev/hidraw3"])
    expectOneOpenPerInterface(backend)

    // Dies again without having left the list: reported, then left alone.
    backend.handles[1].script([.fail(after: .zero)])
    try await hidWaitUntil { log.all.count == 4 }
    #expect(log.labels[3] == "gone receiver FF02/2")
    let polls = backend.enumerations
    try await hidWaitUntil { backend.enumerations > polls + 5 }
    #expect(log.all.count == 4)
    #expect(backend.opened.count == 2)
    #expect(backend.handles[1].closeCount == 1 && backend.handles[1].violations.isEmpty)

    // Gone (no second `disconnected`) and back: opened again.
    backend.set([])
    let gonePolls = backend.enumerations
    try await hidWaitUntil { backend.enumerations > gonePolls + 2 }
    #expect(log.all.count == 4)
    backend.set(HidDeviceEntry.linuxReceiver())
    try await hidWaitUntil { log.all.count == 5 }
    #expect(log.labels[4] == "connected receiver FF02/2 open")
    #expect(backend.opened.count == 3)
    #expect(log.labels.filter { $0.hasPrefix("gone") }.count == 2)  // one per death
    expectOneOpenPerInterface(backend)
}

@Test func hidapiMonitorParkedReceiverReopensWithANewStream() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxReceiver())
    let watch = monitor(backend)
    let log = EventLog(watch.events())
    try await hidWaitUntil { log.all.count == 1 }
    backend.handles[0].script([.fail(after: .zero)])
    try await hidWaitUntil { log.all.count == 3 }
    backend.handles[1].script([.fail(after: .zero)])
    try await hidWaitUntil { log.all.count == 4 }
    #expect(backend.opened.count == 2)
    let again = EventLog(watch.events())  // the app's «recheck»
    defer { again.stop() }
    try await hidWaitUntil { again.all.count == 1 }
    #expect(again.labels == ["connected receiver FF02/2 open"])
    #expect(backend.opened.count == 3)
    try await hidWaitUntil { log.finished }
}

@Test func hidapiMonitorNewStreamStartsFromACleanSlate() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxReceiver() + HidDeviceEntry.linuxCable())
    let watch = monitor(backend, openCable: true)
    let first = EventLog(watch.events())
    try await hidWaitUntil { first.all.count == 2 }
    let old = backend.handles
    #expect(old.count == 2)
    // A new stream while the first is still being iterated.
    let second = EventLog(watch.events())
    defer { second.stop() }
    try await hidWaitUntil { second.all.count == 2 }
    #expect(second.labels == ["connected receiver FF02/2 open", "connected cable FF00/1 open"])
    #expect(old.allSatisfy { $0.closeCount == 1 && $0.violations.isEmpty })
    #expect(backend.opened == ["/dev/hidraw3", "/dev/hidraw5", "/dev/hidraw3", "/dev/hidraw5"])
    #expect(backend.violations.isEmpty)  // each path closed before it was opened again
    try await hidWaitUntil { first.finished }  // the first stream ended
    #expect(first.all.count == 2)  // and reported nothing more
    expectOneOpenPerInterface(backend)
}

@Test func hidapiMonitorWindowsRealisticGroups() async throws {
    let backend = FakeHidBackend()
    // A cable with a single collection: no `&colNN` in its path.
    let cable = HidDeviceEntry(
        path: #"\\?\HID#VID_258A&PID_010C&MI_02#8&3c1d2e4f&0&0000#{4d1e55b2-f16f-11cf-88cb-001111000030}"#,
        vendorID: 0x258A, productID: 0x010C, usagePage: 0xFF00, usage: 0x01, product: "Gaming Keyboard",
        interfaceNumber: 2)
    let one = windowsReceiver("8&2b7d4a6&0")
    let two = windowsReceiver("8&11aa22bb&0")
    let all = one + two + [cable]
    #expect(Set(one.map { HidapiDeviceMonitor.interfaceKey(path: $0.path) }).count == 1)
    #expect(Set(all.map { HidapiDeviceMonitor.interfaceKey(path: $0.path) }).count == 3)
    #expect(HidapiDeviceMonitor.interfaces(in: all).map(\.path) == [one[2].path, two[2].path, cable.path])

    backend.set(all)
    let log = EventLog(monitor(backend, openCable: true).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 3 }
    #expect(log.labels == ["connected receiver FF02/2 open", "connected receiver FF02/2 open", "connected cable FF00/1 open"])
    #expect(backend.opened == [one[2].path, two[2].path, cable.path])
    guard case .connected(let a, _) = log.all[0], case .connected(let b, _) = log.all[1] else { return }
    #expect(a.registryID != b.registryID)
    expectOneOpenPerInterface(backend)
    // One receiver unplugged: only it goes.
    backend.set(one + [cable])
    try await hidWaitUntil { log.all.count == 4 }
    #expect(log.labels[3] == "gone receiver FF02/2")
    guard case .disconnected(let gone) = log.all[3] else { return }
    #expect(gone.registryID == b.registryID)
    expectOneOpenPerInterface(backend)
}

// MARK: - Follow-up 2: a reopen that proved healthy gets its reopen back

/// The receiver dies `deaths` times, each time once the monitor has it open; returns the labels.
private func receiverDeaths(_ deaths: Int, healthyAfter: Duration) async throws -> (FakeHidBackend, [String]) {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxReceiver())
    let log = EventLog(monitor(backend, healthyAfter: healthyAfter).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    for death in 0..<deaths {
        guard backend.handles.count > death else { break }  // not reopened: no handle to kill
        backend.handles[death].script([.fail(after: .zero)])
        try await hidWaitUntil { log.labels.filter { $0.hasPrefix("gone") }.count == death + 1 }
        // Give the monitor polls to reopen (or not).
        let polls = backend.enumerations
        try await hidWaitUntil { backend.enumerations > polls + 3 }
    }
    return (backend, log.labels)
}

@Test func hidapiMonitorReopenThatDiesTooSoonIsNotReopened() async throws {
    // healthyAfter far away: the reopened receiver dies "at once".
    let (backend, labels) = try await receiverDeaths(2, healthyAfter: .seconds(60))
    #expect(labels == ["connected receiver FF02/2 open", "gone receiver FF02/2",
                       "connected receiver FF02/2 open", "gone receiver FF02/2"])
    #expect(backend.opened.count == 2)
    expectOneOpenPerInterface(backend)
}

@Test func hidapiMonitorReopenThatProvedHealthyIsReopenedAgain() async throws {
    // healthyAfter zero: every reopened receiver has already proved healthy when it dies
    // (a laptop that sleeps and wakes several times a day).
    let (backend, labels) = try await receiverDeaths(3, healthyAfter: .zero)
    #expect(labels == ["connected receiver FF02/2 open", "gone receiver FF02/2",
                       "connected receiver FF02/2 open", "gone receiver FF02/2",
                       "connected receiver FF02/2 open", "gone receiver FF02/2",
                       "connected receiver FF02/2 open"])
    #expect(backend.opened.count == 4)
    #expect(backend.handles.prefix(3).allSatisfy { $0.closeCount == 1 && $0.violations.isEmpty })
    expectOneOpenPerInterface(backend)
}

// MARK: - Fix round 1: dead cable, a path taken over, presence gate

@Test func hidapiMonitorDeadCableIsDisconnectedAndReopenedOnce() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxCable())
    let log = EventLog(monitor(backend, openCable: true).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    guard case .connected(_, .cable(let cable)?) = log.all[0] else { Issue.record("no cable"); return }
    let first = backend.handles[0]
    first.state.withLock { $0.featureError = .hidIOFailed }
    await #expect(throws: IOKitError.hidIOFailed) { try await cable.getFeature() }
    let polls = backend.enumerations
    try await hidWaitUntil { backend.enumerations > polls + 2 }
    #expect(log.all.count == 1)                       // one failure: nothing
    await #expect(throws: IOKitError.hidIOFailed) { try await cable.getFeature() }
    try await hidWaitUntil { log.all.count >= 2 }
    #expect(log.labels[1] == "gone cable FF00/1")
    #expect(first.closeCount == 1 && first.violations.isEmpty)
    try await hidWaitUntil { log.all.count == 3 }     // still listed: reopened once
    #expect(log.labels[2] == "connected cable FF00/1 open")
    #expect(backend.opened == ["/dev/hidraw5", "/dev/hidraw5"])
    // The reopened cable dies at once: left alone (`healthyAfter`).
    guard case .connected(_, .cable(let again)?) = log.all[2] else { Issue.record("no cable"); return }
    backend.handles[1].state.withLock { $0.featureError = .hidIOFailed }
    await #expect(throws: IOKitError.hidIOFailed) { try await again.getFeature() }
    await #expect(throws: IOKitError.hidIOFailed) { try await again.getFeature() }
    try await hidWaitUntil { log.all.count == 4 }
    let later = backend.enumerations
    try await hidWaitUntil { backend.enumerations > later + 3 }
    #expect(log.labels.count == 4 && log.labels[3] == "gone cable FF00/1")
    #expect(backend.opened.count == 2)
    expectOneOpenPerInterface(backend)
}

@Test func hidapiMonitorAnotherDeviceTakingOverThePath() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxCable("/dev/hidraw5"))
    let log = EventLog(monitor(backend, openCable: true).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    let cable = backend.handles[0]
    // Within one poll the cable leaves and the receiver gets its hidraw node.
    backend.set(HidDeviceEntry.linuxReceiver("/dev/hidraw5"))
    try await hidWaitUntil { log.all.count == 3 }
    #expect(log.labels == ["connected cable FF00/1 open", "gone cable FF00/1", "connected receiver FF02/2 open"])
    #expect(cable.closeCount == 1)
    #expect(backend.opened == ["/dev/hidraw5", "/dev/hidraw5"])
    expectOneOpenPerInterface(backend)  // the cable's handle was closed before the path was opened again
}

@Test func hidapiMonitorEnumeratesOnlyWhenPresenceChanges() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxReceiver())
    backend.state.withLock { $0.presence = ["a"] }
    let log = EventLog(monitor(backend).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    #expect(backend.enumerations == 1)
    let checks = backend.state.withLock { $0.presenceCalls }
    try await hidWaitUntil { backend.state.withLock { $0.presenceCalls } > checks + 5 }
    #expect(backend.enumerations == 1)                // no change: no enumeration
    backend.set([])
    backend.state.withLock { $0.presence = [] }
    try await hidWaitUntil { log.all.count == 2 }
    #expect(log.labels[1] == "gone receiver FF02/2")
    let after = backend.state.withLock { $0.presenceCalls }
    try await hidWaitUntil { backend.state.withLock { $0.presenceCalls } > after + 5 }
    #expect(backend.enumerations == 2)                // one change: one enumeration
}

@Test func hidapiMonitorDoesNotEnumerateDuringACableCall() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxCable())
    backend.state.withLock { $0.presence = ["cable"] }
    let log = EventLog(monitor(backend, openCable: true).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    guard case .connected(_, .cable(let cable)?) = log.all[0] else { Issue.record("no cable"); return }
    // Hold the fake write until we have actually observed four monitor polls.
    let release = DispatchSemaphore(value: 0)
    backend.handles[0].state.withLock { $0.sendFeatureGate = release }
    let call = Task { try await cable.setFeature(CableRequest.identity.bytes) }
    do {
        defer { release.signal() }
        try await hidWaitUntil { backend.handles[0].features.count == 1 }
        backend.state.withLock { $0.presence = ["cable", "receiver"] }
        let checks = backend.state.withLock { $0.presenceCalls }
        try await hidWaitUntil { backend.state.withLock { $0.presenceCalls } > checks + 3 }
        #expect(backend.enumerations == 1)
    }
    try await call.value
    try await hidWaitUntil { backend.enumerations == 2 }  // then once
}

// MARK: - Fix round 2: the presence gate never swallows an owed open

@Test func hidapiPresenceGateReceiverDeathReopensOnce() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxReceiver())
    backend.state.withLock { $0.presence = ["receiver"] }  // never changes: same instance path
    let log = EventLog(monitor(backend).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    backend.handles[0].script([.fail(after: .zero)])
    try await hidWaitUntil { log.all.count == 3 }
    #expect(log.labels == ["connected receiver FF02/2 open", "gone receiver FF02/2", "connected receiver FF02/2 open"])
    #expect(backend.opened.count == 2 && backend.enumerations == 2)
    // Parked after a second early death: no enumeration on every poll.
    backend.handles[1].script([.fail(after: .zero)])
    try await hidWaitUntil { log.all.count == 4 }
    let enumerations = backend.enumerations
    let checks = backend.state.withLock { $0.presenceCalls }
    try await hidWaitUntil { backend.state.withLock { $0.presenceCalls } > checks + 5 }
    #expect(backend.enumerations == enumerations)
    #expect(backend.opened.count == 2)
}

@Test func hidapiPresenceGateCableDoubleFailureReopensOnce() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxCable())
    backend.state.withLock { $0.presence = ["cable"] }
    let log = EventLog(monitor(backend, openCable: true).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    guard case .connected(_, .cable(let cable)?) = log.all[0] else { Issue.record("no cable"); return }
    backend.handles[0].state.withLock { $0.featureError = .hidIOFailed }
    await #expect(throws: IOKitError.hidIOFailed) { try await cable.getFeature() }
    await #expect(throws: IOKitError.hidIOFailed) { try await cable.getFeature() }
    try await hidWaitUntil { log.all.count == 3 }
    #expect(log.labels == ["connected cable FF00/1 open", "gone cable FF00/1", "connected cable FF00/1 open"])
    #expect(backend.opened.count == 2)
}

@Test func hidapiPresenceGateRetriesAPathStillClosing() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxCable("/dev/hidraw5"))
    backend.state.withLock { $0.presence = ["a"] }
    let log = EventLog(monitor(backend, openCable: true).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    backend.handles[0].state.withLock { $0.closeDelay = .milliseconds(200) }  // the old handle closes slowly
    // The receiver takes over the node; presence changes once, then stays.
    backend.set(HidDeviceEntry.linuxReceiver("/dev/hidraw5"))
    backend.state.withLock { $0.presence = ["b"] }
    try await hidWaitUntil { log.all.count == 3 }
    #expect(log.labels == ["connected cable FF00/1 open", "gone cable FF00/1", "connected receiver FF02/2 open"])
    #expect(backend.enumerations >= 3)  // enumerated again although presence stayed ["b"]
    expectOneOpenPerInterface(backend)
}

@Test func hidapiPresenceGateEnumeratesAnywayAfterFiveBusyPolls() async throws {
    let backend = FakeHidBackend()
    backend.set(HidDeviceEntry.linuxCable())
    backend.state.withLock { $0.presence = ["cable"] }
    let log = EventLog(monitor(backend, openCable: true).events())
    defer { log.stop() }
    try await hidWaitUntil { log.all.count == 1 }
    guard case .connected(_, .cable(let cable)?) = log.all[0] else { Issue.record("no cable"); return }
    backend.handles[0].state.withLock { $0.sendFeatureDelay = .seconds(2) }  // a call that hangs
    let call = Task { try? await cable.setFeature(CableRequest.identity.bytes) }
    try await hidWaitUntil { backend.handles[0].features.count == 1 }
    backend.state.withLock { $0.presence = ["cable", "receiver"] }
    let checks = backend.state.withLock { $0.presenceCalls }
    try await hidWaitUntil { backend.enumerations == 2 }
    #expect(backend.handles[0].state.withLock { $0.activeCalls } == 1)  // the call still hangs
    #expect(backend.state.withLock { $0.presenceCalls } >= checks + 6)  // after five skipped polls
    _ = await call.value
}
