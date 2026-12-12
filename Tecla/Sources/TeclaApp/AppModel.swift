import Foundation
import Observation
import TeclaKit

/// Thin glue between the IOKit monitor, one `KeyboardSession` per receiver connection, one
/// `CableLightingWriter` per cable connection and the menu. Decisions live in TeclaKit
/// (`BackupSchedule`, `AsleepRetry`, `DiagnosticsLog`, `BatteryAlertPolicy`, `StatusFormatter`).
@MainActor @Observable
final class AppModel {
    /// What the receiver path knows. `state` combines it with the cable.
    private(set) var receiverState: KeyboardState = .noReceiver
    /// Battery read through the receiver.
    private(set) var battery: BatteryStatus?
    private(set) var lighting: LightingSummary?
    private(set) var identity: Identity?
    private(set) var diagnostics: [String] = []
    private(set) var session: KeyboardSession?
    /// Extra line under the status: connection in progress, or the last error as `ErrorText`.
    private(set) var message: String?

    /// Matched cable interfaces (registry IDs), opened or not.
    private(set) var cableInterfaces: Set<UInt64> = []
    /// Identity read by cable on the current cable connection.
    private(set) var cableIdentity: Identity?
    /// Battery read by cable (0x87).
    private(set) var cableBattery: BatteryStatus?
    /// Last cable problem as `ErrorText`, or a note about the model.
    private(set) var cableMessage: String?
    /// The cable interface could not be opened for lack of Input Monitoring.
    private(set) var cablePermissionDenied = false
    /// Lighting block and palette read by cable (0x84, 0x8A), or confirmed by the last save.
    private(set) var cableLighting: LightingSummary?
    /// Per-key colours read by cable (0x86), or confirmed by the last per-key save.
    private(set) var cablePerKey: PerKeyColors?
    /// Layer 0 of the keymap read by cable (0x83, 504 bytes), once per connection: which key each
    /// colour index lights (`KeyIndexMap`). Never written.
    private(set) var cableKeymap: [UInt8]?
    /// `cableKeymap` parsed once for each physical layout of the drawing.
    private(set) var cableKeyMaps: [PhysicalLayout: KeyIndexMap] = [:]
    /// What the keymap says about itself for `estado.txt`: read, and any index that repeats a key.
    private(set) var cableKeymapNote: String?
    /// A save by cable is running.
    private(set) var cableBusy = false
    /// «Guardado y comprobado», or the error of the last save, while the cable stays connected.
    private(set) var cableResult: String?
    private(set) var cableResultIsError = false
    /// The last save by cable in this run, with its time, for `estado.txt`.
    private(set) var lastCableSave: String?
    /// Counts confirmed saves, so the window can reset its draft to what was saved.
    private(set) var cableSaves = 0
    /// The user confirmed the first save of this run.
    var cableSaveConfirmed = false
    /// AULA keyboards Tecla recognises but cannot configure (`IOKitPresenceWatcher`, never opened).
    private(set) var recognizedKeyboards: [RecognizedKeyboard] = []
    /// The time the battery texts are written for (menu and `estado.txt`): moved at every
    /// reading and every minute, so «cargando desde hace…» and the countdown keep up.
    private(set) var batteryClock = Date()

    @ObservationIgnored private let monitor = IOKitDeviceMonitor(openCable: true)
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var sessionTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var started = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var receiverID: UInt64?
    @ObservationIgnored private var cableWriter: CableLightingWriter?
    @ObservationIgnored private var cableID: UInt64?
    @ObservationIgnored private var cableTask: Task<Void, Never>?
    @ObservationIgnored private var cableGeneration = 0
    @ObservationIgnored private var awaitingIdentity = false
    @ObservationIgnored private var requestsInFlight = 0
    @ObservationIgnored private var frameSinceLastPoll = false
    @ObservationIgnored private var identifyRetriesLeft = 0
    @ObservationIgnored private var identifyRetryPending = false
    @ObservationIgnored private var lastAttempt = Date.distantPast
    @ObservationIgnored private var alertPolicy = BatteryAlertPolicy()
    @ObservationIgnored private var diagnosticsLog = DiagnosticsLog()
    @ObservationIgnored private let presenceWatcher = IOKitPresenceWatcher()
    @ObservationIgnored private var presenceTask: Task<Void, Never>?
    @ObservationIgnored private var batteryHistory = BatteryHistory(url: BatteryHistory.defaultURL)
    @ObservationIgnored private var chargePolicy = ChargeCompletePolicy()
    /// The next cable battery reading is the firmware's new measure after a (re)connect.
    @ObservationIgnored private var cableRemeasure = false
    @ObservationIgnored private var clockTask: Task<Void, Never>?

    private static let pollInterval: Duration = .seconds(300)
    private static let identifyRetryDelay: Duration = .seconds(30)

    /// The receiver's state while it reaches the keyboard; otherwise the cable's, when one is
    /// plugged in (a keyboard on its cable has its radio off).
    var state: KeyboardState {
        switch receiverState {
        case .connected, .unknownModel: return receiverState
        default: break
        }
        guard !cableInterfaces.isEmpty else { return recognizedState ?? receiverState }
        if cablePermissionDenied, cableWriter == nil { return .noPermission }
        return .cable(cableModel)
    }

    /// The model identified by cable, if it is in the catalog.
    var cableModel: KeyboardModel? { cableIdentity.flatMap { ModelCatalog.model(for: $0.code) } }

    /// The battery of whichever link `state` shows.
    var currentBattery: BatteryStatus? {
        if case .cable = state { cableBattery } else { battery }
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
    /// (`BatteryHistory`, by identity) and its model's charge rate, as of `batteryClock`.
    var batteryEstimate: BatteryEstimate? {
        let model = currentIdentity.flatMap { ModelCatalog.model(for: $0.code) }
        guard let key = BatteryHistory.keyboardKey(identity: currentIdentity, model: model) else { return nil }
        return batteryHistory.estimate(for: key, model: model, now: batteryClock)
    }

    /// The lighting read by cable when there is one (it comes straight from the keyboard),
    /// otherwise the receiver's while the state shows the receiver.
    var savedLighting: LightingSummary? { cableLighting ?? (isOnCable ? nil : lighting) }

    /// A cable is open and identified as a model that shares the F99 Pro's effect list.
    private var cableModelWritable: Bool {
        cableWriter != nil && cableModel.map(CableSafetyGate.writableModels.contains) == true
    }

    /// Whether «Aplicar» can save by cable now: only after the lighting has been read by cable,
    /// so the controls start from what the keyboard holds.
    var cableSaveAvailability: CableSaveAvailability {
        if cableBusy { return .saving }
        guard cableWriter != nil else { return .needsCable }
        guard cableIdentity != nil else { return .identifying }
        guard cableModelWritable else { return .unsupported }
        return cableLighting == nil ? .reading : .ready
    }

    /// Whether «Aplicar» can save per-key colours by cable now: as `cableSaveAvailability`, and
    /// only once the keymap and the per-key colours have been read by cable.
    var perKeySaveAvailability: CableSaveAvailability {
        let lighting = cableSaveAvailability
        guard lighting == .ready else { return lighting }
        return cableKeymap == nil || cablePerKey == nil ? .reading : .ready
    }

    /// Saves the per-key colours by cable, switching the keyboard to «Personalizado» first if it
    /// is on another effect: one backup, the writes, rereads and comparisons
    /// (`CableLightingWriter.applyPerKey`). Like `applyLighting` otherwise.
    func applyPerKey(_ colors: PerKeyColors, beforeSending: @MainActor () async -> Void) async {
        guard perKeySaveAvailability == .ready, let writer = cableWriter else { return }
        let current = cableGeneration
        cableBusy = true
        cableResult = nil
        defer { cableBusy = false }
        await beforeSending()
        let outcome: String
        do {
            let receipt = try await writer.applyPerKey(colors, ensureCustomMode: true)
            if current == cableGeneration {
                cableLighting = LightingSummary.parse(receipt.lighting.block, palette: receipt.lighting.palette)
                cablePerKey = receipt.perKey
                cableSaves += 1
            }
            outcome = Self.savedText(receipt)
            cableResultIsError = false
            lastCableSave = "\(Self.timestamp()) · Colores por tecla · \(outcome)" + Self.backupNote(receipt)
        } catch {
            // The keyboard may hold part of the change: read both again on the next 30 s round.
            if case CableError.writeNotConfirmed = error, current == cableGeneration {
                cableLighting = nil
                cablePerKey = nil
            }
            outcome = ErrorText.message(for: error)
            cableResultIsError = true
            lastCableSave = "\(Self.timestamp()) · Colores por tecla · \(outcome)"
        }
        cableResult = outcome
    }

    /// Saves the lighting by cable: backup, write, reread and compare (`CableLightingWriter`).
    /// `beforeSending` runs once the save is marked busy and before the first cable send (it
    /// stops the receiver preview). The result goes to `cableResult` and `lastCableSave`.
    func applyLighting(_ change: LightingChange, color: KeyColor?,
                       beforeSending: @MainActor () async -> Void) async {
        guard cableSaveAvailability == .ready, let writer = cableWriter else { return }
        let current = cableGeneration
        cableBusy = true
        cableResult = nil
        defer { cableBusy = false }
        await beforeSending()
        let outcome: String
        do {
            let receipt = try await writer.apply(change, color: color.map { ($0.r, $0.g, $0.b) })
            if current == cableGeneration {
                cableLighting = LightingSummary.parse(receipt.lighting.block, palette: receipt.lighting.palette)
                cableSaves += 1
            }
            outcome = Self.savedText(receipt)
            cableResultIsError = false
            lastCableSave = "\(Self.timestamp()) · \(outcome)" + Self.backupNote(receipt)
        } catch {
            // The keyboard may hold part of the change: read it again on the next 30 s round.
            if case CableError.writeNotConfirmed = error, current == cableGeneration { cableLighting = nil }
            // Shown even if the cable went away meanwhile: it says where the backup is.
            outcome = ErrorText.message(for: error)
            cableResultIsError = true
            lastCableSave = "\(Self.timestamp()) · \(outcome)"
        }
        cableResult = outcome
    }

    /// «Guardado y comprobado», or «Ya estaba así; no se envió nada» when the keyboard already
    /// held it all (no backup was made).
    private static func savedText(_ receipt: CableSaveReceipt) -> String {
        receipt.wroteAnything ? "Guardado y comprobado" : "Ya estaba así; no se envió nada"
    }

    private static func backupNote(_ receipt: CableSaveReceipt) -> String {
        receipt.backup.map { " · copia previa \($0.lastPathComponent)" } ?? ""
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
        Notifier.requestAuthorization()
        if !InputMonitoringAccess.request() { receiverState = .noPermission }
        // The stream must be read for the whole run: ending the iteration closes the receiver.
        let events = monitor.events()
        monitorTask = Task { [weak self] in
            for await event in events { self?.handle(event) }
        }
        let keyboards = presenceWatcher.keyboards()
        presenceTask = Task { [weak self] in
            for await list in keyboards { self?.recognizedKeyboards = list }
        }
        clockTask = Task { [weak self] in
            while (try? await Task.sleep(for: .seconds(60))) != nil {
                guard let self else { return }
                batteryClock = Date()
            }
        }
    }

    /// Reads every block and saves a backup (also used by the settings window).
    func backupNow() async throws -> URL {
        guard let session else { throw SessionError.disconnected }
        guard let identity else { throw AppError.notIdentified }
        guard let model = ModelCatalog.model(for: identity.code) else { throw AppError.unknownModel }
        return try await tracked {
            try await self.performBackup(session, generation, identity, model, lightingBlock: nil)
        }
    }

    // MARK: - Device events

    private func handle(_ event: DeviceEvent) {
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
                cableMessage = ErrorText.message(for: error == .notPermitted ? error : CableError.transport(code: error.code))
                return
            }
            dropSession()
            receiverID = info.registryID
            if error == .notPermitted {
                receiverState = .noPermission
            } else {
                receiverState = .noReceiver
                message = ErrorText.message(for: error)
            }
        case .disconnected(let info):
            if info.kind == .cable {
                cableInterfaces.remove(info.registryID)
                if info.registryID == cableID || cableInterfaces.isEmpty { dropCable() }
                if cableInterfaces.isEmpty {
                    cablePermissionDenied = false
                    cableMessage = nil
                }
            } else if info.registryID == receiverID {
                dropSession()
            }
        }
    }

    /// One session per receiver transport (it reads `inputReports` itself, once).
    private func connect(_ info: DeviceInfo, _ transport: any HIDTransport) {
        dropSession()
        let current = generation
        let session = KeyboardSession(transport: transport, idle: SystemKeyIdle())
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
        lighting = nil
        message = nil
        receiverID = nil
        awaitingIdentity = false
        requestsInFlight = 0
        frameSinceLastPoll = false
        identifyRetryPending = false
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
        case .frame:
            frameSinceLastPoll = true
            let waiting = receiverState == .keyboardAsleep || (receiverState == .connecting && identifyRetryPending)
            if waiting, requestsInFlight == 0,
               AsleepRetry.shouldRetry(frameSeen: true, lastAttempt: lastAttempt, now: Date()) {
                sessionTasks.append(Task { await identifyAndLoad(session, current) })
            }
        case .sent:
            break
        }
    }

    private func apply(_ status: BatteryStatus) {
        battery = status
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
    private func attempt<T: Sendable>(_ current: Int, surfaceSoftErrors: Bool = false,
                                      _ body: () async throws -> T) async -> T? {
        do {
            return try await body()
        } catch {
            fail(error, current, surfaceSoftErrors: surfaceSoftErrors)
            return nil
        }
    }

    private func fail(_ error: any Error, _ current: Int, surfaceSoftErrors: Bool = false) {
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
            if surfaceSoftErrors { message = ErrorText.message(for: error) }
        default:
            message = ErrorText.message(for: error)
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
            awaitingIdentity = false
            message = nil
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
            message = nil
            receiverState = .keyboardAsleep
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

    /// Battery, lighting summary and, if due, the automatic backup. Only for known models.
    private func loadInitial(_ session: KeyboardSession, _ current: Int, _ identity: Identity,
                             _ model: KeyboardModel) async {
        if let status = await attempt(current, { try await session.readBattery() }), current == generation {
            apply(status)
        }
        guard current == generation else { return }
        let block = await attempt(current) { try await session.readBlock(.lighting) }
        guard current == generation else { return }
        lighting = block.flatMap { LightingSummary.parse($0) }
        guard BackupSchedule.isDue(latest: BackupStore(root: BackupStore.defaultRoot).latestDate(), now: Date()) else {
            return
        }
        // A failed backup is logged once and not retried until the next connection.
        do {
            _ = try await performBackup(session, current, identity, model, lightingBlock: block)
        } catch {
            fail(error, current, surfaceSoftErrors: true)
        }
    }

    private func performBackup(_ session: KeyboardSession, _ current: Int, _ identity: Identity,
                               _ model: KeyboardModel, lightingBlock: [UInt8]?) async throws -> URL {
        let reads: [(key: String, block: Block, layer: UInt8)] = [
            ("keymap-0", .keymap, 0), ("keymap-1", .keymap, 1), ("perKeyRGB", .perKeyRGB, 0),
            ("macros", .macros, 0), ("lighting", .lighting, 0), ("palettes", .palettes, 0),
        ]
        var blocks: [String: [UInt8]] = [:]
        for read in reads {
            guard current == generation else { throw CancellationError() }
            if read.key == "lighting", let lightingBlock {
                blocks[read.key] = lightingBlock
            } else {
                blocks[read.key] = try await session.readBlock(read.block, layer: read.layer)
            }
        }
        guard current == generation else { throw CancellationError() }
        return try BackupStore(root: BackupStore.defaultRoot).save(
            identity: identity, model: model, blocks: blocks,
            lighting: blocks["lighting"].flatMap { LightingSummary.parse($0, palette: blocks["palettes"]) },
            date: Date())
    }

    // MARK: - Periodic work

    /// One tick every 300 s: battery poll when connected, `identify()` retry when asleep for
    /// 10 min or when the first identify was interrupted. A busy session skips the tick.
    private func tickLoop(_ session: KeyboardSession, _ current: Int) async {
        while !Task.isCancelled, current == generation {
            do { try await Task.sleep(for: Self.pollInterval) } catch { return }
            guard current == generation, requestsInFlight == 0 else { continue }
            switch receiverState {
            case .connected:
                await pollBattery(session, current)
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
            message = nil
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
            message = nil
        } catch SessionError.noResponse {
            guard current == generation, KeyboardProbe.isAsleep(probeNoResponse: true) else { return }
            battery = nil
            lighting = nil
            message = nil
            receiverState = .keyboardAsleep
        } catch SessionError.userTyping, SessionError.deviceError {
            // Inconclusive: stay connected until the next poll.
        } catch {
            fail(error, current)
        }
        lastAttempt = Date()
    }

    // MARK: - Cable

    private static let cableIdentifyRetry: Duration = .seconds(30)

    /// One writer per opened cable interface: identity, then the battery every 300 s.
    private func connectCable(_ info: DeviceInfo, _ transport: any CableTransport) {
        dropCable()
        cableInterfaces.insert(info.registryID)
        cableID = info.registryID
        cablePermissionDenied = false
        cableMessage = nil
        let current = cableGeneration
        let writer = CableLightingWriter(transport: transport, idle: SystemKeyIdle(),
                                         backups: BackupStore(root: BackupStore.defaultRoot))
        cableWriter = writer
        cableRemeasure = true
        cableTask = Task { [weak self] in await self?.runCable(writer, current) }
    }

    /// Forgets the cable connection and everything read through it.
    private func dropCable() {
        cableGeneration += 1
        cableTask?.cancel()
        cableTask = nil
        cableWriter = nil
        cableID = nil
        cableIdentity = nil
        cableBattery = nil
        cableLighting = nil
        cablePerKey = nil
        cableKeymap = nil
        cableKeyMaps = [:]
        cableKeymapNote = nil
        cableResult = nil
    }

    /// Identity first, then the battery every 300 s (60 s while charging, `BatteryPolling`) and,
    /// for a listed model, the lighting and the per-key colours once (again after a save that
    /// could not be confirmed; a confirmed save brings its own reread) and the keymap once.
    /// Wakes every 30 s, so whatever has not been read yet (or failed, e.g. while the user
    /// typed) is tried again within 30 s.
    private func runCable(_ writer: CableLightingWriter, _ current: Int) async {
        var lastBattery: ContinuousClock.Instant?
        while current == cableGeneration, !Task.isCancelled {
            if cableIdentity == nil { await identifyCable(writer, current) }
            guard current == cableGeneration else { return }
            if lastBattery.map({ ContinuousClock.now - $0 >= cablePollInterval }) ?? true,
               await pollCableBattery(writer, current) {
                lastBattery = .now
            }
            guard current == cableGeneration else { return }
            if cableModelWritable, cableLighting == nil { await readCableLighting(writer, current) }
            guard current == cableGeneration else { return }
            if cableModelWritable, cableKeymap == nil || cablePerKey == nil { await readCablePerKey(writer, current) }
            do { try await Task.sleep(for: Self.cableIdentifyRetry) } catch { return }
        }
    }

    private func identifyCable(_ writer: CableLightingWriter, _ current: Int) async {
        do {
            let identity = try await writer.identify()
            guard current == cableGeneration else { return }
            cableIdentity = identity
            cableMessage = ModelCatalog.model(for: identity.code) == nil
                ? "Modelo desconocido por cable · código \(identity.code.hex)" : nil
        } catch CableError.userTyping {
            // Tried again on the next round, without a message.
        } catch {
            failCable(error, current)
        }
    }

    private func readCableLighting(_ writer: CableLightingWriter, _ current: Int) async {
        do {
            let read = try await writer.read()
            guard current == cableGeneration, !cableBusy else { return }
            cableLighting = LightingSummary.parse(read.block, palette: read.palette)
        } catch CableError.userTyping {
            // Tried again on the next round.
        } catch {
            failCable(error, current)
        }
    }

    /// The keymap (0x83), only once per connection, then the per-key colours (0x86).
    private func readCablePerKey(_ writer: CableLightingWriter, _ current: Int) async {
        do {
            if cableKeymap == nil {
                let keymap = try await writer.readKeymap()
                guard current == cableGeneration else { return }
                cableKeymap = keymap
                cableKeyMaps = Dictionary(uniqueKeysWithValues: PhysicalLayout.allCases.compactMap { physical in
                    KeyIndexMap.parse(keymap, physical: physical).map { (physical, $0) }
                })
                cableKeymapNote = KeyIndexMap.note(for: keymap)
            }
            let colors = try await writer.readPerKey()
            guard current == cableGeneration, !cableBusy else { return }
            cablePerKey = colors
        } catch CableError.userTyping {
            // Tried again on the next round.
        } catch {
            failCable(error, current)
        }
    }

    /// Whether the battery was read. Only once identified as a model in the catalog (the gate
    /// refuses 0x87 before); skipped while a save runs (the writer would queue it behind the
    /// save anyway).
    private func pollCableBattery(_ writer: CableLightingWriter, _ current: Int) async -> Bool {
        guard !cableBusy, cableModel != nil else { return false }
        do {
            let (status, raw) = try await writer.readBatteryReply()
            guard current == cableGeneration else { return false }
            diagnosticsLog.appendCableBattery(raw)
            diagnostics = diagnosticsLog.lines
            cableBattery = status
            if recordBattery(status, identity: cableIdentity, model: cableModel, remeasured: cableRemeasure) {
                cableRemeasure = false
            }
            if cableModel != nil { cableMessage = nil }
            if let alert = alertPolicy.evaluate(status) { Notifier.send(alert) }
            return true
        } catch CableError.userTyping {
            return false  // tried again in 30 s
        } catch {
            failCable(error, current)
            return false
        }
    }

    private func failCable(_ error: any Error, _ current: Int) {
        guard current == cableGeneration, !(error is CancellationError) else { return }
        cableMessage = ErrorText.message(for: error)
    }

    // MARK: - Recognised keyboards and battery history

    /// The first recognised keyboard, only while neither the receiver nor the cable has one:
    /// no receiver, or no permission with no receiver seen (nothing to open anyway).
    private var recognizedState: KeyboardState? {
        guard let keyboard = recognizedKeyboards.first,
              receiverState == .noReceiver || (receiverState == .noPermission && receiverID == nil)
        else { return nil }
        return .recognized(keyboard.name, wireless: keyboard.wireless)
    }

    /// Every 60 s while the cable battery charges, 300 s otherwise (`BatteryPolling`).
    private var cablePollInterval: Duration { BatteryPolling.cableInterval(cableBattery) }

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
