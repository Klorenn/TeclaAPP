# Building a native macOS (Swift/SwiftUI) app to detect, configure and read battery from third-party keyboards (Compx 0x3554:0xFA09, vendor page 0xFF02 / 0xFF04)

Scope note: research only. No HID device was opened or queried on this machine. Apple Developer Forums returned HTTP 429 for several threads, so some forum points below come from search-result snippets and are marked that way.

## 1. IOKit IOHIDManager vs CoreHID: which to use, and the exact APIs

### Takeaway
Both work on macOS 15+ (so on macOS 26). Apple DTS recommends CoreHID for new code: it is an actor-based Swift API with async streams for plug/unplug and input reports, plus `dispatchSetReportRequest` / `dispatchGetReportRequest`. IOKit `IOHIDManager`/`IOHIDDevice` has far more open-source examples, and it has a known workaround for the BLE quirk where vendor output reports fail. A sensible design is a small `Transport` protocol with a CoreHID implementation first and an IOKit fallback. Keep an IOKit path ready for Bluetooth, where the documented workaround (`IOHIDDeviceSetValue` on the output element) exists only for IOKit.

### Cited Findings
**CoreHID (macOS 15.0+)**
- `HIDDeviceClient` is declared as `actor HIDDeviceClient`, available from macOS 15.0. It is "a connection to one HID device on the system" and is created from a `HIDDeviceClient.DeviceReference` received from a `HIDDeviceManager`. It works for USB, Bluetooth, built-in and virtual (`HIDVirtualDevice`) peripherals. — [Apple: HIDDeviceClient](https://developer.apple.com/documentation/corehid/hiddeviceclient.md)
- Exact `HIDDeviceClient` signatures — [Apple: HIDDeviceClient](https://developer.apple.com/documentation/corehid/hiddeviceclient.md):
  - `init?(deviceReference: HIDDeviceClient.DeviceReference)`
  - `func dispatchSetReportRequest(type: HIDReportType, id: HIDReportID?, data: Data, timeout: Duration?) async throws`
  - `func dispatchGetReportRequest(type: HIDReportType, id: HIDReportID?, timeout: Duration?) async throws -> Data`
  - `func seizeDevice() throws` ("Attempt to obtain the device so that this client is the only active client")
  - `func monitorNotifications(reportIDsToMonitor: [ClosedRange<HIDReportID>], elementsToMonitor: [HIDElement]) -> AsyncThrowingStream<HIDDeviceClient.Notification, any Error>`
  - `func updateElements([any HIDElementUpdate], timeout: Duration?) async -> HIDElementUpdateResult`
  - Properties: `descriptor: Data` (the raw report descriptor), `deviceUsages: [HIDUsage]`, `primaryUsage`, `vendorID: UInt32`, `productID: UInt32`, `transport: HIDDeviceTransport?`, `manufacturer`, `product`, `serialNumber`, `uniqueID`, `locationID`, `elements`, and a `subscript(String)` for raw properties.
- Discovery pattern: build `HIDDeviceManager.DeviceMatchingCriteria`, create `HIDDeviceManager()`, then `for try await notification in await manager.monitorNotifications(matchingCriteria: [criteria])`, handling `.deviceMatched(let deviceReference)` and `.deviceRemoved(let deviceReference)`. "Notifications arrive immediately for connected devices, and later when newly connected matching devices appear." The full criteria initializer is `init(primaryUsage:deviceUsages:vendorID:productID:transport:product:manufacturer:modelNumber:versionNumber:serialNumber:uniqueID:locationID:localizationCode:isBuiltIn:extraProperties:)`. — [Apple: Communicating with human interface devices](https://developer.apple.com/documentation/corehid/communicatingwithhiddevices.md)
- Input reports: iterate `client.monitorNotifications(reportIDsToMonitor: [HIDReportID.allReports], elementsToMonitor: [])` and handle `.inputReport(let reportID, let reportData, let timestamp)`, `.deviceSeized`, `.deviceUnseized` and `.deviceRemoved`. Get report: `try await client.dispatchGetReportRequest(type: .input, id: HIDReportID(rawValue: 1))`. — [Apple: Communicating with HID devices](https://developer.apple.com/documentation/corehid/communicatingwithhiddevices.md)
- Apple's article warns: "Interacting with certain HIDs, such as keyboards, require user approval." — [Apple: Communicating with HID devices](https://developer.apple.com/documentation/corehid/communicatingwithhiddevices.md)
- Apple DTS (Kevin Elliott), on a vendor-defined device: "The modern API for this is actually 'CoreHID,' which I what I'd recommend building on." — [Apple Developer Forums thread 804793](https://developer.apple.com/forums/thread/804793)
- CoreHID migration pitfalls (Logitech G600 vendor page 0xFF80, report 0x80) — [Apple Developer Forums thread 775577](https://developer.apple.com/forums/thread/775577):
  - The poster's `monitorNotifications(reportIDsToMonitor: [], elementsToMonitor: [])` delivered no vendor reports.
  - `dispatchGetReportRequest(type: .input, id: 0x80)` failed with `0xE0005000`. DTS decoded this as `kUSBHostReturnPipeStalled`: the device STALLs an active GET_REPORT. DTS: "if you send a particular command to a device and the device chokes, the only choices are 'fix the hardware' or 'don't do that'."
  - IOKit input-report callbacks "don't generate device commands", which is why the IOKit version never hit the stall.
  - The poster's workaround was element updates.
  - The bundled app needed Input Monitoring on first run.
- Other CoreHID issues reported on the forums (resolution not visible to me): an `EXC_BREAKPOINT` crash when calling `HIDDeviceManager()`/`monitorNotifications` from a top-level `main.swift` in a Swift package ([thread 773529](https://developer.apple.com/forums/thread/773529)), and "Unable to connect to any HID device using Core HID" from a command-line utility ([thread 773658](https://developer.apple.com/forums/thread/773658?answerId=823802022)). — search snippets only

**IOKit IOHIDManager / IOHIDDevice (all macOS versions)**
- hidapi's macOS backend shows the proven IOKit pattern — [hidapi mac/hid.c (node-hid 3.3.0 copy)](https://cdn.jsdelivr.net/npm/node-hid@3.3.0/hidapi/mac/hid.c):
  - It opens with `IOHIDDeviceOpen(dev->device_handle, dev->open_options)`.
  - It registers `IOHIDDeviceRegisterInputReportCallback(dev->device_handle, dev->input_report_buf, dev->max_input_report_len, &hid_report_callback, dev)`.
  - It schedules the device on a dedicated thread's run loop with `IOHIDDeviceScheduleWithRunLoop` and `CFRunLoopRunInMode`.
  - It writes with `IOHIDDeviceSetReport(dev->device_handle, type, report_id, data_to_send, length_to_send)`, using `kIOHIDReportTypeOutput` for `hid_write` and `kIOHIDReportTypeFeature` for `hid_send_feature_report`. The first byte is the report ID, and it is stripped only when it is 0 ("Not using numbered Reports. Don't send the report number").
  - It enumerates every top-level collection through `kIOHIDDeviceUsagePairsKey`, in addition to `kIOHIDPrimaryUsagePageKey`/`kIOHIDPrimaryUsageKey`, and creates one entry per usage pair.
- Lazy Mouse, a Swift HID++ menu bar app for the MX Master 3S over BLE, uses IOKit, not CoreHID or CoreBluetooth — [RRY/lazy-mouse README](https://github.com/RRY/lazy-mouse):
  - "`IOHIDManagerSetDeviceMatching` on the usage page therefore does **not** find the device". It matches on VID/PID and then finds the vendor collection (0xFF43/0x0202) through its elements.
  - Over BLE, "`IOHIDDeviceSetReport` sends nothing". "The only thing that works is IOHIDDeviceSetValue on the 19-byte output array element of the vendor collection."
  - Input arrives through `IOHIDDeviceRegisterInputReportCallback`.
  - Matching and removal callbacks re-adopt the new `IOHIDDevice` on reconnect.
  - HID access runs on its own worker thread with its own job queue, because "nested `CFRunLoopPerformBlock` jobs can corrupt" request/response pairing.
- Wine's bug analysis: `IOHIDManagerOpen()` fails with `kIOReturnNotPermitted` because it "actually tries to 'open' every matching device, including keyboards, which need Input Monitoring." — [WineHQ bug list](https://list.winehq.org/mailman3/hyperkitty/list/wine-bugs@winehq.org/thread/U2IK7D6RLDG2EE6LNJHB5VPJ3H67GZ74) (search snippet)

### Inferences
- **Recommendation for this project (macOS 26, personal use).** Start with CoreHID for the USB wired and 2.4G dongle paths. It is Swift-native, its async streams fit SwiftUI `@Observable` models, and Apple DTS endorses it. Hide it behind a protocol such as `KeyboardTransport { func send(_ cmd: Data) async throws; var inputReports: AsyncStream<Data> }`. Keep an IOKit implementation ready for (a) Bluetooth, where the `IOHIDDeviceSetValue` workaround is documented only for IOKit, and (b) any CoreHID bug.
- **CoreHID matching criteria for the dongle.** Use `vendorID: 0x3554, productID: 0xFA09` and `deviceUsages: [vendor page 0xFF02 usage 2]`, or match on VID/PID only and then check `client.deviceUsages`. I did not verify the exact Swift spelling of a vendor-defined `HIDUsage` (for example an `init(page:usage:)`). Check it in Xcode before writing code. Notifications must use `[HIDReportID.allReports]` (or `[HIDReportID(rawValue: 0x13)!...HIDReportID(rawValue: 0x13)!]`), not `[]`. The 775577 poster's `[]` probably explains part of their "no reports" symptom (inference).
- **Avoid polling GET_REPORT on input reports.** Cheap firmware often STALLs it (see 775577). Rely on interrupt-IN input reports, and use GET_FEATURE only for feature report 0x06, which the device declares.
- **IOKit pattern for the dongle.**
  - Call `IOHIDManagerCreate`, then `IOHIDManagerSetDeviceMatchingMultiple` with two dictionaries: `{VendorID 0x3554, ProductID 0xFA09, DeviceUsagePage 0xFF02, DeviceUsage 2}` and `{…, DeviceUsagePage 0xFF04, DeviceUsage 2}`.
  - Register `IOHIDManagerRegisterDeviceMatchingCallback` and `IOHIDManagerRegisterDeviceRemovalCallback`, then call `IOHIDManagerScheduleWithRunLoop`.
  - Do **not** call `IOHIDManagerOpen`. Call `IOHIDDeviceOpen(device, kIOHIDOptionsTypeNone)` only on the vendor `IOHIDDevice`.
  - Send with `IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0x13, buf, len)` and `IOHIDDeviceSetReport(dev, kIOHIDReportTypeFeature, 0x06, buf, len)`. Following hidapi, buffers for numbered reports start with the report ID byte.
  - If usage-page matching fails, as Lazy Mouse saw over BLE, fall back to VID/PID matching plus inspection of `kIOHIDDeviceUsagePairsKey`.
- **Report sizes.** The protocol notes say "19-byte reports with ID 0x13". Lazy Mouse's HID++ long report has the same shape: ID 0x11 with a 19-byte body. Check whether the 19 bytes include the ID by reading `kIOHIDMaxOutputReportSizeKey` or `client.descriptor`. With IOKit the buffer usually includes the ID, and with WebHID it does not (inference from the APIs).

### Gaps
- I found no explicit Apple statement on whether CoreHID's `dispatchSetReportRequest(type:id:data:)` expects `data` with or without the leading report-ID byte. Test both on the device, or check the forum and the header comments in Xcode.
- I found no source confirming that the CoreHID crash and CLI issues (threads 773529/773658) are fixed in macOS 15.x or 26.x.
- The exact `HIDUsage` enum case for vendor-defined pages was not verified.

## 2. Permissions: Input Monitoring (TCC ListenEvent), App Sandbox entitlements, hardened runtime, signing

### Takeaway
Expect to need Input Monitoring. Apple DTS says it is required for devices the system "directly understands" (keyboards, mice). Developers report that even vendor FF00 interfaces on an input device opened only after it was granted, and Lazy Mouse requires it. Request it explicitly with `IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)`. For personal, non-App-Store use, skip the App Sandbox; if you do sandbox, the entitlement is `com.apple.security.device.usb` (the old `…device.hid` is deprecated). Sign with a stable identity (Developer ID or a self-signed cert, not a fresh ad-hoc signature on every build), because the TCC grant is tied to the code signature's designated requirement.

### Cited Findings
- Apple DTS: "We require 'Input Monitoring' for anything that the system itself 'directly' understands (keyboard, mice, etc) but I think you could avoid that requirement with the right device type." In that thread the vendor device could send feature reports (`IOHIDDeviceSetReport` returned 0), but `IOHIDDeviceRegisterInputReportCallback` never fired. DTS suspected missing Input Monitoring. — [Apple Developer Forums 804793](https://developer.apple.com/forums/thread/804793)
- A developer working with Magic Mouse vendor interfaces (FF00 usage pairs) reported they opened only after Input Monitoring was granted: "All open successfully after Input Monitoring is granted." — [Apple Developer Forums 852054](https://developer.apple.com/forums/thread/852054) (search snippet; page returned 429)
- Lazy Mouse: without Input Monitoring "`IOHIDManagerOpen` fails with `kIOReturnNotPermitted`". The README also notes that macOS ties the Input Monitoring grant to the app's designated requirement. That is why `build-app.sh` signs with Developer ID or a stable self-signed certificate, falling back to ad-hoc. — [RRY/lazy-mouse](https://github.com/RRY/lazy-mouse)
- A TCC denial on `IOHIDDeviceOpen` names the requirement: "System Settings > Privacy & Security > Input Monitoring". — [search snippet: Apple Developer Forums 724608](https://developer.apple.com/forums/thread/724608)
- The API for prompting and registering in the Input Monitoring list is `IOHIDRequestAccess()`. DTS: "It's not documented in the class reference, but the session 'Advances in macOS Security for WWDC 2019' covers it fairly well." DTS also notes "'Accessibility' basically grants event posting and listening, while 'Input Monitoring' only grants listening", and that an "entitlement" for Input Monitoring "is an LLM hallucination that doesn't exist." — [Apple Developer Forums 828052](https://developer.apple.com/forums/thread/828052?page=1)
- Reported quirks: `IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)` can keep returning denied even after the user grants access ([thread 809431](https://developer.apple.com/forums/thread/809431), snippet). The grant state can look stale until the app restarts ([thread 696673](https://developer.apple.com/forums/thread/696673), snippet). An app that already has Accessibility is not prompted for Input Monitoring ([thread 122492](https://developer.apple.com/forums/thread/122492), snippet). Input Monitoring began with Catalina / WWDC19 session 701 ([WWDC19 701](https://developer.apple.com/videos/play/wwdc2019/701); [mackuba notes](https://mackuba.eu/notes/wwdc19/advances-in-macos-security/)).
- Apple DTS (snippet): for HID devices "there is an old school com.apple.security.device.hid entitlement, but it's been deprecated in favour of com.apple.security.device.usb" (App Sandbox). Another thread says the IORegistry, and so device enumeration, is readable by all sandboxed apps even without the USB entitlement. — [Apple Developer Forums 127670](https://developer.apple.com/forums/thread/127670); [search summary of related threads](https://developer.apple.com/forums/thread/65780) (snippets; pages returned 429)
- An Electron/hidapi app hit `kIOReturnNotPermitted` (0xe00002e2) on `IOHIDDeviceOpen` despite having Input Monitoring. The hidapi maintainer guessed a container/sandbox cause ("only an assumption"). — [libusb/hidapi discussion 489](https://github.com/libusb/hidapi/discussions/489)
- A root daemon registered with `SMAppService` got `kIOReturnNotPermitted` for exclusive keyboard HID capture where an `SMJobBless` helper had worked. — [Apple Developer Forums 795686](https://developer.apple.com/forums/thread/795686) (search snippet)

### Inferences
- **2.4G dongle and wired USB.** Each USB HID interface becomes its own `IOHIDDevice`, so the 0xFF02/0xFF04 vendor interface is a separate service from the boot-keyboard interface. Opening only that service might not need Input Monitoring. Field reports (852054, 804793, Lazy Mouse) show input reports and opens failing without it on input-class devices, so design as if it is required. On first launch, call `IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)` and show onboarding that links to `x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent`. The URL scheme is a common convention that I did not verify for macOS 26.
- **Bluetooth.** One BLE HID device usually exposes the keyboard collection and the vendor collection on the same `IOHIDDevice` (Lazy Mouse had to find the vendor collection through elements). Input Monitoring is therefore almost certainly required there.
- **Personal use.** Run unsandboxed, with hardened runtime optional. Sign with "Apple Development" or a self-signed code-signing certificate so the TCC grant survives rebuilds. Ad-hoc signing (`-`) changes the designated requirement on every build, so Input Monitoring has to be re-granted each time (per Lazy Mouse's explanation). Notarization only matters if you distribute to other Macs.
- **Running from Xcode.** TCC attributes the grant to the built `.app` bundle. A bare CLI binary may never prompt (see the "prompt only shown … from a test application with a bundle" snippet in [thread 795686 search results](https://developer.apple.com/forums/thread/795686)).

### Gaps
- No official Apple document states which HID usage pages are gated by `kTCCServiceListenEvent`. The behavior for a vendor-only USB interface (0xFF02) on a keyboard composite device is unconfirmed and needs testing on the target Mac.
- I did not confirm whether the Hardened Runtime has any HID- or USB-specific resource-access entitlement. I believe it does not, but I found no source.
- Whether CoreHID needs any entitlement for `HIDDeviceClient` (beyond `com.apple.developer.hid.virtual.device` for virtual devices) was not verified.

## 3. Exclusive vs non-exclusive open (kIOHIDOptionsTypeSeizeDevice)

### Takeaway
Always open the vendor collection non-exclusively: `kIOHIDOptionsTypeNone` in IOKit, and never call CoreHID `seizeDevice()`. Seizing takes the device away from every other client, including the system's keyboard event path when the collection shares an `IOHIDDevice` with the keyboard (typical over Bluetooth). hidapi defaults to seize mode on macOS, which is a common trap.

### Cited Findings
- In hidapi's macOS backend, `hid_init()` calls `hid_darwin_set_open_exclusive(1); /* Backward compatibility */`, which sets `device_open_options = kIOHIDOptionsTypeSeizeDevice`. Passing 0 selects `kIOHIDOptionsTypeNone`. — [hidapi mac/hid.c](https://cdn.jsdelivr.net/npm/node-hid@3.3.0/hidapi/mac/hid.c)
- CoreHID `seizeDevice()`: "Attempt to obtain the device so that this client is the only active client". Other clients receive `.deviceSeized` and `.deviceUnseized` notifications. — [Apple: HIDDeviceClient](https://developer.apple.com/documentation/corehid/hiddeviceclient.md); [Apple: Communicating with HID devices](https://developer.apple.com/documentation/corehid/communicatingwithhiddevices.md)
- Exclusive keyboard capture is a privileged operation. A root `SMAppService` daemon got `kIOReturnNotPermitted` trying it. — [Apple Developer Forums 795686](https://developer.apple.com/forums/thread/795686) (snippet)

### Inferences
- With hidapi (C, Rust `hidapi` crate or node-hid), call `hid_darwin_set_open_exclusive(0)` after `hid_init()` and before `hid_open_path`. Otherwise you seize the device. Over USB this only hurts the vendor interface. Over BLE, where all collections share one service, it would likely stop typing.
- Handle `.deviceSeized`/`.deviceUnseized` in CoreHID, or open failures in IOKit, gracefully. The vendor's own software or the browser (WebHID) may hold the device at the same time.

### Gaps
- I found no first-party test of non-exclusive vendor-collection access while the same keyboard types normally over BLE on macOS 26. It is very likely fine, but unverified.

## 4. Bluetooth keyboards: battery and vendor reports over BLE

### Takeaway
macOS reads the standard BLE Battery Service (0x180F / Battery Level 0x2A19) of bonded HOGP keyboards itself. The value appears in the Bluetooth menu and settings, sometimes as `BatteryPercent` in the IORegistry, and internally as an "Accessory Source" power source tracked by the private BatteryCenter. There is no clean public API for third-party keyboards. Practical options, in order:
1. The keyboard's own vendor battery command over the vendor HID collection. This is the same code path as the 2.4G dongle, if the firmware exposes the vendor collection over BLE.
2. Read the `BatteryPercent` IORegistry property when it exists.
3. Treat BLE battery as unavailable.

Vendor HID reports do work over BLE on macOS through `IOHIDDevice`, with quirks: `SetReport` can silently fail, while `IOHIDDeviceSetValue` on the output element works. CoreBluetooth is "not a way in" for HID devices.

### Cited Findings
- Command-line battery scripts read `BatteryPercent` from the `AppleDeviceManagementHIDEventService` class (older guides use `AppleBluetoothHIDKeyboard`). `ioreg -r -l -k "BatteryPercent"` lists every service that has the key. A `LowBatteryNotificationPercentage` key sits next to it (value 2 on a Magic Keyboard). — [mbierman gist](https://gist.github.com/mbierman/891720f9de76460b73aea08373c0e212); [DEV: macOS quirks, Bluetooth device battery low](https://dev.to/aromig/macos-quirks-bluetooth-device-battery-low-dkm); [OSXDaily 2014](https://osxdaily.com/2014/05/18/how-to-check-bluetooth-keyboard-battery-levels-from-the-command-line-on-mac-os-x); [Apple Community 254266622](https://discussions.apple.com/thread/254266622)
- macOS uses the BLE Battery Service's Battery Level characteristic to show battery for BLE accessories such as keyboards. For split keyboards it shows only the primary half. — [codyd51/Mighty-Mitts](https://github.com/codyd51/Mighty-Mitts)
- Nordic forum reports say macOS subscribes to the battery service of BLE HID devices, and that display depends on bonding. HOGP itself requires bonding. — [Nordic DevZone 92015](https://devzone.nordicsemi.com/f/nordic-q-a/92015/how-can-i-display-the-bluetooth-hid-mouse-battery-level-status-icon-next-to-device-name-in-mac-os-bluetooth-preferences-list); [HOGP spec](https://files.bluetooth.com/download/hid-over-gatt-profile)
- Third-party support is inconsistent. A Keychron K2V2 does not report battery to macOS, and a Keychron that shows battery in the Bluetooth menu still does not appear in the Batteries widget. — [Apple Community 256018977](https://discussions-kr-prz.apple.com/thread/256018977); [Apple Community 255905577](https://discussions.apple.com/thread/255905577)
- Eclectic Light (June 2024): wireless keyboards appear as power-source records of Type "Accessory Source" with Accessory Category Keyboard, Current Capacity, Max Capacity, Is Charging and Transport Type Bluetooth. They are polled "typically every 2-5 seconds" and logged under `com.apple.BatteryCenter`, which is "part of Apple's Private Frameworks". — [Eclectic Light](https://eclecticlight.co/2024/06/21/how-macos-keeps-an-eye-on-ups-and-wireless-devices/)
- Apple's open-source IOKitUser headers define `kIOPSAccessoryType` = "Accessory Source" as a private value of `kIOPSTypeKey`, along with a Keyboard accessory category and Bluetooth / Bluetooth LE transport types. Older `IOPSCopyPowerSourcesInfo` code fetched only internal and UPS sources, so accessories may need a private path. — [IOPSKeysPrivate.h](https://opensource.apple.com/source/IOKitUser/IOKitUser-1845.50.1/ps.subproj/IOPSKeysPrivate.h.auto.html); [IOPowerSources.c](https://opensource.apple.com/source/IOKitUser/IOKitUser-1445.1.3/ps.subproj/IOPowerSources.c.auto.html)
- Vendor reports over BLE (HID++ on MX Master 3S): "Only report ID 0x11 (19-byte body) works." `IOHIDDeviceSetReport` "sends nothing", while `IOHIDDeviceSetValue` on the 19-byte output array element works. Input arrives through `IOHIDDeviceRegisterInputReportCallback`, and "CoreBluetooth is not a way in". — [RRY/lazy-mouse](https://github.com/RRY/lazy-mouse)
- On macOS one BLE keyboard can appear as several `IOHIDDevice` services, so each report arrives three times. — [search summary of Apple forum threads, e.g. 848602](https://developer.apple.com/forums/thread/848602) (snippet; context was a custom peripheral)
- CoreHID's own sample targets a Bluetooth Magic Keyboard (`transport == .bluetooth`) and issues `dispatchGetReportRequest` "over Bluetooth". — [Apple: Communicating with HID devices](https://developer.apple.com/documentation/corehid/communicatingwithhiddevices.md)

### Inferences
- **Battery strategy.**
  - On the 2.4G dongle and USB, battery is only available through the vendor protocol (an 0x13 command and response). The OS gets nothing from a 2.4G receiver.
  - Over BLE, first try the same vendor command through the vendor collection, if the firmware exposes it. As a fallback, read `BatteryPercent` with `IORegistryEntryCreateCFProperty` or `IOHIDDeviceGetProperty(device, "BatteryPercent")` on the matching service. Mark the value "unavailable" when it is absent.
  - Do not use CoreBluetooth `retrieveConnectedPeripherals(withServices: [180F])`. It is unreliable for system-owned HID peripherals (see Lazy Mouse).
- **Detecting transport.** Read `kIOHIDTransportKey` (values like "USB", "Bluetooth", "Bluetooth Low Energy") or CoreHID `client.transport`, and pick the send path accordingly: `SetReport` over USB, and `SetValue` on the output element over BLE if `SetReport` fails.
- **Compx/Ajazz keyboards in BT mode.** They may use different VID/PIDs, such as a BT-SIG-assigned VID, or may not expose the 0xFF02 collection at all. Dump the BT-mode report descriptor with `ioreg -l -p IOService -c IOHIDDevice` or CoreHID `client.descriptor` before assuming config works over BT.

### Gaps
- I did not confirm that third-party BLE keyboards get a `BatteryPercent` IORegistry property on macOS 15 or 26. The sources only show it for Apple devices.
- Whether the target Compx/Ajazz firmware exposes its vendor collection over BLE is unknown; it needs a descriptor dump.
- I found no public, supported API for reading "Accessory Source" power sources (BatteryCenter is private).

## 5. App shell: MenuBarExtra, login item (SMAppService), low-battery notifications

### Takeaway
Use SwiftUI `MenuBarExtra` (macOS 13+) as the app shell. Add a Settings or main window for the configurator (RGB, macros, keymap). Use `SMAppService.mainApp.register()` for launch at login. Use `UNUserNotificationCenter` for low-battery alerts, driven by polled battery values and a hysteresis threshold. Run HID I/O off the main thread on a dedicated worker or actor.

### Cited Findings
- Lazy Mouse uses SwiftUI `MenuBarExtra` (menu style), with documented quirks — [RRY/lazy-mouse](https://github.com/RRY/lazy-mouse):
  - The label is not redrawn when only its content changes, so it forces a rebuild with `.id(value)`.
  - `SettingsLink` doesn't work there, so it keeps a custom `NSWindow` controller.
  - Only a limited set of views renders in menu style.
  - Launch at login uses `SMAppService`.
  - Battery is refreshed once a minute.
  - Desired settings are stored in `UserDefaults` and re-applied on every connection.
- `SMAppService` (macOS 13+) registers login items, LaunchAgents and LaunchDaemons. `SMAppService.mainApp` represents the main app as a login item. — [Apple: SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice.md); [Apple: mainApp](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp.md)
- Toggle pattern: call `register()` or `unregister()` in do/catch and read `SMAppService.mainApp.status == .enabled` to set the UI state — [nilcoalescing: Launch at login setting](https://nilcoalescing.com/blog/LaunchAtLoginSetting). `register()` can fail with "not permitted" when run from Xcode, so test a signed build ([Zenn/kyome](https://zenn.dev/kyome/articles/94de18ef33bbe6)). After the user removes the item manually, status can be `.notFound` ([Apple Developer Forums 760186](https://developer.apple.com/forums/thread/760186)).

### Inferences
- **Suggested architecture.**
  - A `DeviceManager` actor (CoreHID `HIDDeviceManager` stream, or an IOKit manager on a dedicated run-loop thread) publishes `[ConnectedKeyboard]`.
  - Each `ConnectedKeyboard` owns a transport and a protocol codec, which builds and parses the 0x13 frames, sends one command at a time, and waits for each acknowledgement with a timeout.
  - An `@Observable` app model feeds the `MenuBarExtra` (battery icon and percentage per device) and a configurator window.
  - The codec and the transport should live in a Swift package so a CLI can share them, as Lazy Mouse does with `mxctl`.
- **Low-battery alerts.** Request `UNUserNotificationCenter` authorization once, then notify when battery crosses 20% and 10%, remembering the last threshold notified per device. These are standard UserNotifications APIs; no source was fetched for them.
- **Plug/unplug.** CoreHID `.deviceMatched`/`.deviceRemoved`, or IOKit matching/removal callbacks, give automatic detection for USB and 2.4G. A 2.4G receiver stays enumerated when the keyboard sleeps or turns off, so "device present" is not "keyboard awake". Use a periodic battery or heartbeat command, treating timeouts as "keyboard asleep".

### Gaps
- No source fetched on `UNUserNotificationCenter` specifics for menu-bar-only (LSUIElement) apps on macOS 26.

## 6. Reverse-engineering the protocol on a Mac

### Takeaway
The most practical path on Apple silicon is the vendor's WebHID web driver, if one exists, in Chrome. The 0xFF02/0xFF04 vendor collections are not protected keyboard/mouse collections, so WebHID can reach them. Log every `sendReport`/`sendFeatureReport`/`receiveFeatureReport`/`inputreport` by wrapping `HIDDevice.prototype` methods in DevTools before connecting. Use about://device-log and the WebHID Explorer for descriptors. Native USB capture on macOS needs SIP fully disabled, an `XHCx` interface brought up with `ifconfig`, and Wireshark; it is flaky on Apple silicon and recent macOS, with reported all-zero payloads. For the Windows-only configurator, run Windows in a VM with USB passthrough and capture with USBPcap/Wireshark inside the VM.

### Cited Findings
- WebHID blocks reports in top-level collections with protected usages such as generic keyboard or mouse: "a website won't be able to send and receive any reports defined in that collection." Apple's keyboard backlight example uses vendor `usagePage: 0xff00`.
  - API shapes: `device.sendReport(reportId, data)`, `device.sendFeatureReport(reportId, data)` and `device.receiveFeatureReport(reportId)` (resolves to a DataView). The `"inputreport"` event carries `reportId`, `data` and `device`. Use `reportId` 0 for unnumbered reports. The report ID is passed separately, not inside `data`.
  - Debugging: `about://device-log` shows "all HID and USB device related events in one single place". [WebHID Explorer](https://nondebug.github.io/webhid-explorer/) dumps descriptors.
  - — [Chrome for Developers: Connect to uncommon HID devices](https://developer.chrome.com/docs/capabilities/hid)
- Chromium's WebHID bug guide: in chrome://device-log, set the log level to Debug and filter to HID. It also asks for each interface's report descriptor. — [Chromium: How to file WebHID bugs](https://www.chromium.org/developers/how-tos/file-web-hid-bugs/)
- Wireshark wiki: USB capture on macOS works "since Wireshark 2.4.0, libpcap 1.9.0, and macOS High Sierra" via `sudo ifconfig XHC20 up`. From Catalina on, "you apparently have to disable System Integrity Protection to capture USB traffic." Windows: "You can capture raw USB traffic on Windows with USBPcap." Historical issues included USBPcap breaking keyboards and mice (bug 11766, closed). — [Wireshark wiki: CaptureSetup/USB](https://wiki.wireshark.org/CaptureSetup/USB)
- Guy Harris (Wireshark core dev, Feb 2023): from Catalina on you "really _do_ have to turn off System Integrity Protection" to see USB capture devices. — [ask.wireshark.org 30854](https://ask.wireshark.org/question/30854/how-do-i-capture-usb-traffic-on-macos)
- Apple silicon reports:
  - The payload of USB packets was all zeroes on an M1 under Big Sur, and tcpdump showed the same, so the cause is likely macOS. — [ask.wireshark.org 25556](https://ask.wireshark.org/question/25556/all-zero-usb-payload-in-macos-big-sur-m1)
  - An anecdotal post says capture works on Apple silicon only with SIP fully disabled and `sudo ifconfig XHC2 up` (interface name differs), filtered by `usb.darwin.location_id`. — [infosec.exchange post via board.circlewithadot.net](https://board.circlewithadot.net/post/https%3A%2F%2Finfosec.exchange%2Fusers%2Fjjtech%2Fstatuses%2F116543200598036875) (unverified)
  - "sudo ifconfig XHC20 up … doesn't seem to work anymore in macOS 15.6.1". — [Apple Developer Forums 124875](https://developer.apple.com/forums/thread/124875) (snippet)
  - On Sequoia 15.1 with Wireshark 4.4.1, USB devices showed up wrongly as Ethernet interfaces. — [ask.wireshark.org 36131](https://ask.wireshark.org/question/36131/wireshark-failing-to-properly-detect-devices-plugged-in-via-usb-c)
- ak820pro-modder reverse-engineered "the wire protocol of the official online driver", that is, the vendor's web driver. — [wsclx/ak820pro-modder](https://github.com/wsclx/ak820pro-modder)

### Inferences
- **WebHID capture recipe** (on a page you control or the vendor's web driver, in your own browser). Before clicking "connect", paste a DevTools snippet that wraps `HIDDevice.prototype.sendReport`, `sendFeatureReport` and `receiveFeatureReport` to `console.log` the reportId and hex bytes, then calls the original. Also wrap `HIDDevice.prototype.open` to attach an `inputreport` listener. Use Chrome's DevTools "Local overrides" or a Snippet so it survives reloads. This approach is not sourced; it is standard JS monkey-patching.
- **Native capture.** On macOS 26 and Apple silicon, assume native capture is unreliable and requires SIP to be off, which is an unattractive security trade-off. Prefer the WebHID approach or a VM.
  - Windows 11 ARM in Parallels or UTM, with the dongle passed through and Wireshark+USBPcap inside. I did not verify that USBPcap has an ARM64 driver.
  - A Linux ARM64 VM, with Chromium (WebHID) plus Wireshark using `usbmon`. This is likely the most robust choice on Apple silicon (inference).
- **Bluetooth.** Apple's PacketLogger (Additional Tools for Xcode) is the usual BLE/HCI capture tool on macOS (not sourced here).

### Gaps
- I found no confirmation that USBPcap supports Windows on ARM (Parallels/UTM on Apple silicon). I also found no confirmed working native USB capture recipe for macOS 26.
- I found no source stating whether about://device-log logs report payload bytes or only connection events.

## 7. Existing open-source macOS apps for similar devices: architectures

### Takeaway
There are three common patterns:
1. Native Swift with IOKit `IOHIDManager`, a SwiftUI `MenuBarExtra` and `SMAppService` (Lazy Mouse, MacRazer, BatteryHarbor). This is the closest template for this project.
2. Cross-platform Rust or Tauri with hidapi-style access (ak820pro-modder, an Ajazz/Epomaker sibling, and OpenLogi).
3. Electron with a native C driver addon (razer-macos).

None I found uses CoreHID yet.

### Cited Findings
- **Lazy Mouse** — [RRY/lazy-mouse](https://github.com/RRY/lazy-mouse):
  - Swift: a `HIDPPKit` library, a SwiftUI menu bar app and the `mxctl` CLI ("Two front ends on one library", "Pure userspace, no kernel driver").
  - IOKit matching by VID 0x046D / PID 0xB034, then finding the vendor collection 0xFF43/0x0202.
  - Input Monitoring required, signing kept stable, `MenuBarExtra`, `SMAppService`, battery read through HID++ feature 0x1004.
- **ak820pro-modder** (Epomaker/Ajazz AK820 Pro) — [wsclx/ak820pro-modder](https://github.com/wsclx/ak820pro-modder):
  - Tauri 2 + Rust + React, with crates `ak820-protocol` and `ak820-cli`.
  - Two firmware families share USB IDs 0C45:8009/800A and can be told apart only "by the HID interfaces they expose". Family A uses control page 0xFF68 and display page 0xFF67. Family B uses control 0xFF13 (feature reports) and display 0xFF68.
  - Chunked uploads wait for an acknowledgement on each chunk, with a 35 ms command pause.
  - On family B, writes go to flash, so the app applies only when the user presses Apply.
  - Shows battery. Wireless chip: WCH CH582F (BT 5.1 + 2.4 GHz).
  - The README does not name the HID library or mention Input Monitoring.
- **razer-macos (1kc)** — [1kc/razer-macos](https://github.com/1kc/razer-macos); [librazermacos](https://github.com/1kc/librazermacos):
  - An Electron menu bar app on top of `node-addon-api` (C++) on top of openrazer drivers ported to C.
  - Function signatures are translated from Linux to macOS.
- **MacRazer** — [SorcRR/MacRazer](https://github.com/SorcRR/MacRazer/wiki): a native Swift menu bar app that reads Razer mouse battery over USB HID (search summary).
- **OpenLogi** — [Phecda/OpenLogi](https://github.com/Phecda/OpenLogi); [docs.rs openlogi](https://docs.rs/crate/openlogi/0.6.19): a Rust HID++ companion with a macOS menu bar icon.
- **BatteryHarbor** — [sspai article](https://sspai.com/post/119863): a Swift/SwiftUI menu bar tool that matches USB HID receivers by VID/PID, interface number and usage page (read-only). Repo not confirmed; search summary.
- **Common reference** — [DEV: USB HID on macOS: talking to devices with IOKit](https://dev.to/paulcontr_/usb-hid-on-macos-talking-to-devices-with-iokit-3g2n): IOHIDManager is the standard user-space USB HID API (search snippet).

### Inferences
- The best template is Lazy Mouse's structure: a protocol library, a SwiftUI `MenuBarExtra` app and a CLI, with userspace IOKit (or CoreHID), stable signing for TCC, and settings re-applied on reconnect.
- From ak820pro-modder, borrow these:
  - Interface-based firmware-family detection: check `deviceUsages` for 0xFF02 and 0xFF04, not only VID/PID.
  - ACK-gated chunked writes with an inter-command delay.
  - An explicit "Apply" to protect flash.
  - Its `docs/PROTOCOL.md` is worth reading, as a sibling Ajazz protocol.

### Gaps
- I did not find macOS-native open-source tools specifically for Keychron (Keychron uses web-based VIA/Launcher) or NuPhy (NuPhy Console); I did not research these.
- I did not verify the HID library used by ak820pro-modder (likely the `hidapi` crate) or how it handles Input Monitoring.
