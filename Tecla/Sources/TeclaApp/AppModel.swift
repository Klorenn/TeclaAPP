import Foundation
import Observation
import TeclaKit

/// Thin glue between the device monitor (`PlatformDeviceMonitor`: IOKit on the Mac, hidapi on
/// Linux and Windows), one `KeyboardSession` (and its `ReceiverConnection`)
/// per receiver connection, one `CableConnection` per cable connection and the menu. Decisions
/// live in TeclaKit (`CableConnection`, `ReceiverConnection`, `KeyboardState.combined`,
/// `BackupSchedule`, `AsleepRetry`, `DiagnosticsLog`, `BatteryAlertPolicy`, `BatteryHistory`,
/// `StatusFormatter`).
@MainActor @Observable
final class AppModel {
    /// What the receiver path knows. `state` combines it with the cable.
    private(set) var receiverState: KeyboardState = .noReceiver
    /// Battery read through the receiver.
    private(set) var battery: BatteryStatus?
    /// The LED block read through the receiver for a model that cannot be saved.
    private var receiverLighting: LightingSummary?
    /// Saving over the receiver, once 0x05 has identified a known model on this connection.
    private(set) var receiverSave: ReceiverConnection?
    /// Grows by one with each `receiverSave` made: painting starts again on another connection.
    private(set) var receiverSaveConnections = 0
    private(set) var identity: Identity?
    private(set) var diagnostics: [String] = []
    private(set) var session: KeyboardSession?
    /// Extra line under the status: the last error as `ErrorText`; one a battery read left
    /// goes with the next battery reading.
    private var receiverMessage = LinkMessage()

    /// Matched cable interfaces (registry IDs), opened or not.
    private(set) var cableInterfaces: Set<UInt64> = []
    /// The opened cable interface: what has been read through it, and its 30 s rounds.
    private(set) var cable: CableConnection?
    /// Counts cable connections, so the window can tell one connection from the next.
    private(set) var cableConnections = 0
    /// Why a cable interface could not be opened (`ErrorText`).
    private(set) var cableOpenMessage: String?
    /// The cable interface could not be opened for lack of Input Monitoring.
    private(set) var cablePermissionDenied = false
    /// «Guardado y comprobado», «Ya estaba así; no se envió nada», or the error of the last
    /// save, by cable or over the receiver; kept until the next save, across a re-plug too; with
    /// what it wrote, and the confirmed-save counters (`SaveResults`).
    private(set) var saveResults = SaveResults()
    /// The last save in this run, with its time and link, for `estado.txt`.
    private(set) var lastSave: String?
    /// What the keyboard echoed during the last save, if it sent something over the receiver
    /// (`ReceiverBlockEcho.summary`), for `estado.txt` and «Diagnóstico».
    private(set) var lastSaveEcho: String?
    /// The user said yes to the first keymap save of this run (it is cable only).
    private(set) var keymapSaveConfirmed = false
    /// The user said yes to the first macro save of this run (cable only).
    private(set) var macroSaveConfirmed = false
    /// The user said yes to the first restore of this run (cable only).
    private(set) var restoreConfirmed = false
    /// Which links the user has confirmed the first save of this run over (each asks on its own).
    private var saveConfirmations = SaveConfirmations()
    /// Keyboards Tecla recognises but cannot configure, AULA's first (`RecognizedKeyboardsFeed`, never opened).
    private(set) var recognizedKeyboards: [RecognizedKeyboard] = []
    /// Their battery, when the system or Logitech's HID++ gives one (`RecognizedKeyboardsFeed`).
    /// Only shown: not in the battery history, the estimate or the alerts.
    private(set) var recognizedBatteries: [RecognizedKeyboard: RecognizedBattery] = [:]
    /// The time the battery texts are written for (menu and `estado.txt`): moved at every
    /// reading and every minute, so «cargando desde hace…» and the countdown keep up.
    private(set) var batteryClock = Date()

    @ObservationIgnored private let monitor: any DeviceEventSource
    /// Files, the other keyboards, key idle and the permission (`AppServices.system` in the app).
    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var sessionTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var started = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var receiverID: UInt64?
    @ObservationIgnored private var cableID: UInt64?
    @ObservationIgnored private var cableTask: Task<Void, Never>?
    @ObservationIgnored private var awaitingIdentity = false
    @ObservationIgnored private var requestsInFlight = 0
    @ObservationIgnored private var frameSinceLastPoll = false
    @ObservationIgnored private var identifyRetriesLeft = 0
    @ObservationIgnored private var identifyRetryPending = false
    @ObservationIgnored private var lastAttempt = Date.distantPast
    /// When the keyboard last said it woke, until an identify answers to it.
    @ObservationIgnored private var wakeNoticeAt: Date?
    @ObservationIgnored private var wakeRetryScheduled = false
    @ObservationIgnored private var alertPolicy = BatteryAlertPolicy()
    @ObservationIgnored private var diagnosticsLog = DiagnosticsLog()
    @ObservationIgnored private var presenceTask: Task<Void, Never>?
    @ObservationIgnored private var batteryHistory: BatteryHistory
    @ObservationIgnored private var chargePolicy = ChargeCompletePolicy()
    /// The keys lit in «Personalizado» per keyboard, as each cable connection of this run last
    /// read them (kept at `dropCable`), for the nominal time left by the receiver.
    @ObservationIgnored private var litKeysByKeyboard: [String: Int] = [:]
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    /// Interfaces that could not be opened for lack of Input Monitoring.
    @ObservationIgnored private var permissionFailures: Set<UInt64> = []
    @ObservationIgnored private var activeObserver: (any NSObjectProtocol)?

    private static let pollInterval: Duration = .seconds(300)

    /// `monitor`: where the devices come from (`PlatformDeviceMonitor` in the app, the simulated
    /// keyboard's in the demo and the tests). Constructing the model opens nothing: `start` does.
    init(monitor: any DeviceEventSource = PlatformDeviceMonitor(openCable: true), services: AppServices = .system) {
        self.monitor = monitor
        self.services = services
        batteryHistory = BatteryHistory(url: services.batteryURL)
    }

    /// Where the backups are kept (`BackupStore`).
    var backupRoot: URL { services.backupRoot }
    private static let identifyRetryDelay: Duration = .seconds(30)

    /// The receiver's state while it reaches the keyboard; otherwise the cable's, when one is
    /// plugged in (`KeyboardState.combined`).
    var state: KeyboardState {
        KeyboardState.combined(receiver: receiverState, receiverSeen: receiverID != nil,
                               cablePlugged: !cableInterfaces.isEmpty, cableOpen: cable != nil,
                               cablePermissionDenied: cablePermissionDenied, cableModel: cableModel,
                               recognized: recognizedKeyboards.first)
    }

    var message: String? { receiverMessage.text }

    // What the cable connection has read, for the views.
    var cableIdentity: Identity? { cable?.identity }
    var cableModel: KeyboardModel? { cable?.model }
    var cableBattery: BatteryStatus? { cable?.battery }
    var cableLighting: LightingSummary? { cable?.lighting }
    var cablePerKey: PerKeyColors? { cable?.perKey }
    var cableKeyMaps: [PhysicalLayout: KeyIndexMap] { cable?.keyMaps ?? [:] }
    var cableKeymapNote: String? { cable?.keymapNote }
    var cablePerKeyReadError: String? { cable?.perKeyReadError }
    var cableBusy: Bool { cable?.busy == true }
    var cableMessage: String? { cable?.message ?? cableOpenMessage }

    /// The receiver's lighting: as read for saving (with the palettes, so the colours are known),
    /// or the LED block alone for a model that cannot be saved.
    var lighting: LightingSummary? { receiverSave?.lighting ?? receiverLighting }
    var receiverBusy: Bool { receiverSave?.busy == true }
    /// A save runs, by either link: nothing else is saved, and the preview does not start.
    var saveBusy: Bool { cableBusy || receiverBusy }
    /// The saves «Aplicar» started and that have not ended, by cable or over the receiver. Each
    /// runs as a task kept here, so that quitting the app can cancel it before it waits
    /// (`AppDelegate.applicationShouldTerminate`); the receiver's writers mark in it the block
    /// they are sending.
    let saves = RunningSaves()

    /// Where «Aplicar» saves: by cable whenever one is open (it is preferred), otherwise over the
    /// receiver while it reaches a keyboard it has identified.
    var saveLink: SaveLink? {
        var receiverReaches = false
        if receiverSave != nil, case .connected = receiverState { receiverReaches = true }
        return SaveLink.preferred(cableOpen: cable != nil, receiverReaches: receiverReaches)
    }

    /// Whether «Aplicar» can save the lighting now, over `saveLink`.
    var saveAvailability: CableSaveAvailability {
        if saveBusy { return .saving }
        return switch saveLink {
        case .cable?: cable?.saveAvailability ?? .needsKeyboard
        case .receiver?: receiverSave?.saveAvailability ?? .needsKeyboard
        case nil: .needsKeyboard
        }
    }

    /// Whether «Aplicar» can save the per-key colours now, over `saveLink`.
    var perKeySaveAvailability: CableSaveAvailability {
        if saveBusy { return .saving }
        return switch saveLink {
        case .cable?: cable?.perKeySaveAvailability ?? .needsKeyboard
        case .receiver?: receiverSave?.perKeySaveAvailability ?? .needsKeyboard
        case nil: .needsKeyboard
        }
    }

    /// The per-key colours over `saveLink`, as read or as last saved, for painting.
    var savePerKey: PerKeyColors? { saveLink == .receiver ? receiverSave?.perKey : cablePerKey }
    /// The keymap over `saveLink`, parsed for each physical layout.
    var saveKeyMaps: [PhysicalLayout: KeyIndexMap] { saveLink == .receiver ? receiverSave?.keyMaps ?? [:] : cableKeyMaps }
    /// `KeyIndexMap.note(for:)` of the keymap over `saveLink`, for `estado.txt`.
    var saveKeymapNote: String? { saveLink == .receiver ? receiverSave?.keymapNote : cableKeymapNote }
    /// Why the keymap or the per-key colours over `saveLink` could not be read yet.
    var savePerKeyReadError: String? { saveLink == .receiver ? receiverSave?.perKeyReadError : cablePerKeyReadError }
    /// Changes with each connection of `saveLink` (and, by cable, each identity).
    var saveConnection: String {
        saveLink == .receiver ? "receptor \(receiverSaveConnections)"
                              : "cable \(cableConnections) \(cableIdentity?.code.hex ?? "")"
    }

    /// Why the lighting could not be read over the receiver, while «Aplicar» waits for that read
    /// (it is tried again at the next tick, every 5 min).
    var saveReadError: String? {
        guard saveLink == .receiver, saveAvailability == .reading else { return nil }
        return receiverSave?.message
    }

    // MARK: Keymap («Teclas»)

    /// Layer 0 of the keymap over `saveLink`: by cable as read or last saved; over the receiver
    /// the one it read for painting, if any (shown, never saved: keymap saves are cable only).
    var keymapBlock: KeymapBlock? {
        switch saveLink {
        case .cable?: cable?.keymapBlock
        case .receiver?: receiverSave?.keymap.flatMap(KeymapBlock.init)
        case nil: nil
        }
    }

    /// The reference map (each key's original), by cable.
    var keymapReference: KeymapBlock? { saveLink == .cable ? cable?.keymapReference : nil }
    /// Why the reference map cannot be used, by cable.
    var keymapReferenceProblem: String? { saveLink == .cable ? cable?.keymapReferenceProblem : nil }

    /// Whether «Aplicar» in «Teclas» can save now: by cable only.
    var keymapSaveAvailability: CableSaveAvailability {
        if saveBusy { return .saving }
        return switch saveLink {
        case .cable?: cable?.keymapSaveAvailability ?? .needsCable
        case .receiver?, nil: .needsCable
        }
    }

    /// The user said yes to the first keymap save; `false` (nothing confirmed) unless it can
    /// still go by cable.
    func confirmKeymapSave() -> Bool {
        guard saveLink == .cable else { return false }
        keymapSaveConfirmed = true
        return true
    }

    /// «Aplicar» in «Teclas»: starts the save as a task of `saves`, the only way a save runs (a
    /// quit must be able to cancel it).
    func startKeymapSave(_ changes: [KeymapChange], beforeSending: @escaping @MainActor () async -> Void) {
        saves.start { [weak self] in await self?.applyKeymap(changes, beforeSending: beforeSending) }
    }

    /// Saves `changes` to layer 0 by cable: backup, fresh read, only those keys, reread and
    /// compare (`CableConnection.applyKeymap`). `beforeSending` as for the lighting.
    private func applyKeymap(_ changes: [KeymapChange], beforeSending: @MainActor () async -> Void) async {
        guard saveStillGoes(over: .cable, subject: .keys), keymapSaveAvailability == .ready, let cable else { return }
        saveResults.start()
        guard let outcome = await cable.applyKeymap(changes, beforeSending: beforeSending) else { return }
        finishSave(outcome, via: .cable, current: cable === self.cable, subject: .keys)
    }

    // MARK: Macros («Macros») and restore («Copias»)

    /// The keyboard's macro page, by cable only (`.unknown` otherwise).
    var macroPage: MacroPageState { saveLink == .cable ? cable?.macroPage ?? .unknown : .unknown }

    /// Whether «Aplicar» in «Macros» can save now: by cable only.
    var macroSaveAvailability: CableSaveAvailability {
        if saveBusy { return .saving }
        return switch saveLink {
        case .cable?: cable?.macroSaveAvailability ?? .needsCable
        case .receiver?, nil: .needsCable
        }
    }

    /// The user said yes to the first macro save; `false` unless it can still go by cable.
    func confirmMacroSave() -> Bool {
        guard saveLink == .cable else { return false }
        macroSaveConfirmed = true
        return true
    }

    /// «Aplicar» in «Macros»: starts the save as a task of `saves`.
    func startMacroSave(_ page: MacroPage, beforeSending: @escaping @MainActor () async -> Void) {
        saves.start { [weak self] in await self?.applyMacros(page, beforeSending: beforeSending) }
    }

    /// Saves `page` as the keyboard's macro page by cable: backup, fresh read, checks against the
    /// keys that use macros, reread and compare (`CableConnection.applyMacros`).
    private func applyMacros(_ page: MacroPage, beforeSending: @MainActor () async -> Void) async {
        guard saveStillGoes(over: .cable, subject: .macros), macroSaveAvailability == .ready, let cable else { return }
        saveResults.start()
        guard let outcome = await cable.applyMacros(page, beforeSending: beforeSending) else { return }
        finishSave(outcome, via: .cable, current: cable === self.cable, subject: .macros)
    }

    /// Whether a backup can be restored now: by cable only.
    var restoreAvailability: CableSaveAvailability {
        if saveBusy { return .saving }
        return switch saveLink {
        case .cable?: cable?.restoreAvailability ?? .needsCable
        case .receiver?, nil: .needsCable
        }
    }

    /// The model code of the keyboard on the cable (`ModelCode.hex`), for telling a backup of
    /// another model.
    var cableModelCode: String? { saveLink == .cable ? cable?.identity?.code.hex : nil }

    /// The user said yes to the first restore; `false` unless it can still go by cable.
    func confirmRestore() -> Bool {
        guard saveLink == .cable else { return false }
        restoreConfirmed = true
        return true
    }

    /// «Restaurar» in «Copias»: starts the restore as a task of `saves`. The last restore result
    /// goes at once, so the sheet waits for this one's.
    func startRestore(_ source: RestoreSource, keys: Bool, macros: Bool,
                      beforeSending: @escaping @MainActor () async -> Void) {
        saveResults.start()
        saves.start { [weak self] in
            await self?.restore(source, keys: keys, macros: macros, beforeSending: beforeSending)
        }
    }

    /// Puts back the key map and/or macros of a backup by cable (`CableConnection.restore`).
    private func restore(_ source: RestoreSource, keys: Bool, macros: Bool,
                         beforeSending: @MainActor () async -> Void) async {
        guard saveStillGoes(over: .cable, subject: .restore) else { return }
        // The sheet waits for a result: a restore that cannot start says why.
        let notReady = restoreAvailability.note(via: .cable) ?? tr("No se ha enviado nada.")
        guard restoreAvailability == .ready, let cable else {
            saveResults.refuse(notReady, subject: .restore)
            return
        }
        guard let result = await cable.restore(source, keys: keys, macros: macros, beforeSending: beforeSending) else {
            saveResults.refuse(cable.restoreAvailability.note(via: .cable) ?? tr("No se ha enviado nada."), subject: .restore)
            return
        }
        saveResults.finish(result, current: cable === self.cable)
        lastSave = "\(Self.timestamp()) · \(tr("por cable")) · \(result.outcome.summary)"
        lastSaveEcho = result.outcome.echo
    }

    /// The first save over `saveLink` of this run asks first.
    var saveNeedsConfirmation: Bool { saveConfirmations.needsConfirmation(saveLink) }

    /// The user said yes to the question that spoke of `asked`. If `saveLink` is another one by
    /// now (the cable was plugged in or pulled out meanwhile), nothing is confirmed or saved and
    /// the question is put again for it (`SaveConfirmations`).
    func confirmSave(asked: SaveLink) -> SaveConfirmations.Answer {
        saveConfirmations.confirm(asked: asked, current: saveLink)
    }

    /// A save asked for over `link` is only made over it: with another link by now, nothing is
    /// sent and the result says so.
    private func saveStillGoes(over link: SaveLink, subject: SaveSubject) -> Bool {
        guard !link.isStill(saveLink) else { return true }
        saveResults.refuse(subject == .restore
                           ? tr("La conexión con el teclado cambió antes de restaurar y no se ha enviado nada. Vuelve a pulsar «Restaurar».")
                           : tr("La conexión con el teclado cambió antes de guardar y no se ha enviado nada. Vuelve a pulsar «Aplicar»."),
                           subject: subject)
        return false
    }

    /// The battery of whichever link `state` shows.
    var currentBattery: BatteryStatus? {
        if case .cable = state { cableBattery } else { battery }
    }

    /// The battery of the other brand's keyboard the header shows, if it has one.
    var recognizedBattery: RecognizedBattery? {
        if case .recognized(let keyboard) = state { recognizedBatteries[keyboard] } else { nil }
    }

    /// Whether the state shown comes from the cable.
    var isOnCable: Bool {
        if case .cable = state { true } else { false }
    }

    /// The extra line of whichever link `state` shows.
    var currentMessage: String? { isOnCable ? cableMessage : message }

    /// The identity of whichever link `state` shows.
    var currentIdentity: Identity? { isOnCable ? cableIdentity : identity }

    /// Time to full or time left for the keyboard `state` shows, from its own readings only
    /// (`BatteryHistory`, by identity), its model's charge rate and, with no measured discharge
    /// yet, its nominal battery life with the lighting shown (`DischargeModel`), as of
    /// `batteryClock`.
    var batteryEstimate: BatteryEstimate? {
        let model = currentIdentity.flatMap { ModelCatalog.model(for: $0.code) }
        guard let key = BatteryHistory.keyboardKey(identity: currentIdentity, model: model) else { return nil }
        return batteryHistory.estimate(for: key, model: model, now: batteryClock, lighting: savedLighting,
                                       litKeys: litKeys(of: key))
    }

    /// The keys lit in «Personalizado» on keyboard `key` (`BatteryHistory.keyboardKey`): by the
    /// cable now, or as the last cable connection of this run read them; `nil` if never read.
    private func litKeys(of key: String) -> Int? {
        if let cable, Self.keyboardKey(of: cable) == key, let perKey = cable.perKey { return perKey.litIndices.count }
        return litKeysByKeyboard[key]
    }

    private static func keyboardKey(of connection: CableConnection) -> String? {
        BatteryHistory.keyboardKey(identity: connection.identity, model: connection.model)
    }

    /// The lighting read by cable when there is one (it comes straight from the keyboard),
    /// otherwise the receiver's while the state shows the receiver.
    var savedLighting: LightingSummary? { cableLighting ?? (isOnCable ? nil : lighting) }

    /// «Aplicar» for the per-key colours: starts the save as a task of `saves`, the only way a
    /// save runs (a quit must be able to cancel it).
    func startPerKeySave(_ colors: PerKeyColors, over link: SaveLink,
                         beforeSending: @escaping @MainActor () async -> Void) {
        saves.start { [weak self] in await self?.applyPerKey(colors, over: link, beforeSending: beforeSending) }
    }

    /// «Aplicar» for the lighting: starts the save as a task of `saves`, the only way a save
    /// runs (a quit must be able to cancel it).
    func startLightingSave(_ change: LightingChange, color: KeyColor?, over link: SaveLink,
                           beforeSending: @escaping @MainActor () async -> Void) {
        saves.start { [weak self] in
            await self?.applyLighting(change, color: color, over: link, beforeSending: beforeSending)
        }
    }

    /// Saves the per-key colours over `link` (the `saveLink` the user saw when asking for it),
    /// switching the keyboard to «Personalizado» first if it is on another effect
    /// (`CableConnection.applyPerKey`, `ReceiverConnection.applyPerKey`). `beforeSending` runs
    /// once the save is marked busy and before the first send (it stops the receiver preview).
    private func applyPerKey(_ colors: PerKeyColors, over link: SaveLink,
                             beforeSending: @MainActor () async -> Void) async {
        guard saveStillGoes(over: link, subject: .lighting), perKeySaveAvailability == .ready else { return }
        switch link {
        case .cable:
            guard let cable else { return }
            saveResults.start()
            guard let outcome = await cable.applyPerKey(colors, beforeSending: beforeSending) else { return }
            finishSave(outcome, via: .cable, current: cable === self.cable, subject: .lighting)
        case .receiver:
            guard let receiverSave else { return }
            saveResults.start()
            // Counted as a request of this connection: no identify retry or poll meanwhile.
            guard let outcome = await tracked({
                await receiverSave.applyPerKey(colors, beforeSending: beforeSending)
            }) else { return }
            finishSave(outcome, via: .receiver, current: receiverSave === self.receiverSave, subject: .lighting)
        }
    }

    /// Saves the lighting over `link` (the `saveLink` the user saw when asking for it): backup,
    /// write, reread and compare (`CableConnection`, `ReceiverConnection`).
    private func applyLighting(_ change: LightingChange, color: KeyColor?, over link: SaveLink,
                               beforeSending: @MainActor () async -> Void) async {
        guard saveStillGoes(over: link, subject: .lighting), saveAvailability == .ready else { return }
        switch link {
        case .cable:
            guard let cable else { return }
            saveResults.start()
            guard let outcome = await cable.applyLighting(change, color: color, beforeSending: beforeSending)
            else { return }
            finishSave(outcome, via: .cable, current: cable === self.cable, subject: .lighting)
        case .receiver:
            guard let receiverSave else { return }
            saveResults.start()
            // Counted as a request of this connection: no identify retry or poll meanwhile.
            guard let outcome = await tracked({
                await receiverSave.applyLighting(change, color: color, beforeSending: beforeSending)
            }) else { return }
            finishSave(outcome, via: .receiver, current: receiverSave === self.receiverSave, subject: .lighting)
        }
    }

    /// The result is shown even if the link went away meanwhile (it says where the backup is);
    /// the window starts again from the keyboard only after a save on the connection it shows.
    private func finishSave(_ outcome: CableSaveOutcome, via link: SaveLink, current: Bool, subject: SaveSubject) {
        saveResults.finish(outcome, subject: subject, current: current)
        lastSave = "\(Self.timestamp()) · \(link == .cable ? tr("por cable") : tr("por el receptor")) · \(outcome.summary)"
        lastSaveEcho = outcome.echo
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: Date())
    }

    func start() {
        guard !started else { return }
        started = true
        services.requestNotifications()
        let granted = services.requestAccess()
        watchDevices()
        // After the watch starts (it begins from «no receiver»): with no device at all, nothing
        // else would say that the permission is missing.
        if !granted { receiverState = .noPermission }
        activeObserver = services.whenActive { [weak self] in self?.recheckPermission() }
        if let keyboards = services.recognizedKeyboards?() {
            presenceTask = Task { [weak self] in
                for await list in keyboards {
                    self?.recognizedKeyboards = list.map(\.keyboard)
                    self?.recognizedBatteries = Dictionary(list.compactMap { present in
                        present.battery.map { (present.keyboard, $0) }
                    }, uniquingKeysWith: { first, _ in first })
                }
            }
        }
        clockTask = Task { [weak self] in
            while (try? await Task.sleep(for: .seconds(60))) != nil {
                guard let self else { return }
                batteryClock = Date()
            }
        }
    }

    /// Input Monitoring again (the app became active, or the menu opened): once it is granted,
    /// the devices that failed to open for lack of it are watched anew (`PermissionRecheck`).
    func recheckPermission() {
        let granted = services.accessGranted()
        let failed = !permissionFailures.isEmpty || receiverState == .noPermission || cablePermissionDenied
        guard PermissionRecheck.shouldWatchAgain(granted: granted, failedForPermission: failed,
                                                 anyOpen: session != nil || cable != nil)
        else { return }
        watchDevices()
    }

    /// Starts watching the devices, from scratch: the devices present are reported again and
    /// opened. The stream must be read for the whole run: ending the iteration closes what it
    /// opened (nothing, when this runs again: only while nothing is open).
    private func watchDevices() {
        monitorTask?.cancel()
        dropSession()
        dropCable()
        cableInterfaces = []
        cablePermissionDenied = false
        cableOpenMessage = nil
        permissionFailures = []
        let events = monitor.events()
        monitorTask = Task { [weak self] in
            for await event in events { self?.handle(event) }
        }
    }

    /// The cable round skipped while the Tecla window was not in front, now that it may be
    /// (`AppServices.waitingForWindowFocus`); nothing when none was skipped.
    func readSkipped() {
        guard let cable else { return }
        Task { await cable.roundIfSkipped() }
    }

    /// Reads every block and saves a backup (also used by the settings window).
    func backupNow() async throws -> URL {
        guard let session else { throw SessionError.disconnected }
        guard let identity else { throw AppError.notIdentified }
        guard let model = ModelCatalog.model(for: identity.code) else { throw AppError.unknownModel }
        return try await tracked {
            try await self.performBackup(session, generation, identity, model, known: [:])
        }
    }

    // MARK: - Device events

    private func handle(_ event: DeviceEvent) {
        switch event {
        case .openFailed(let info, .notPermitted):
            permissionFailures.insert(info.registryID)
        case .connected(let info, _), .disconnected(let info):
            permissionFailures.remove(info.registryID)
        case .openFailed:
            break
        }
        switch event {
        case .connected(let info, let transport):
            switch transport {
            case .receiver(let transport)?:
                connect(info, transport)
            case .cable(let transport)?:
                connectCable(info, transport)
            case nil:
                if info.kind == .cable { cableInterfaces.insert(info.registryID) }
            }
        case .openFailed(let info, let error):
            guard info.kind == .receiver else {
                cableInterfaces.insert(info.registryID)
                cablePermissionDenied = error == .notPermitted
                cableOpenMessage = Self.cableOpenFailure(error)
                return
            }
            dropSession()
            receiverID = info.registryID
            if error == .notPermitted {
                receiverState = .noPermission
            } else {
                receiverState = .noReceiver
                receiverMessage.set(ErrorText.openFailureMessage(for: error))
            }
        case .disconnected(let info):
            if info.kind == .cable {
                cableInterfaces.remove(info.registryID)
                if info.registryID == cableID || cableInterfaces.isEmpty { dropCable() }
                if cableInterfaces.isEmpty {
                    cablePermissionDenied = false
                    cableOpenMessage = nil
                }
            } else if info.registryID == receiverID {
                dropSession()
            }
        }
    }

    /// Why the cable could not be opened. On the Mac the text it has always had (a permission
    /// error, or the IOKit code as a cable error); elsewhere `ErrorText.openFailureMessage`.
    private static func cableOpenFailure(_ error: IOKitError) -> String {
        guard AppDirectories.Platform.current != .macOS else {
            return ErrorText.message(for: error == .notPermitted ? error : CableError.transport(code: error.code))
        }
        return ErrorText.openFailureMessage(for: error)
    }

    /// One session per receiver transport (it reads `inputReports` itself, once).
    private func connect(_ info: DeviceInfo, _ transport: any HIDTransport) {
        dropSession()
        let current = generation
        let session = KeyboardSession(transport: transport, idle: services.keyIdle())
        self.session = session
        receiverID = info.registryID
        awaitingIdentity = true
        identifyRetriesLeft = 1
        receiverState = .connecting
        sessionTasks = [
            Task { [weak self] in
                for await event in session.events { self?.handle(event, session, current) }
                self?.sessionEnded(current)
            },
            Task { [weak self] in
                await self?.identifyAndLoad(session, current)
                await self?.tickLoop(session, current)
            },
        ]
    }

    /// Forgets the session and everything read through it; back to cable or no receiver.
    private func dropSession() {
        generation += 1
        sessionTasks.forEach { $0.cancel() }
        sessionTasks = []
        session = nil
        identity = nil
        battery = nil
        receiverLighting = nil
        receiverSave?.close()
        receiverSave = nil
        receiverMessage.set(nil)
        receiverID = nil
        awaitingIdentity = false
        requestsInFlight = 0
        frameSinceLastPoll = false
        identifyRetryPending = false
        wakeNoticeAt = nil
        wakeRetryScheduled = false
        receiverState = .noReceiver
    }

    private func sessionEnded(_ current: Int) {
        if current == generation { dropSession() }
    }

    // MARK: - Session events

    private func handle(_ event: SessionEvent, _ session: KeyboardSession, _ current: Int) {
        guard current == generation else { return }
        diagnosticsLog.append(event)
        diagnostics = diagnosticsLog.lines
        switch event {
        case .battery(let status):
            apply(status)
        case .frame(let raw):
            frameSinceLastPoll = true
            if ConnectionNotice(raw) == .online, receiverState == .keyboardAsleep || receiverState == .connecting {
                wakeNoticeAt = Date()
            }
            if waitingForKeyboard, requestsInFlight == 0,
               AsleepRetry.shouldRetry(frameSeen: true, lastAttempt: lastAttempt, now: Date()) {
                wakeNoticeAt = nil
                sessionTasks.append(Task { await identifyAndLoad(session, current) })
            } else if waitingForKeyboard {
                retryAfterWakeNotice(session, current)
            }
        case .sent:
            break
        }
    }

    /// Asleep, or between the first identify and its one retry.
    private var waitingForKeyboard: Bool {
        receiverState == .keyboardAsleep || (receiverState == .connecting && identifyRetryPending)
    }

    /// The keyboard said it woke (`ConnectionNotice.online`) too soon after the last identify for
    /// `AsleepRetry` to allow another: one identify once its cooldown has passed. Each notice
    /// earns one, so late replies cannot start a loop.
    private func retryAfterWakeNotice(_ session: KeyboardSession, _ current: Int) {
        guard wakeNoticeAt != nil, !wakeRetryScheduled else { return }
        wakeNoticeAt = nil
        wakeRetryScheduled = true
        let delay = AsleepRetry.wakeRetryDelay(lastAttempt: lastAttempt, now: Date())
        sessionTasks.append(Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay + 0.2)) } catch { return }
            guard let self, current == self.generation else { return }
            self.wakeRetryScheduled = false
            guard self.waitingForKeyboard else { return }
            await self.identifyAndLoad(session, current)
        })
    }

    private func apply(_ status: BatteryStatus) {
        battery = status
        receiverMessage.batteryRead()
        recordBattery(status, identity: identity, model: identity.flatMap { ModelCatalog.model(for: $0.code) })
        if let alert = alertPolicy.evaluate(status) { Notifier.send(alert) }
    }

    // MARK: - Requests

    private func tracked<T: Sendable>(_ body: () async throws -> T) async rethrows -> T {
        let current = generation
        requestsInFlight += 1
        defer { if current == generation { requestsInFlight -= 1 } }
        return try await body()
    }

    /// Runs one request for the connection `current`; every failure is handled here.
    /// `fromBattery`: a message it leaves goes with the next battery reading.
    private func attempt<T: Sendable>(_ current: Int, surfaceSoftErrors: Bool = false, fromBattery: Bool = false,
                                      _ body: () async throws -> T) async -> T? {
        do {
            return try await body()
        } catch {
            fail(error, current, surfaceSoftErrors: surfaceSoftErrors, fromBattery: fromBattery)
            return nil
        }
    }

    private func fail(_ error: any Error, _ current: Int, surfaceSoftErrors: Bool = false, fromBattery: Bool = false) {
        guard current == generation else { return }
        switch error {
        case is CancellationError:
            return
        case SessionError.disconnected:
            dropSession()
        case let error as IOKitError where error == .notOpen:
            dropSession()
        case SessionError.noResponse, SessionError.userTyping:
            // Ignored until the next poll, unless the caller wants it logged (backup).
            if surfaceSoftErrors { receiverMessage.set(ErrorText.message(for: error), fromBattery: fromBattery) }
        default:
            receiverMessage.set(ErrorText.message(for: error), fromBattery: fromBattery)
        }
    }

    private func identifyAndLoad(_ session: KeyboardSession, _ current: Int) async {
        guard current == generation, requestsInFlight == 0 else { return }
        lastAttempt = Date()
        if identifyRetryPending {
            identifyRetryPending = false
            identifyRetriesLeft -= 1
        }
        requestsInFlight += 1
        defer { if current == generation { requestsInFlight -= 1 } }
        do {
            let identity = try await session.identify()
            guard current == generation else { return }
            wakeNoticeAt = nil
            awaitingIdentity = false
            receiverMessage.set(nil)
            self.identity = identity
            guard let model = ModelCatalog.model(for: identity.code) else {
                receiverState = .unknownModel(identity.code)
                return
            }
            receiverState = .connected(model)
            await loadInitial(session, current, identity, model)
        } catch SessionError.noResponse {
            guard current == generation else { return }
            awaitingIdentity = false
            receiverMessage.set(nil)
            receiverState = .keyboardAsleep
            // It woke while this identify waited (its reply came too late): ask once more.
            retryAfterWakeNotice(session, current)
        } catch {
            fail(error, current)
            // First identify interrupted: one retry after 30 s, or sooner on a frame.
            if current == generation, receiverState == .connecting, identifyRetriesLeft > 0,
               error as? SessionError == .userTyping || error as? SessionError == .deviceError {
                identifyRetryPending = true
                sessionTasks.append(Task { [weak self] in
                    do { try await Task.sleep(for: Self.identifyRetryDelay) } catch { return }
                    guard let self, self.identifyRetryPending else { return }
                    await self.identifyAndLoad(session, current)
                })
            }
        }
        guard current == generation else { return }
        frameSinceLastPoll = false
        lastAttempt = Date()
    }

    /// Battery, lighting (with the palettes, for a model that can be saved) and, if due, the
    /// automatic backup. Only for known models.
    private func loadInitial(_ session: KeyboardSession, _ current: Int, _ identity: Identity,
                             _ model: KeyboardModel) async {
        if let status = await attempt(current, fromBattery: true, { try await session.readBattery() }),
           current == generation {
            apply(status)
        }
        guard current == generation else { return }
        let saving = receiverConnection(session, model, identity.code)
        var known: [String: [UInt8]] = [:]
        if saving.writable {
            await saving.round(rereading: true)  // it may have changed while the keyboard slept
            known["lighting"] = saving.block
            known["palettes"] = saving.palettes
            known["keymap-0"] = saving.keymap
            known["perKeyRGB"] = saving.perKey?.bytes
        } else {
            let block = await attempt(current) { try await session.readBlock(.lighting) }
            guard current == generation else { return }
            known["lighting"] = block
            receiverLighting = block.flatMap { LightingSummary.parse($0) }
        }
        guard current == generation else { return }
        // By the receiver's own full backups: the ones made before each save, by cable or over
        // the receiver, do not count.
        let latest = BackupStore(root: services.backupRoot)
            .latestDate(channel: .receiver, holding: ["keymap-0", "keymap-1", "macros"])
        guard BackupSchedule.isDue(latest: latest, now: Date()) else {
            return
        }
        // A failed backup is logged once and not retried until the next connection.
        do {
            _ = try await performBackup(session, current, identity, model, known: known)
        } catch {
            fail(error, current, surfaceSoftErrors: true)
        }
    }

    /// The saving side of this receiver connection, for `model` (kept while the model and its
    /// code stay).
    private func receiverConnection(_ session: KeyboardSession, _ model: KeyboardModel,
                                    _ code: ModelCode) -> ReceiverConnection {
        if let receiverSave, receiverSave.model == model, receiverSave.code == code { return receiverSave }
        receiverSave?.close()
        let writer = ReceiverLightingWriter(link: session, backups: BackupStore(root: services.backupRoot),
                                            inFlight: saves.blocks)
        let connection = ReceiverConnection(model: model, link: writer, code: code,
                                            reference: KeymapReference(root: services.referenceRoot))
        receiverSave = connection
        receiverSaveConnections += 1
        return connection
    }

    /// The receiver's full backup; the blocks in `known` were just read for saving and are not
    /// read again.
    private func performBackup(_ session: KeyboardSession, _ current: Int, _ identity: Identity,
                               _ model: KeyboardModel, known: [String: [UInt8]]) async throws -> URL {
        let reads: [(key: String, block: Block, layer: UInt8)] = [
            ("keymap-0", .keymap, 0), ("keymap-1", .keymap, 1), ("perKeyRGB", .perKeyRGB, 0),
            ("macros", .macros, 0), ("lighting", .lighting, 0), ("palettes", .palettes, 0),
        ]
        var blocks: [String: [UInt8]] = [:]
        for read in reads {
            guard current == generation else { throw CancellationError() }
            if let block = known[read.key] {
                blocks[read.key] = block
            } else {
                blocks[read.key] = try await session.readBlock(read.block, layer: read.layer)
            }
        }
        guard current == generation else { throw CancellationError() }
        return try BackupStore(root: services.backupRoot).save(
            identity: identity, model: model, blocks: blocks,
            lighting: blocks["lighting"].flatMap { LightingSummary.parse($0, palette: blocks["palettes"]) },
            date: Date())
    }

    // MARK: - Periodic work

    /// One tick every 300 s: battery poll when connected, `identify()` retry when asleep for
    /// 10 min or when the first identify was interrupted. A busy session skips the tick, and so
    /// does a save by cable: nothing is asked of the keyboard by radio while it is being written
    /// by cable.
    private func tickLoop(_ session: KeyboardSession, _ current: Int) async {
        while !Task.isCancelled, current == generation {
            do { try await Task.sleep(for: Self.pollInterval) } catch { return }
            guard current == generation,
                  ReceiverTick.mayAsk(requestsInFlight: requestsInFlight, cableSaving: cableBusy) else { continue }
            // Nothing can be sent until the Tecla window is in front: no point waiting 10 s for
            // a quiet keyboard that cannot be confirmed. The next tick tries again.
            guard !services.waitingForWindowFocus() else { continue }
            switch receiverState {
            case .connected:
                await pollBattery(session, current)
                // What saving needs (the lighting, the keymap, the per-key colours), if it could
                // not be read yet (or a save left it unknown). Not if a save by cable began
                // meanwhile: the next tick reads.
                if current == generation, ReceiverTick.mayAsk(requestsInFlight: requestsInFlight, cableSaving: cableBusy),
                   let receiverSave, receiverSave.perKeySaveAvailability == .reading, receiverState != .keyboardAsleep {
                    await tracked { await receiverSave.round() }
                }
            case .keyboardAsleep:
                if AsleepRetry.shouldRetry(frameSeen: false, lastAttempt: lastAttempt, now: Date()) {
                    await identifyAndLoad(session, current)
                }
            default:
                if awaitingIdentity { await identifyAndLoad(session, current) }
            }
        }
    }

    /// Battery poll. `.userTyping`, `.noResponse` and `.deviceError` are ignored, except that a
    /// `.noResponse` with no frame since the previous poll triggers one `identify()` probe: if
    /// that gets no reply either, the keyboard is asleep (and `AsleepRetry` governs from there).
    private func pollBattery(_ session: KeyboardSession, _ current: Int) async {
        requestsInFlight += 1
        defer { if current == generation { requestsInFlight -= 1 } }
        let sawFrame = frameSinceLastPoll
        do {
            let status = try await session.readBattery()
            guard current == generation else { return }
            receiverMessage.set(nil)
            apply(status)
        } catch SessionError.noResponse {
            guard current == generation else { return }
            if KeyboardProbe.shouldProbe(pollNoResponse: true, frameSinceLastPoll: sawFrame) {
                await probe(session, current)
            }
        } catch SessionError.userTyping, SessionError.deviceError {
            // Ignored until the next poll.
        } catch {
            fail(error, current)
        }
        guard current == generation else { return }
        frameSinceLastPoll = false
    }

    private func probe(_ session: KeyboardSession, _ current: Int) async {
        lastAttempt = Date()
        do {
            _ = try await session.identify()
            guard current == generation else { return }
            receiverMessage.set(nil)
        } catch SessionError.noResponse {
            guard current == generation, KeyboardProbe.isAsleep(probeNoResponse: true) else { return }
            battery = nil
            receiverLighting = nil
            receiverSave?.forget()
            receiverMessage.set(nil)
            receiverState = .keyboardAsleep
        } catch SessionError.userTyping, SessionError.deviceError {
            // Inconclusive: stay connected until the next poll.
        } catch {
            fail(error, current)
        }
        lastAttempt = Date()
    }

    // MARK: - Cable

    /// One `CableConnection` per opened cable interface (`CableConnection.run`: identity, then
    /// the battery and the reads, every 30 s).
    private func connectCable(_ info: DeviceInfo, _ transport: any CableTransport) {
        dropCable()
        cableInterfaces.insert(info.registryID)
        cableID = info.registryID
        cablePermissionDenied = false
        cableOpenMessage = nil
        let writer = CableLightingWriter(transport: transport, idle: services.keyIdle(),
                                         backups: BackupStore(root: services.backupRoot))
        let connection = CableConnection(link: writer, reference: KeymapReference(root: services.referenceRoot))
        connection.mayReadNow = { [services] in !services.waitingForWindowFocus() }
        connection.onBattery = { [weak self, weak connection] status, raw, remeasured in
            guard let self, let connection else { return }
            cableBatteryRead(status, raw: raw, remeasured: remeasured, on: connection)
        }
        cable = connection
        cableConnections += 1
        cableTask = Task { await connection.run() }
    }

    /// Forgets the cable connection and everything read through it. The last save's result
    /// stays (`cableResult`).
    private func dropCable() {
        if let cable, let key = Self.keyboardKey(of: cable), let perKey = cable.perKey {
            litKeysByKeyboard[key] = perKey.litIndices.count
        }
        cable?.close()
        cableTask?.cancel()
        cableTask = nil
        cable = nil
        cableID = nil
    }

    private func cableBatteryRead(_ status: BatteryStatus, raw: [UInt8], remeasured: Bool,
                                  on connection: CableConnection) {
        guard connection === cable else { return }
        diagnosticsLog.appendCableBattery(raw)
        diagnostics = diagnosticsLog.lines
        recordBattery(status, identity: connection.identity, model: connection.model, remeasured: remeasured)
        if let alert = alertPolicy.evaluate(status) { Notifier.send(alert) }
    }

    // MARK: - Recognised keyboards and battery history

    /// Offers every reading, repeats included, to its keyboard's history (its own rule decides
    /// what is stored; a cable re-measure may teach the model's charge rate), moves the battery
    /// clock and sends «Teclado cargado» once per charge. A reading with no identity or model
    /// is not kept. Returns whether it had a keyboard.
    @discardableResult
    private func recordBattery(_ status: BatteryStatus, identity: Identity?, model: KeyboardModel?,
                               remeasured: Bool = false, now: Date = Date()) -> Bool {
        batteryClock = now
        guard let key = BatteryHistory.keyboardKey(identity: identity, model: model) else { return false }
        batteryHistory.record(status, keyboard: key, model: model, at: now, remeasured: remeasured)
        if chargePolicy.evaluate(status, keyboard: key) { Notifier.sendChargeComplete(model: model) }
        return true
    }
}

/// What a save writes: each tab shows only the result of its own saves.
enum SaveSubject: Equatable {
    case lighting, keys, macros
    /// «Restaurar…» in «Copias»: key map and macros from a backup.
    case restore
}

/// The result line of the last save and the confirmed-save counters, by what each save wrote.
/// Each save carries its own subject from start to end, so a key save never resets the lighting
/// draft or shows its result in «Iluminación», nor the reverse.
struct SaveResults: Equatable {
    struct Shown: Equatable {
        let text: String
        let isError: Bool
        let subject: SaveSubject
        /// For a restore: the keys the library left as they were, each with its reason
        /// (`CableRestoreOutcome.skips`).
        var skips: [RestoreSkip] = []
    }

    /// «Guardado y comprobado», or the error of the last save; kept until the next save starts.
    private(set) var shown: Shown?
    /// Grow by one with each confirmed save of that subject on the connection shown.
    private(set) var confirmedSaves = 0
    private(set) var confirmedKeymapSaves = 0
    private(set) var confirmedMacroSaves = 0

    var lightingResult: Shown? { result(of: .lighting) }
    var keysResult: Shown? { result(of: .keys) }
    var macrosResult: Shown? { result(of: .macros) }
    var restoreResult: Shown? { result(of: .restore) }

    private func result(of subject: SaveSubject) -> Shown? { shown?.subject == subject ? shown : nil }

    /// A save passed its checks and starts: the last result goes, whatever it was of (it shows
    /// only in its own place, and one save runs at a time).
    mutating func start() {
        shown = nil
    }

    /// A save of `subject` was not made, for `text`.
    mutating func refuse(_ text: String, subject: SaveSubject) {
        shown = Shown(text: text, isError: true, subject: subject)
    }

    /// A save of `subject` ended; `current`: on the connection the window shows.
    mutating func finish(_ outcome: CableSaveOutcome, subject: SaveSubject, current: Bool) {
        if !outcome.isError, current {
            switch subject {
            case .lighting: confirmedSaves += 1
            case .keys: confirmedKeymapSaves += 1
            case .macros: confirmedMacroSaves += 1
            // The editors follow the key map and the macro page the restore leaves.
            case .restore: break
            }
        }
        shown = Shown(text: outcome.text, isError: outcome.isError, subject: subject)
    }

    /// A restore ended: its result, with the keys it left alone.
    mutating func finish(_ outcome: CableRestoreOutcome, current: Bool) {
        finish(outcome.outcome, subject: .restore, current: current)
        shown?.skips = outcome.skips
    }
}
