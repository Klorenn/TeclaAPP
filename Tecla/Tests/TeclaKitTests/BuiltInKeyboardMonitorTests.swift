import Foundation
import Testing
@testable import TeclaKit

@Suite(.timeLimit(.minutes(1)))
struct BuiltInKeyboardMonitorTests {
    private func entry(_ interface: Int, pid: Int = 0x0253, bus: HidBus = .usb, usage: Int? = nil) -> HidDeviceEntry {
        HidDeviceEntry(path: "hid\(interface)", vendorID: 0x1532, productID: pid,
                       usagePage: 1, usage: usage ?? (interface == 2 ? 2 : 6), product: "Keyboard",
                       interfaceNumber: interface, bus: bus)
    }

    @Test func singleControlOnly() async throws {
        let backend = FakeHidBackend()
        let monitor = BuiltInKeyboardMonitor(backend: backend, interval: .milliseconds(10))
        backend.set([entry(2, pid: 0x0084)])
        var iter = monitor.events().makeAsyncIterator()
        try await hidWaitUntil { backend.enumerations >= 2 }
        #expect(backend.opened.isEmpty)
        let interfaces = [entry(0), entry(1), entry(2)]
        #expect(HidapiRecognizedKeyboardsFeed.interfaces(in: interfaces).isEmpty)
        backend.set(interfaces)
        guard case .found(let model, _) = await iter.next() else { Issue.record("missing Blade"); return }
        #expect(model.productID == 0x0253)
        #expect(backend.opened == ["hid2"])
        backend.set([])
        guard case .gone = await iter.next() else { Issue.record("expected removal"); return }
        #expect(backend.handles.first?.closeCount == 1)
        #expect(backend.violations.isEmpty)
    }

    @Test func laterBladeUsesTheMouseInterfaceWhateverItsNumber() async {
        let backend = FakeHidBackend()
        backend.set([
            entry(0, pid: 0x029F),
            entry(1, pid: 0x029F),
            entry(3, pid: 0x029F, usage: 2),
        ])
        var iter = BuiltInKeyboardMonitor(backend: backend).events().makeAsyncIterator()
        guard case .found(let model, _) = await iter.next() else { Issue.record("missing Blade 16"); return }
        #expect(model.productID == 0x029F)
        #expect(backend.opened == ["hid3"])
    }

    @Test func missingAmbiguousOrNonUSB() async {
        for entries in [[entry(0), entry(1)], [entry(2), entry(2)], [entry(2, bus: .bluetooth)]] {
            let backend = FakeHidBackend()
            backend.set(entries)
            var iter = BuiltInKeyboardMonitor(backend: backend).events().makeAsyncIterator()
            guard case .unusable(_, .noControlInterface, let listed) = await iter.next() else {
                Issue.record("expected rejected interface"); return
            }
            #expect(listed == entries)
            #expect(backend.opened.isEmpty)
        }
    }

    @Test func permissionRetryAndPresence() async throws {
        let backend = FakeHidBackend()
        backend.set([entry(2)])
        backend.state.withLock { $0.openErrors["hid2"] = .notPermitted; $0.presence = ["hid2"] }
        let monitor = BuiltInKeyboardMonitor(backend: backend, interval: .milliseconds(10))
        var iter = monitor.events().makeAsyncIterator()
        guard case .unusable(_, .notPermitted, _) = await iter.next() else { Issue.record("permission"); return }
        try await hidWaitUntil { backend.presenceCalls > 2 }
        #expect(backend.enumerations == 1)
        backend.state.withLock { $0.openErrors = [:] }
        monitor.recheck()
        guard case .found = await iter.next() else { Issue.record("retry"); return }
        backend.state.withLock { $0.presence = []; $0.entries = [] }
        guard case .gone = await iter.next() else { Issue.record("removal"); return }
        #expect(backend.enumerations == 3)
    }

    @Test func reopenAfterIOFailure() async {
        let backend = FakeHidBackend()
        backend.set([entry(2)])
        let monitor = BuiltInKeyboardMonitor(backend: backend, interval: .milliseconds(100))
        var iter = monitor.events().makeAsyncIterator()
        guard case .found(_, let link) = await iter.next() else { Issue.record("missing Blade"); return }
        backend.handles.first?.state.withLock { $0.featureError = .hidIOFailed }
        for _ in 0..<2 { _ = try? await link.receive() }
        guard case .gone = await iter.next() else { Issue.record("expected removal"); return }
        guard case .found = await iter.next() else { Issue.record("missing retry"); return }
        #expect(backend.opened.count == 2)
        #expect(backend.handles.first?.closeCount == 1)
        #expect(backend.violations.isEmpty)
    }

    @Test func packagedRule() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("desktop/linux/70-tecla.rules")
        let rule = try String(contentsOf: url, encoding: .utf8)
        #expect(rule == LinuxUdevRule.text)
        #expect(rule.contains("0252|0253|0255|0256|0259|0268|026a"))
        #expect(rule.contains("0205|") && rule.contains("|029f|") && rule.contains("|02e1"))
        #expect(rule.contains(#"ATTRS{bInterfaceProtocol}=="02", TAG+="uaccess""#))
        #expect(!rule.contains("bInterfaceNumber"))
    }
}
