import Foundation
import TeclaKit

/// The core the desktop window starts (`desktop/PUENTE.md`): the only mode on Linux and Windows,
/// `--puente` on the Mac. `--version` prints the version; `--demo` (or `TECLA_DEMO=1`) runs on
/// the simulated keyboard, with its files in a temporary folder removed on exit.
enum BridgeMain {
    @MainActor
    static func run(arguments: [String] = CommandLine.arguments) -> Never {
        let options = arguments.dropFirst()
        if options.contains("--version") {
            print(AppVersion.text)
            exit(0)
        }
        let mode = ProcessInfo.processInfo.environment["TECLA_DEMO"] ?? ""
        let bladeOnly = ["blade", "blade-rgb"].contains(mode)
        let demo = options.contains("--demo") || mode == "1" || bladeOnly || mode == "ambos"
        // First of all: from here on only protocol lines reach the standard output.
        let io = StdioBridgeIO()
        let core: BridgeCore
        do {
            core = try makeCore(demo: demo, bladeOnly: bladeOnly)
        } catch {
            BridgeLog.write("could not create the demo folder: \(error)")
            exit(1)
        }
        core.prefs.applyAtLaunch()
        let blade = builtIn(mode: mode, temporaryFolder: core.temporaryFolder)
        blade?.start()
        let server = BridgeServer(model: core.model, prefs: core.prefs, io: io, config: BridgeConfig(demo: demo, blade: blade))
        #if !os(macOS)
        Notifier.sink = { title, body in
            Task { @MainActor in server.notify(title: title, body: body) }
        }
        #endif
        BridgeLog.write(demo ? "started (demo)" : "started")
        core.model.start()
        Task { @MainActor in
            await server.run()
            core.removeTemporaryFolder()
            BridgeLog.write("quit")
            exit(0)
        }
        dispatchMain()
    }

    private struct NoAula: DeviceEventSource {
        func events() -> AsyncStream<DeviceEvent> { AsyncStream { $0.finish() } }
    }

    @MainActor
    static func builtIn(mode: String, temporaryFolder: URL?, demoIdle: any KeyIdleProvider = SystemKeyIdle()) -> BuiltInKeyboardModel? {
        if let folder = temporaryFolder {
            guard ["blade", "blade-rgb", "ambos"].contains(mode),
                  let model = BladeCatalog.model(productID: mode == "blade" ? 0x0252 : 0x0253) else { return nil }
            let monitor = SimulatedBuiltInMonitor(blade: SimulatedBlade(model: model), model: model)
            return BuiltInKeyboardModel(events: { monitor.events() }, idle: demoIdle,
                                        memory: BladeMemory(folder: folder), platform: .current)
        }
        #if os(macOS)
        return nil
        #else
        let monitor = BuiltInKeyboardMonitor(backend: HidapiBackend.shared)
        return BuiltInKeyboardModel(events: { monitor.events() }, idle: SystemKeyIdle(),
                                    memory: BladeMemory(folder: AppDirectories.data), platform: .current,
                                    openRazerLoaded: { FileManager.default.fileExists(atPath: "/sys/module/razerkbd") },
                                    refresh: { monitor.recheck() })
        #endif
    }

    /// The real system's pieces, made only on the real path: the demo never calls these (and
    /// the tests check it), so nothing of hidapi, IOKit or the real preferences file exists in it.
    @MainActor
    struct RealSystem {
        var monitor: @MainActor () -> any DeviceEventSource = { PlatformDeviceMonitor(openCable: true) }
        var services: @MainActor () -> AppServices = { .system }
        var preferences: @MainActor () -> any PreferenceStorage = { PlatformPreferences.standard }
    }

    /// The model and the one `AppPreferences` of this run. In the demo: the simulated keyboard,
    /// a new temporary folder for every file (preferences included) and the real system untouched.
    @MainActor
    static func makeCore(demo: Bool, bladeOnly: Bool = false, real: RealSystem = RealSystem(),
                         temporaryRoot: URL = FileManager.default.temporaryDirectory) throws -> BridgeCore {
        guard demo else {
            return BridgeCore(model: AppModel(monitor: real.monitor(), services: real.services()),
                              prefs: AppPreferences(defaults: real.preferences()), temporaryFolder: nil)
        }
        let folder = temporaryRoot.appendingPathComponent("tecla-demo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let prefsURL = folder.appendingPathComponent(PreferencesFile.defaultURL.lastPathComponent)
        return BridgeCore(model: AppModel(monitor: bladeOnly ? NoAula() : SimulatedDeviceMonitor(), services: .simulated(data: folder)),
                          prefs: AppPreferences(defaults: PreferencesFile(url: prefsURL)), temporaryFolder: folder)
    }
}

/// What `BridgeMain.makeCore` makes.
@MainActor
struct BridgeCore {
    let model: AppModel
    let prefs: AppPreferences
    /// The demo's folder, removed on exit.
    let temporaryFolder: URL?

    func removeTemporaryFolder() {
        guard let temporaryFolder else { return }
        try? FileManager.default.removeItem(at: temporaryFolder)
    }
}
