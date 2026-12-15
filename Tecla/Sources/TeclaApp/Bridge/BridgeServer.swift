import Foundation
import Observation
import TeclaKit

/// How the bridge reaches the key-idle detection (`SystemKeyIdle`), so the tests can watch it.
@MainActor
struct WindowSignalSink {
    /// `keyActivity` (`SystemKeyIdle.windowKeyActivity(down:)`).
    var keyActivity: @MainActor (Bool) -> Void
    /// `windowFocus` (`SystemKeyIdle.windowFocus(_:)`).
    var focus: @MainActor (Bool) -> Void
    /// Tecla only talks to the keyboard while its window is in front (`SystemKeyIdle.needsWindowFocus`).
    var needsWindowFocus: @MainActor () -> Bool

    static var system: WindowSignalSink {
        WindowSignalSink(keyActivity: { SystemKeyIdle.windowKeyActivity(down: $0) },
                         focus: { SystemKeyIdle.windowFocus($0) },
                         needsWindowFocus: { SystemKeyIdle.needsWindowFocus })
    }
}

/// What the bridge is set up with besides the model.
@MainActor
struct BridgeConfig {
    /// `app.demo`: the simulated keyboard.
    var demo = false
    var blade: BuiltInKeyboardModel?
    var platform = AppDirectories.Platform.current
    var signals = WindowSignalSink.system
    /// Times the `state` throttle and the wait for saves on quitting.
    var clock: any CableClock = ContinuousCableClock()
}

/// The core's side of desktop/PUENTE.md: reads requests in arrival order, runs them on the model,
/// and sends `reply`, `strings`, `state` and `notify`. Owns the one `AppModel`, the one
/// `AppPreferences` and the lighting draft (`LightingSession`).
///
/// `state`: after every accepted request but `keyActivity` and `windowFocus`, right after its
/// `reply`, whether anything changed or not; and on its own whenever the model, the preferences
/// or the draft change (observation), at most one every `throttle`.
@MainActor
final class BridgeServer {
    static let throttle: Duration = .milliseconds(50)
    static let protocolVersion = 1

    let model: AppModel
    let prefs: AppPreferences
    let config: BridgeConfig
    let lighting: LightingSession
    private let io: any BridgeIO
    private let preview: PreviewController

    /// «Hacer copia ahora» is running, and how the last one ended.
    private(set) var backupBusy = false
    private(set) var backupResult: (text: String, isError: Bool)?

    /// Spontaneous `state`s only once the first one went out (after `hello`).
    private var stateSent = false
    private var lastStateAt: Duration?
    /// Grows with each `state` sent: a change seen by an older one is already in a newer one.
    private var statesSent = 0
    private var pendingState: Task<Void, Never>?
    private var quitting = false
    /// The backups on disk, read again when they may have changed (`backupList`).
    private var backups: [BackupManifest] = []
    private var backupsReadAt: Duration?
    private var backupsSeenResult: SaveResults.Shown?

    init(model: AppModel, prefs: AppPreferences, io: any BridgeIO, config: BridgeConfig = BridgeConfig()) {
        self.model = model
        self.prefs = prefs
        self.io = io
        self.config = config
        preview = PreviewController { [model] in
            // Never while a save runs, by cable or over the receiver (as the Mac's window).
            if case .connected = model.state, !model.saveBusy { model.session } else { nil }
        }
        lighting = LightingSession(model: model, preview: preview, platform: config.platform)
    }

    /// Reads requests until `quit` or the end of the input, then quits like the Mac does: the
    /// saves are cancelled and waited for (a block on its way is never cut, 15 s at most
    /// otherwise), the unanswered language and appearance are saved, and the `reply` to `quit`
    /// goes last. Returns when the core may exit.
    var aulaPresent: Bool {
        switch model.state {
        case .connected, .cable, .noPermission, .keyboardAsleep, .connecting: true
        default: false
        }
    }

    var builtInSelected: Bool {
        guard let blade = config.blade, blade.model != nil else { return false }
        if blade.needsConfirmation || blade.busy { return true }
        if lighting.asked != nil || model.saveBusy || model.saves.isRunning || backupBusy { return false }
        return !aulaPresent || prefs.prefersBuiltIn
    }

    func run() async {
        var quitID: Int?
        for await input in io.lines {
            if let id = await handle(input) {
                quitID = id
                break
            }
        }
        await quit(replyTo: quitID)
    }

    // MARK: - Requests

    /// Runs one line; the `id` of a `quit`, which ends the reading.
    func handle(_ input: BridgeInput) async -> Int? {
        switch input {
        case .tooLong(let prefix):
            // Not parsed; answered only if its id is plain to see.
            if let id = BridgeCommands.id(inPrefix: prefix) {
                replyError(id, BridgeRefusal(id: id, reason: .malformed).text)
            }
            return nil
        case .line(let line):
            switch BridgeCommands.parse(line, builtIn: builtInSelected) {
            case .failure(let refusal):
                replyError(refusal.id, refusal.text)
                return nil
            case .success(let request):
                if request.command == .quit { return request.id }
                run(request)
                return nil
            }
        }
    }

    private func run(_ request: BridgeRequest) {
        let id = request.id
        let blade = config.blade
        let refusal = BridgeRefusal(id: id, reason: .outOfRange).text
        switch request.command {
        case .keyboardSelect(let name):
            guard !model.saveBusy, !model.saves.isRunning, !backupBusy, lighting.asked == nil,
                  blade?.busy != true, blade?.needsConfirmation != true,
                  name == "aula" ? aulaPresent : blade?.model != nil else {
                replyError(id, tr("No se puede cambiar de teclado ahora."))
                return
            }
            prefs.prefersBuiltIn = name == "builtIn"
            reply(id)
            sendState()
            return
        case .lightingSelect, .lightingSet, .lightingPaint, .lightingRevert, .lightingSave,
             .confirmAccept, .confirmCancel:
            if builtInSelected, let blade {
                guard answer(id, refusal: blade.edit(request.command) ? nil : refusal) else { return }
                sendState()
                return
            }
        case .backupNow where builtInSelected:
            replyError(id, BridgeState.noBladeBackup)
            return
        default: break
        }
        switch request.command {
        case .keyboardSelect: return
        case .hello:
            reply(id, .object(["version": .string(AppVersion.version), "protocol": .int(Self.protocolVersion)]))
            sendStrings()
        case .setLanguage(let language):
            prefs.setLanguage(language)
            reply(id)
            sendStrings()
        case .setAppearance(let appearance):
            prefs.setAppearance(appearance)
            reply(id)
        case .lightingSelect(let effect):
            guard answer(id, refusal: synced { lighting.select(effect) }) else { return }
        case .lightingSet(let edit):
            guard answer(id, refusal: synced { lighting.set(edit) }) else { return }
        case .lightingPaint(let keys, let color):
            guard answer(id, refusal: synced { lighting.paint(keys, color: color) }) else { return }
        case .lightingRevert:
            guard answer(id, refusal: synced { lighting.revert() }) else { return }
        case .lightingSave:
            guard answer(id, refusal: synced { lighting.requestSave() }) else { return }
        case .confirmAccept:
            lighting.sync()
            lighting.accept()
            reply(id)
        case .confirmCancel:
            lighting.cancel()
            reply(id)
        case .backupNow:
            guard canBackupNow else {
                replyError(id, tr("Para hacer una copia, conecta un teclado AULA que Tecla conozca."))
                return
            }
            backUp()
            reply(id)
        case .recheck:
            blade?.recheck()
            model.recheckPermission()
            reply(id)
        case .keyActivity(let down):
            config.signals.keyActivity(down)
            reply(id)
        case .windowFocus(let focused):
            config.signals.focus(focused)
            // The window is in front again: a read skipped meanwhile goes now.
            if focused {
                model.readSkipped()
                blade?.retryAfterFocus()
            }
            reply(id)
        case .quit:
            return  // handled by `run()`
        }
        if request.command.sendsState { sendState() }
    }

    private func synced(_ body: () -> String?) -> String? {
        lighting.sync()
        return body()
    }

    /// `ok:true`, or `ok:false` with `refusal`; whether it was accepted.
    private func answer(_ id: Int, refusal: String?) -> Bool {
        if let refusal {
            replyError(id, refusal)
            return false
        }
        reply(id)
        return true
    }

    // MARK: - Backups

    /// «Hacer copia ahora», as on the Mac: through the receiver, with the keyboard identified.
    var canBackupNow: Bool {
        guard !builtInSelected, !backupBusy, !quitting, case .connected = model.state else { return false }
        return model.session != nil
    }

    private func backUp() {
        backupBusy = true
        backupResult = nil
        Task {
            do {
                let folder = try await model.backupNow()
                backupResult = (tr("Copia guardada: %@", folder.lastPathComponent), false)
            } catch {
                backupResult = (ErrorText.message(for: error), true)
            }
            backupBusy = false
            backupsReadAt = nil
            stateMayHaveChanged()
        }
    }

    /// Newest first; read again after a save ends, after «Hacer copia ahora» and every 2 s at
    /// most otherwise (the receiver also makes its own when due).
    func backupList() -> [BackupManifest] {
        let now = config.clock.now()
        let result = model.saveResults.shown
        if backupsReadAt == nil || now - backupsReadAt! >= .seconds(2) || result != backupsSeenResult {
            backups = (try? BackupStore(root: model.backupRoot).list()) ?? []
            backupsReadAt = now
            backupsSeenResult = result
        }
        return backups
    }

    // MARK: - Quitting

    private func quit(replyTo id: Int?) async {
        quitting = true
        pendingState?.cancel()
        if model.saves.cancelForQuit() {
            _ = await model.saves.waitToQuit(clock: config.clock)
        }
        await config.blade?.waitToQuit()
        prefs.saveIfUnanswered()
        if let id { reply(id) }
    }

    // MARK: - Messages out

    private func reply(_ id: Int, _ result: JSONValue = .null) {
        io.write(JSONValue.object(["type": .string("reply"), "id": .int(id), "ok": .bool(true), "result": result]).encoded)
    }

    private func replyError(_ id: Int?, _ text: String) {
        io.write(JSONValue.object(["type": .string("reply"), "id": id.map(JSONValue.int) ?? .null, "ok": .bool(false),
                                   "error": .string(text)]).encoded)
    }

    /// `strings`: every text in the language now in use; empty in Spanish.
    private func sendStrings() {
        let language = prefs.currentLanguage
        let table = Localization.table(for: language).mapValues(JSONValue.string)
        io.write(JSONValue.object(["type": .string("strings"), "language": .string(language.rawValue),
                                   "table": .object(table)]).encoded)
    }

    /// `notify` (`Notifier.sink`).
    func notify(title: String, body: String) {
        io.write(JSONValue.object(["type": .string("notify"), "title": .string(title), "body": .string(body)]).encoded)
    }

    /// The `state` now, and from it on, watching what it was built from.
    func sendState() {
        pendingState?.cancel()
        pendingState = nil
        lastStateAt = config.clock.now()
        stateSent = true
        statesSent += 1
        let sent = statesSent
        let language = prefs.currentLanguage
        let state = withObservationTracking {
            Localization.withLanguage(language) { BridgeState.build(self) }
        } onChange: { [weak self] in
            Task { @MainActor in
                // A state built since then (the one owed to the request that made the change)
                // already shows it.
                guard let self, sent == self.statesSent else { return }
                self.stateMayHaveChanged()
            }
        }
        io.write(JSONValue.object(["type": .string("state"), "state": state]).encoded)
    }

    /// Something the last `state` showed may have changed: one more, no sooner than `throttle`
    /// after the last one; several changes meanwhile make one.
    func stateMayHaveChanged() {
        guard stateSent, pendingState == nil else { return }
        let clock = config.clock
        let wait = lastStateAt.map { max(.zero, $0 + Self.throttle - clock.now()) } ?? .zero
        pendingState = Task { [weak self] in
            if wait > .zero { try? await clock.sleep(for: wait) }
            guard !Task.isCancelled, let self else { return }
            pendingState = nil
            sendState()
        }
    }
}
