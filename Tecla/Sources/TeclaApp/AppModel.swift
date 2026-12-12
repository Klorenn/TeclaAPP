import Foundation
import Observation
import TeclaKit

/// Thin glue between the IOKit monitor, one `KeyboardSession` per receiver connection and the
/// menu. Decisions live in TeclaKit (`BackupSchedule`, `AsleepRetry`, `DiagnosticsLog`,
/// `BatteryAlertPolicy`, `StatusFormatter`).
@MainActor @Observable
final class AppModel {
    private(set) var state: KeyboardState = .noReceiver
    private(set) var battery: BatteryStatus?
    private(set) var lighting: LightingSummary?
    private(set) var identity: Identity?
    private(set) var diagnostics: [String] = []
    private(set) var session: KeyboardSession?
    /// Extra line under the status: connection in progress, or the last error as `ErrorText`.
    private(set) var message: String?

    @ObservationIgnored private let monitor = IOKitDeviceMonitor()
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var sessionTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var started = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var receiverID: UInt64?
    @ObservationIgnored private var cableConnected = false
    @ObservationIgnored private var awaitingIdentity = false
    @ObservationIgnored private var requestsInFlight = 0
    @ObservationIgnored private var frameSinceLastPoll = false
    @ObservationIgnored private var identifyRetriesLeft = 0
    @ObservationIgnored private var identifyRetryPending = false
    @ObservationIgnored private var lastAttempt = Date.distantPast
    @ObservationIgnored private var alertPolicy = BatteryAlertPolicy()
    @ObservationIgnored private var diagnosticsLog = DiagnosticsLog()

    private static let pollInterval: Duration = .seconds(300)
    private static let identifyRetryDelay: Duration = .seconds(30)

    func start() {
        guard !started else { return }
        started = true
        Notifier.requestAuthorization()
        if !InputMonitoringAccess.request() { state = .noPermission }
        // The stream must be read for the whole run: ending the iteration closes the receiver.
        let events = monitor.events()
        monitorTask = Task { [weak self] in
            for await event in events { self?.handle(event) }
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
            if info.kind == .cable {
                cableConnected = true
                if receiverID == nil { state = .cable }
            } else if let transport {
                connect(info, transport)
            }
        case .openFailed(let info, let error):
            guard info.kind == .receiver else { return }
            dropSession()
            receiverID = info.registryID
            if error == .notPermitted {
                state = .noPermission
            } else {
                state = cableConnected ? .cable : .noReceiver
                message = ErrorText.message(for: error)
            }
        case .disconnected(let info):
            if info.kind == .cable {
                cableConnected = false
                if state == .cable { state = .noReceiver }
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
        state = .connecting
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
        state = cableConnected ? .cable : .noReceiver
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
            let waiting = state == .keyboardAsleep || (state == .connecting && identifyRetryPending)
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
                state = .unknownModel(identity.code)
                return
            }
            state = .connected(model)
            await loadInitial(session, current, identity, model)
        } catch SessionError.noResponse {
            guard current == generation else { return }
            awaitingIdentity = false
            message = nil
            state = .keyboardAsleep
        } catch {
            fail(error, current)
            // First identify interrupted: one retry after 30 s, or sooner on a frame.
            if current == generation, state == .connecting, identifyRetriesLeft > 0,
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
        lighting = block.flatMap(LightingSummary.parse)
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
            lighting: blocks["lighting"].flatMap(LightingSummary.parse), date: Date())
    }

    // MARK: - Periodic work

    /// One tick every 300 s: battery poll when connected, `identify()` retry when asleep for
    /// 10 min or when the first identify was interrupted. A busy session skips the tick.
    private func tickLoop(_ session: KeyboardSession, _ current: Int) async {
        while !Task.isCancelled, current == generation {
            do { try await Task.sleep(for: Self.pollInterval) } catch { return }
            guard current == generation, requestsInFlight == 0 else { continue }
            switch state {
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
            state = .keyboardAsleep
        } catch SessionError.userTyping, SessionError.deviceError {
            // Inconclusive: stay connected until the next poll.
        } catch {
            fail(error, current)
        }
        lastAttempt = Date()
    }
}
