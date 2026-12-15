#if canImport(CHidapi) && !canImport(Darwin)
import CHidapi
import Foundation
import Synchronization

/// The real hidapi (Linux: hidraw; Windows: the HID class driver). Only `shared` exists, so
/// `hid_init` runs once, before any other hidapi call. `hid_error` texts are for logs only and
/// are not read here: failures become `IOKitError.hidOpenFailed`, `.hidIOFailed` or
/// `.notPermitted`.
///
/// `hid_init`, `hid_enumerate` and `hid_open_path` share hidapi's global error string, which
/// hidapi does not lock: they run one at a time under `globalCalls` (two monitors, or a monitor
/// and `listMatching`, may call them at once). Calls on an open device use only its own state.
public final class HidapiBackend: HidBackend {
    public static let shared = HidapiBackend()

    /// `hid_init` succeeded (on Windows it fails if hid.dll or cfgmgr32.dll cannot be loaded).
    private let started: Bool
    private let globalCalls = Mutex(())

    private init() {
        started = hid_init() == 0
    }

    /// The entries of the VID:PID pairs in `DeviceMatching.criteria` (the receiver and the
    /// cable); nothing else is listed.
    public func enumerate() throws -> [HidDeviceEntry] {
        guard started else { throw IOKitError.hidOpenFailed }
        var ids: [(vendorID: Int, productID: Int)] = []
        for criterion in DeviceMatching.criteria
        where !ids.contains(where: { $0 == (criterion.vendorID, criterion.productID) }) {
            ids.append((criterion.vendorID, criterion.productID))
        }
        return enumerate(ids)
    }

    public func enumerate(vendorID: Int, productIDs: Set<Int>) throws -> [HidDeviceEntry] {
        guard started else { throw IOKitError.hidOpenFailed }
        return enumerate(productIDs.sorted().map { (vendorID, $0) })
    }

    private func enumerate(_ ids: [(vendorID: Int, productID: Int)]) -> [HidDeviceEntry] {
        var entries: [HidDeviceEntry] = []
        globalCalls.withLock { _ in
            for id in ids {
                // NULL is also "none found".
                guard let vendor = UInt16(exactly: id.vendorID), vendor != 0,
                      let product = UInt16(exactly: id.productID), product != 0,
                      let list = hid_enumerate(vendor, product) else { continue }
                defer { hid_free_enumeration(list) }
                entries += Self.entries(list)
            }
        }
        return entries
    }

    /// Every HID entry whose VID:PID is not one of `enumerate()`'s.
    ///
    /// - Linux: `hid_enumerate(0, 0)`, which reads udev and sysfs only (see `presence()`), in one
    ///   call under `globalCalls`; the receiver's and the cable's entries are dropped here.
    /// - Windows: `hid_enumerate(0, 0)` would ask every HID device for its strings, the receiver
    ///   and the cable included, even during a cable call (which the monitor avoids). So the
    ///   interfaces come from `tecla_hid_interface_list` (configuration manager only) and each is
    ///   described by `tecla_hid_device_info` as `hid_enumerate` would, one interface per turn of
    ///   `globalCalls` (the monitor's calls wait for one interface at most, never for the whole
    ///   list); the receiver and the cable are opened with no access rights and asked for their
    ///   attributes only, as the monitor's own `hid_enumerate` already does, and skipped.
    /// Opening "with no access rights" cannot read or write reports, and nothing is ever opened
    /// for use. Handles already open (the transports') are not touched on either system.
    public func enumerateOthers() throws -> [HidDeviceEntry] {
        guard started else { throw IOKitError.hidOpenFailed }
        var skip: [UInt16] = BladeCatalog.models.flatMap {
            [UInt16(BladeCatalog.vendorID), UInt16($0.productID)]
        }
        for criterion in DeviceMatching.criteria {
            let pair = [UInt16(criterion.vendorID), UInt16(criterion.productID)]
            if !stride(from: 0, to: skip.count, by: 2).contains(where: { Array(skip[$0...$0 + 1]) == pair }) {
                skip += pair
            }
        }
        #if os(Windows)
        guard let list = globalCalls.withLock({ _ in tecla_hid_interface_list() }) else { throw IOKitError.hidIOFailed }
        defer { tecla_hid_free(list) }
        var entries: [HidDeviceEntry] = []
        var cursor = list
        while cursor.pointee != 0 {
            var length = 0
            while cursor[length] != 0 { length += 1 }
            let path = UnsafePointer(cursor)
            globalCalls.withLock { _ in
                guard let info = tecla_hid_device_info(path, skip, Int32(skip.count / 2)) else { return }
                defer { hid_free_enumeration(info) }
                entries += Self.entries(info)
            }
            cursor += length + 1
        }
        return entries
        #else
        let all: [HidDeviceEntry] = globalCalls.withLock { _ in
            guard let list = hid_enumerate(0, 0) else { return [] }
            defer { hid_free_enumeration(list) }
            return Self.entries(list)
        }
        return all.filter { entry in
            !stride(from: 0, to: skip.count, by: 2).contains {
                Int(skip[$0]) == entry.vendorID && Int(skip[$0 + 1]) == entry.productID
            }
        }
        #endif
    }

    /// The entries of one `hid_enumerate` list.
    private static func entries(_ list: UnsafeMutablePointer<hid_device_info>) -> [HidDeviceEntry] {
        var entries: [HidDeviceEntry] = []
        var next: UnsafeMutablePointer<hid_device_info>? = list
        while let info = next?.pointee {
            if let path = info.path {
                entries.append(HidDeviceEntry(
                    path: String(cString: path), vendorID: Int(info.vendor_id), productID: Int(info.product_id),
                    usagePage: Int(info.usage_page), usage: Int(info.usage),
                    product: Self.string(info.product_string), interfaceNumber: Int(info.interface_number),
                    bus: bus(info.bus_type)))
            }
            next = info.next
        }
        return entries
    }

    private static func bus(_ type: hid_bus_type) -> HidBus {
        switch type {
        case HID_API_BUS_USB: .usb
        case HID_API_BUS_BLUETOOTH: .bluetooth
        case HID_API_BUS_I2C: .i2c
        case HID_API_BUS_SPI: .spi
        default: .unknown
        }
    }

    public func open(path: String) throws -> any HidHandle {
        guard started else { throw IOKitError.hidOpenFailed }
        guard let device = globalCalls.withLock({ _ in hid_open_path(path) }) else {
            #if os(Linux)
            // hidapi's own cleanup may change errno after open(2) fails, so ask again: a hidraw
            // node without the udev rule is not readable and writable by this user.
            if access(path, R_OK | W_OK) != 0, errno == EACCES || errno == EPERM {
                throw IOKitError.notPermitted
            }
            #endif
            throw IOKitError.hidOpenFailed
        }
        return HidapiHandle(device)
    }

    /// Windows: the paths of the receivers and cables among the HID device interfaces present,
    /// from the configuration manager only (`tecla_hid_interface_list` in hidapi_shim.c), which
    /// sends nothing to the devices; `hid_enumerate` there opens every HID interface and asks
    /// the matching ones for their strings. Linux: `nil`, because `hid_enumerate` reads only
    /// udev and sysfs (`linux/hid.c`: `udev_enumerate_scan_devices`, `parse_uevent_info` on the
    /// sysfs `uevent`, `get_hid_report_descriptor_from_sysfs`), never the device.
    public func presence() -> [String]? {
        presence(DeviceMatching.criteria.map { ($0.vendorID, $0.productID) })
    }

    public func presence(vendorID: Int, productIDs: Set<Int>) -> [String]? {
        presence(productIDs.map { (vendorID, $0) })
    }

    private func presence(_ pairs: [(vendorID: Int, productID: Int)]) -> [String]? {
        #if os(Windows)
        guard started, let list = globalCalls.withLock({ _ in tecla_hid_interface_list() }) else { return nil }
        defer { tecla_hid_free(list) }
        let ids = pairs.map { criterion -> String in
            func hex(_ value: Int) -> String {
                let digits = String(value, radix: 16)
                return String(repeating: "0", count: max(0, 4 - digits.count)) + digits
            }
            return "vid_" + hex(criterion.vendorID) + "&pid_" + hex(criterion.productID)
        }
        var paths: [String] = []
        var cursor = list
        while cursor.pointee != 0 {
            var length = 0
            while cursor[length] != 0 { length += 1 }
            let path = Self.string(cursor)
            if ids.contains(where: { path.lowercased().contains($0) }) { paths.append(path) }
            cursor += length + 1
        }
        return paths.sorted()
        #else
        return nil
        #endif
    }

    /// A `wchar_t` string from hidapi: UTF-32 on Linux, UTF-16 on Windows (`wchar_t` is not
    /// named, so the same code reads both).
    private static func string<Unit: BinaryInteger>(_ wide: UnsafeMutablePointer<Unit>?) -> String {
        guard let wide else { return "" }
        var units: [UInt32] = []
        var cursor = wide
        while cursor.pointee != 0 {
            units.append(UInt32(truncatingIfNeeded: cursor.pointee))
            cursor += 1
        }
        if MemoryLayout<Unit>.size == 2 {
            return String(decoding: units.map { UInt16(truncatingIfNeeded: $0) }, as: UTF16.self)
        }
        return String(decoding: units, as: UTF32.self)
    }
}

extension HidapiDeviceMonitor {
    /// The monitor over the real hidapi, as `IOKitDeviceMonitor(openCable:)` on the Mac.
    public convenience init(openCable: Bool = false) {
        self.init(openCable: openCable, backend: HidapiBackend.shared)
    }

    /// Matching interfaces present now, receivers first. Opens nothing.
    public static func listMatching() -> [DeviceInfo] {
        listMatching(backend: HidapiBackend.shared)
    }
}

/// One `hid_device`. The transports keep hidapi's rules (see `HidHandle`); `closed` only makes a
/// second `close()` harmless and refuses calls after it.
///
/// `@unchecked Sendable`: `device` never changes, and the transports never use it from two
/// threads in a way hidapi forbids.
private final class HidapiHandle: HidHandle, @unchecked Sendable {
    private let device: OpaquePointer
    private let closed = Atomic(false)
    /// The one buffer every `hid_write` uses, for the handle's whole life. On Windows `hid_write`
    /// gives up after 1 s with `WriteFile` still pending over the buffer it was given (when the
    /// report is not shorter than the collection's), and a Swift array would be freed on return.
    /// Freed only once no write can be pending (see `close()`).
    private let writeBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 20)
    private let writeFailed = Atomic(false)

    init(_ device: OpaquePointer) {
        self.device = device
        writeBuffer.initialize(repeating: 0, count: 20)
    }

    func sendFeature(_ bytes: [UInt8]) throws {
        guard !closed.load(ordering: .acquiring) else { throw IOKitError.notOpen }
        guard !bytes.isEmpty, bytes.count <= FeatureReport.length else { throw IOKitError.badArgument }
        let result = bytes.withUnsafeBufferPointer { hid_send_feature_report(device, $0.baseAddress, $0.count) }
        guard result >= 0 else { throw IOKitError.hidIOFailed }
    }

    func getFeature(reportID: UInt8, length: Int) throws -> [UInt8] {
        guard !closed.load(ordering: .acquiring) else { throw IOKitError.notOpen }
        guard length > 0, length <= FeatureReport.length else { throw IOKitError.badArgument }
        var buffer = [UInt8](repeating: 0, count: length)
        buffer[0] = reportID
        let result = buffer.withUnsafeMutableBufferPointer { hid_get_feature_report(device, $0.baseAddress, $0.count) }
        guard result >= 0 else { throw IOKitError.hidIOFailed }
        return Array(buffer.prefix(Int(result)))
    }

    func write(_ bytes: [UInt8]) throws {
        guard !closed.load(ordering: .acquiring) else { throw IOKitError.notOpen }
        guard bytes.count == 20 else { throw IOKitError.badArgument }
        guard !writeFailed.load(ordering: .acquiring) else { throw IOKitError.hidIOFailed }
        bytes.withUnsafeBufferPointer { writeBuffer.update(from: $0.baseAddress!, count: 20) }
        guard hid_write(device, writeBuffer, 20) >= 0 else {
            writeFailed.store(true, ordering: .releasing)
            throw IOKitError.hidIOFailed
        }
    }

    func read(timeoutMs: Int) throws -> [UInt8]? {
        guard !closed.load(ordering: .acquiring) else { throw IOKitError.notOpen }
        var buffer = [UInt8](repeating: 0, count: InputReport.bufferSize)
        #if os(Linux)
        // hidapi's `poll()` is not restarted after EINTR: a signal reaching this thread would
        // look like a dead device (spurious `disconnected`). Signals stay blocked for the call
        // and are delivered when it returns (or to another thread).
        var all = sigset_t()
        var previous = sigset_t()
        sigfillset(&all)
        pthread_sigmask(SIG_BLOCK, &all, &previous)
        defer { pthread_sigmask(SIG_SETMASK, &previous, nil) }
        #endif
        let result = buffer.withUnsafeMutableBufferPointer {
            hid_read_timeout(device, $0.baseAddress, $0.count, Int32(clamping: timeoutMs))
        }
        guard result >= 0 else { throw IOKitError.hidIOFailed }
        return result == 0 ? nil : Array(buffer.prefix(Int(result)))
    }

    func close() {
        guard !closed.exchange(true, ordering: .acquiringAndReleasing) else { return }
        #if os(Windows)
        // A failed `hid_write` may have left `WriteFile` pending on hidapi's own OVERLAPPED;
        // `hid_close` would free it under the request. If it is still pending after the cancel
        // and 2 s, the device and the buffer are leaked on purpose (never freed under it).
        if writeFailed.load(ordering: .acquiring), tecla_hid_cancel_write(device) == 0 { return }
        writeBuffer.deallocate()
        #else
        // Linux's `hid_write` is a plain write(2): nothing stays pending.
        writeBuffer.deallocate()
        #endif
        hid_close(device)
    }
}
#endif
