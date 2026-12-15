import Foundation
import Synchronization
import Testing
@testable import TeclaApp
import TeclaKit

// The bridge in memory: requests go in as lines, what the core writes is kept and parsed. The
// keyboard is the simulated F99 Pro; files go to a temporary folder; nobody is ever typing.

/// Lines in and out, in memory.
@MainActor
final class MemoryBridgeIO: BridgeIO {
    let lines: AsyncStream<BridgeInput>
    private let sink: AsyncStream<BridgeInput>.Continuation
    private(set) var written: [String] = []
    /// Runs on each line written, before it is kept (to look at the model at that moment).
    var onWrite: (@MainActor (JSONValue) -> Void)?

    init() {
        (lines, sink) = AsyncStream.makeStream(of: BridgeInput.self)
    }

    func write(_ line: String) {
        #expect(!line.contains("\n"))
        let message = JSONValue.parse(line)
        #expect(message?.objectValue != nil, "not a JSON object: \(line)")
        if let message { onWrite?(message) }
        written.append(line)
    }

    func send(_ line: String) { sink.yield(.line(line)) }
    func send(_ input: BridgeInput) { sink.yield(input) }
    func close() { sink.finish() }

    var messages: [JSONValue] { written.compactMap(JSONValue.parse) }

    /// The messages written since `count` of them.
    func messages(after count: Int) -> [JSONValue] { Array(messages.dropFirst(count)) }
}

/// Nobody is typing, ever.
struct NobodyTyping: KeyIdleProvider {
    func anyKeyDown() -> Bool { false }
    func secondsSinceLastKeyEvent() -> Double { 1000 }
}

/// A flag the tests can flip from the main actor.
@MainActor
final class Flag {
    var value: Bool
    init(_ value: Bool) { self.value = value }
}

/// What `keyActivity` and `windowFocus` reached.
@MainActor
final class SignalLog {
    var keys: [Bool] = []
    var focus: [Bool] = []
}

/// A clock that only moves when told to.
final class ManualClock: CableClock {
    private struct State {
        var now: Duration = .zero
        var sleepers: [(deadline: Duration, continuation: CheckedContinuation<Void, Never>)] = []
    }

    private let state = Mutex(State())

    func now() -> Duration { state.withLock { $0.now } }

    func sleep(for duration: Duration) async throws {
        await withCheckedContinuation { continuation in
            let resumeNow = state.withLock { state -> Bool in
                let deadline = state.now + duration
                guard deadline > state.now else { return true }
                state.sleepers.append((deadline, continuation))
                return false
            }
            if resumeNow { continuation.resume() }
        }
        try Task.checkCancellation()
    }

    func advance(by duration: Duration) {
        let due = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.now += duration
            let now = state.now
            let due = state.sleepers.filter { $0.deadline <= now }.map(\.continuation)
            state.sleepers.removeAll { $0.deadline <= now }
            return due
        }
        due.forEach { $0.resume() }
    }
}

func temporaryBridgeFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("tecla-bridge-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A device source that reports what each `events()` call is given, in turn.
final class ScriptedMonitor: DeviceEventSource, Sendable {
    private let scripts: Mutex<[[DeviceEvent]]>

    init(_ scripts: [[DeviceEvent]]) {
        self.scripts = Mutex(scripts)
    }

    func events() -> AsyncStream<DeviceEvent> {
        let events = scripts.withLock { $0.isEmpty ? [] : $0.removeFirst() }
        let (stream, sink) = AsyncStream.makeStream(of: DeviceEvent.self)
        events.forEach { sink.yield($0) }
        return stream
    }
}

/// A bridge running on the simulated keyboard, as the demo makes it, with nobody typing.
@MainActor
final class BridgeRig {
    let keyboard: SimulatedCableKeyboard
    let io = MemoryBridgeIO()
    let model: AppModel
    let prefs: AppPreferences
    let server: BridgeServer
    let folder: URL
    let signals = SignalLog()
    let waitingForFocus = Flag(false)
    let needsFocus = Flag(false)
    private(set) var finished = false
    private var task: Task<Void, Never>?

    init(keyboard: SimulatedCableKeyboard = SimulatedCableKeyboard(), monitor: (any DeviceEventSource)? = nil,
         clock: any CableClock = ContinuousCableClock(), platform: AppDirectories.Platform = .current,
         start: Bool = true) throws {
        self.keyboard = keyboard
        folder = try temporaryBridgeFolder()
        let waiting = waitingForFocus
        model = AppModel(monitor: monitor ?? SimulatedDeviceMonitor(keyboard: keyboard),
                         services: .simulated(data: folder, keyIdle: { NobodyTyping() },
                                              waitingForWindowFocus: { waiting.value }))
        prefs = AppPreferences(defaults: PreferencesFile(url: folder.appendingPathComponent("prefs.json")),
                               setCurrent: { _ in })
        let signals = signals
        let needs = needsFocus
        let sink = WindowSignalSink(keyActivity: { signals.keys.append($0) }, focus: { signals.focus.append($0) },
                                    needsWindowFocus: { needs.value })
        server = BridgeServer(model: model, prefs: prefs, io: io,
                              config: BridgeConfig(demo: true, platform: platform, signals: sink, clock: clock))
        if start { model.start() }
        task = Task { [server] in
            await server.run()
            self.finished = true
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    var messages: [JSONValue] { io.messages }

    /// Sends a request and waits for its reply; the messages from the reply on.
    @discardableResult
    func request(_ line: String, id: Int) async throws -> [JSONValue] {
        let before = io.written.count
        io.send(line)
        try await until("the reply to \(id)") { self.io.messages(after: before).contains { $0.isReply(to: id) } }
        // What follows the reply in the same turn (strings, state) is written synchronously.
        await Task.yield()
        let after = io.messages(after: before)
        let start = after.firstIndex { $0.isReply(to: id) }!
        return Array(after[start...])
    }

    /// The last `state` written.
    var lastState: JSONValue? { messages.last { $0["type"]?.stringValue == "state" }?["state"] }

    /// The cable read whole: lighting, keymap and per-key colours.
    func waitForKeyboard() async throws {
        try await until("the simulated keyboard read") {
            self.model.saveAvailability == .ready && self.model.perKeySaveAvailability == .ready
        }
    }
}

/// Waits (polling every 10 ms) for `condition`, failing after `seconds`.
@MainActor
func until(_ what: String, seconds: Double = 10, _ condition: @MainActor () -> Bool) async throws {
    let start = ContinuousClock.now
    while !condition() {
        if ContinuousClock.now - start > .seconds(seconds) {
            Issue.record("timed out waiting for \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}

extension JSONValue {
    var type: String? { self["type"]?.stringValue }

    func isReply(to id: Int) -> Bool { type == "reply" && self["id"]?.intValue == id }

    /// `state.lighting.draft`.
    var draft: JSONValue? { self["lighting"]?["draft"] }
}
