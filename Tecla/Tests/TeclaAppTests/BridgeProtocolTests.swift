import Foundation
import Testing
@testable import TeclaApp
import TeclaKit

// desktop/PUENTE.md, message by message, against the simulated keyboard.

@MainActor
@Test func helloAnswersThenSendsStringsAndState() async throws {
    let rig = try BridgeRig()
    try await rig.waitForKeyboard()
    let out = try await rig.request(#"{"id":1,"cmd":"hello"}"#, id: 1)
    #expect(out.map(\.type) == ["reply", "strings", "state"])
    #expect(out[0]["ok"] == .bool(true))
    #expect(out[0]["result"] == .object(["version": .string("1.2.0"), "protocol": .int(1)]))
    #expect(out[1]["language"] == .string("es"))
    #expect(out[1]["table"] == .object([:]))
    let state = try #require(out[2]["state"])
    #expect(state["connection"]?["kind"] == .string("cable"))
    #expect(state["connection"]?["title"] == .string("AULA F99 Pro"))
    #expect(state["app"]?["demo"] == .bool(true))
    #expect(state["app"]?["version"] == .string(AppVersion.version))
    #expect(state["app"]?["build"] == .string(AppVersion.build))
    #expect(state["app"]?["focusNote"] == .null)
    #expect(state["app"]?["languages"]?.arrayValue?.compactMap { $0["id"]?.stringValue } == ["es", "en", "pt-BR", "zh-Hans", "ja"])
    #expect(state.draft?["perKey"]?.arrayValue?.count == 126)
    #expect(state["lighting"]?["available"] == .bool(true))
    #expect(state["battery"]?["level"] == .int(87))
    #expect(state["keyboard"]?["name"] == .string("AULA F99 Pro"))
    let keys = try #require(state["keyboard"]?["layout"]?["keys"]?.arrayValue)
    #expect(keys.count == KeyboardLayout.keys(for: .f99Pro, physical: .ansi).count)
    // Every lit index appears once.
    let indices = keys.compactMap { $0["index"]?.intValue }
    #expect(Set(indices).count == indices.count && !indices.isEmpty)
    // No field is left out: the contract's top-level fields, all there.
    #expect(Set(state.objectValue!.keys) == ["app", "tray", "connection", "keyboards", "keyboard", "battery", "lighting", "confirm",
                                             "others", "backups", "diagnostics"])
    #expect(state["confirm"] == .null)
    #expect(state["backups"]?["folder"]?.stringValue?.hasPrefix(rig.folder.path) == true)
    #expect(state["diagnostics"]?.stringValue == DiagnosticsText.text(for: rig.model))
    #expect(rig.keyboard.unknownFrames.isEmpty)
}

/// Every accepted request but `keyActivity` and `windowFocus` gets a `state`, right after its
/// `reply`, even when nothing changed.
@MainActor
@Test func everyAcceptedRequestIsFollowedByAState() async throws {
    let rig = try BridgeRig()
    try await rig.waitForKeyboard()
    try await rig.request(#"{"id":1,"cmd":"hello"}"#, id: 1)
    let requests = [
        #"{"id":2,"cmd":"lighting.revert"}"#,  // nothing to revert
        #"{"id":3,"cmd":"setAppearance","appearance":"system"}"#,  // as it was
        #"{"id":4,"cmd":"confirm.cancel"}"#,  // no question open
        #"{"id":5,"cmd":"recheck"}"#,
        #"{"id":6,"cmd":"confirm.accept"}"#,
    ]
    for (n, line) in requests.enumerated() {
        let out = try await rig.request(line, id: n + 2)
        #expect(out.first?["ok"] == .bool(true), "\(line)")
        #expect(out.count >= 2 && out[1].type == "state", "\(line): \(out.map(\.type))")
    }
    #expect(rig.keyboard.receivedCommands.allSatisfy { [0x82, 0x87, 0x84, 0x8A, 0x86, 0x83, 0x85].contains($0) })
}

@MainActor
@Test func keyActivityAndWindowFocusReachTheIdleDetectionWithNoState() async throws {
    let rig = try BridgeRig()
    try await rig.request(#"{"id":1,"cmd":"hello"}"#, id: 1)
    for (id, line) in [(2, #"{"id":2,"cmd":"keyActivity","down":true}"#),
                       (3, #"{"id":3,"cmd":"keyActivity","down":false}"#),
                       (4, #"{"id":4,"cmd":"windowFocus","focused":true}"#),
                       (5, #"{"id":5,"cmd":"windowFocus","focused":false}"#)] {
        let out = try await rig.request(line, id: id)
        #expect(out.first?["ok"] == .bool(true))
    }
    #expect(rig.signals.keys == [true, false])
    #expect(rig.signals.focus == [true, false])
    // Wrong types are refused and reach nothing.
    let out = try await rig.request(#"{"id":6,"cmd":"keyActivity","down":"yes"}"#, id: 6)
    #expect(out.first?["ok"] == .bool(false))
    #expect(rig.signals.keys == [true, false])
}

/// Without the model started nothing changes on its own: `keyActivity` and `windowFocus` get
/// their reply and nothing else.
@MainActor
@Test func keyActivityAndWindowFocusSendNoState() async throws {
    let rig = try BridgeRig(start: false)
    try await rig.request(#"{"id":1,"cmd":"hello"}"#, id: 1)
    let before = rig.io.written.count
    rig.io.send(#"{"id":2,"cmd":"keyActivity","down":true}"#)
    rig.io.send(#"{"id":3,"cmd":"windowFocus","focused":true}"#)
    try await until("the replies") { rig.io.messages(after: before).count >= 2 }
    try await Task.sleep(for: .milliseconds(150))
    #expect(rig.io.messages(after: before).map(\.type) == ["reply", "reply"])
}

@MainActor
@Test func focusNoteFollowsTheSystem() async throws {
    let rig = try BridgeRig(start: false)
    try await rig.request(#"{"id":1,"cmd":"hello"}"#, id: 1)
    #expect(rig.lastState?["app"]?["focusNote"] == .null)
    rig.needsFocus.value = true
    try await rig.request(#"{"id":2,"cmd":"recheck"}"#, id: 2)
    #expect(rig.lastState?["app"]?["focusNote"] == .string(
        "En este sistema Tecla solo le habla al teclado mientras esta ventana está delante. Con la ventana detrás no se actualiza la batería."))
    try await rig.request(#"{"id":3,"cmd":"setLanguage","language":"en"}"#, id: 3)
    #expect(rig.lastState?["app"]?["focusNote"]?.stringValue?.hasPrefix("On this system") == true)
}

@MainActor
@Test func languageRoundTripForEveryLanguage() async throws {
    let rig = try BridgeRig(start: false)
    try await rig.request(#"{"id":1,"cmd":"hello"}"#, id: 1)
    var id = 2
    for language in [AppLanguage.en, .pt, .zhHans, .ja, .es] {
        let out = try await rig.request(#"{"id":\#(id),"cmd":"setLanguage","language":"\#(language.rawValue)"}"#, id: id)
        id += 1
        #expect(out.map(\.type) == ["reply", "strings", "state"], "\(language)")
        #expect(out[1]["language"] == .string(language.rawValue))
        let table = try #require(out[1]["table"]?.objectValue)
        #expect(language == .es ? table.isEmpty : table.count > 500, "\(language): \(table.count)")
        let state = try #require(out[2]["state"])
        #expect(state["app"]?["language"] == .string(language.rawValue))
        let quit = Localization.withLanguage(language) { tr("Salir") }
        #expect(state["tray"]?["quit"] == .string(quit))
        #expect(table["Salir"].map { $0 == .string(quit) } ?? (language == .es))
        #expect(rig.prefs.language == language)
    }
    // The appearance goes through the preferences too.
    try await rig.request(#"{"id":20,"cmd":"setAppearance","appearance":"dark"}"#, id: 20)
    #expect(rig.lastState?["app"]?["appearance"] == .string("dark"))
    #expect(rig.prefs.appearance == .dark)
}

/// Every kind of bad request: `ok:false` with a text, no `state`, nothing changed, nothing sent.
@MainActor
@Test func badRequestsChangeAndSendNothing() async throws {
    let rig = try BridgeRig()
    try await rig.waitForKeyboard()
    try await rig.request(#"{"id":1,"cmd":"hello"}"#, id: 1)
    try await rig.request(#"{"id":2,"cmd":"lighting.select","effect":277}"#, id: 2)
    let sent = rig.keyboard.receivedCommands
    let draft = rig.lastState?.draft
    let withID: [(Int, String)] = [
        (3, #"{"id":3}"#),  // no cmd
        (4, #"{"id":4,"cmd":7}"#),  // cmd not a string
        (5, #"{"id":5,"cmd":"lighting.burn"}"#),  // unknown
        (6, #"{"id":6,"cmd":"lighting.set"}"#),  // nothing to set
        (7, #"{"id":7,"cmd":"lighting.set","brightness":"5"}"#),  // wrong type
        (8, #"{"id":8,"cmd":"lighting.set","brightness":10}"#),  // out of range
        (9, #"{"id":9,"cmd":"lighting.set","speed":-1}"#),
        (10, #"{"id":10,"cmd":"lighting.set","speed":2.5}"#),
        (11, ##"{"id":11,"cmd":"lighting.set","color":"#12345"}"##),
        (12, #"{"id":12,"cmd":"lighting.set","color":"red"}"#),
        (13, ##"{"id":13,"cmd":"lighting.set","brightness":3,"color":"#zz0000"}"##),  // one bad value: none applied
        (14, ##"{"id":14,"cmd":"lighting.paint","keys":[0,1,9999],"color":"#00ff00"}"##),  // a key not in the layout
        (15, ##"{"id":15,"cmd":"lighting.paint","keys":[0,-1],"color":"#00ff00"}"##),
        (16, ##"{"id":16,"cmd":"lighting.paint","keys":"all","color":"#00ff00"}"##),
        (17, ##"{"id":17,"cmd":"lighting.paint","keys":[0],"color":"#00ff0"}"##),
        (18, #"{"id":18,"cmd":"lighting.select","effect":9999}"#),
        (19, #"{"id":19,"cmd":"lighting.select","effect":"1"}"#),
        (20, #"{"id":20,"cmd":"setLanguage","language":"fr"}"#),
        (21, #"{"id":21,"cmd":"setAppearance","appearance":"blue"}"#),
        (23, #"{"id":23,"cmd":"keyActivity"}"#),
        (24, #"{"id":24,"cmd":"windowFocus","focused":1}"#),
    ]
    for (id, line) in withID {
        let out = try await rig.request(line, id: id)
        #expect(out.first?["ok"] == .bool(false), "\(line)")
        #expect(out.first?["error"]?.stringValue?.isEmpty == false, "\(line)")
        #expect(out.count == 1 || out[1].type != "state", "\(line): a state followed")
    }
    // Lines whose id cannot be read: answered with no id.
    for line in ["not json", "[1,2]", #""hello""#, ##"{"cmd":"hello"}"##, ##"{"id":"3","cmd":"hello"}"##,
                 ##"{"id":1.5,"cmd":"hello"}"##, ##"{"id":0,"cmd":"hello"}"##, ##"{"id":-4,"cmd":"hello"}"##,
                 ##"{"id":3,"cmd":"hello""##] {
        let before = rig.io.written.count
        rig.io.send(line)
        try await until("a reply to \(line)") { rig.io.messages(after: before).contains { $0.type == "reply" } }
        let reply = try #require(rig.io.messages(after: before).first { $0.type == "reply" })
        #expect(reply["id"] == .null && reply["ok"] == .bool(false), "\(line)")
    }
    #expect(rig.prefs.language == nil && rig.prefs.appearance == .system)
    #expect(rig.keyboard.receivedCommands == sent)
    try await rig.request(#"{"id":40,"cmd":"recheck"}"#, id: 40)
    #expect(rig.lastState?.draft == draft)
    #expect(rig.lastState?.draft?["changed"] == .bool(true))  // the effect chosen at id 2, still alone
}

@MainActor
@Test func tooLongLinesAreDroppedUnread() async throws {
    var splitter = LineSplitter()
    let long = #"{"id":77,"cmd":"lighting.set","color":""# + String(repeating: "a", count: LineSplitter.maxLine) + "\"}\n"
    let cut = splitter.feed(Array(long.utf8) + Array(#"{"id":78,"cmd":"hello"}"#.utf8) + [0x0A])
    #expect(cut.count == 2)
    guard case .tooLong(let prefix) = cut[0] else { Issue.record("not cut"); return }
    #expect(prefix.utf8.count == LineSplitter.prefixLength)
    #expect(cut[1] == .line(#"{"id":78,"cmd":"hello"}"#))
    #expect(splitter.feed(Array("{\"id\":1}\r\n{\"id\":".utf8)) == [.line(#"{"id":1}"#)])
    #expect(splitter.finish() == [.line(#"{"id":"#)])

    let rig = try BridgeRig(start: false)
    rig.io.send(cut[0])
    rig.io.send(.tooLong(prefix: String(repeating: "x", count: 100)))  // no id: no reply
    try await rig.request(#"{"id":79,"cmd":"recheck"}"#, id: 79)
    let replies = rig.messages.filter { $0.type == "reply" }
    #expect(replies.count == 2)
    #expect(replies.first?["id"] == .int(77) && replies.first?["ok"] == .bool(false))
    #expect(BridgeCommands.id(inPrefix: #" { "id" : 12 , "cmd""#) == 12)
    #expect(BridgeCommands.id(inPrefix: #"{"cmd":"x","id":12"#) == nil)
}

@MainActor
@Test func endOfInputIsQuit() async throws {
    let rig = try BridgeRig()
    try await rig.request(#"{"id":1,"cmd":"hello"}"#, id: 1)
    rig.io.close()
    try await until("the end") { rig.finished }
    #expect(rig.model.saves.cancelForQuit() == false)
    // Unanswered language and appearance are kept, as on the Mac's quit.
    #expect(rig.prefs.language != nil)
}

@MainActor
@Test func quitRepliesLastAndEnds() async throws {
    let rig = try BridgeRig()
    try await rig.request(#"{"id":1,"cmd":"hello"}"#, id: 1)
    rig.io.send(#"{"id":1000000000,"cmd":"quit"}"#)
    rig.io.send(#"{"id":3,"cmd":"recheck"}"#)  // after quit: never read
    try await until("the end") { rig.finished }
    #expect(rig.messages.last?.isReply(to: 1_000_000_000) == true)
    #expect(rig.messages.last?["ok"] == .bool(true))
    #expect(!rig.messages.contains { $0.isReply(to: 3) })
}

/// A save in flight is waited for before the reply to `quit` (the Mac's `waitToQuit`).
@MainActor
@Test func quitWaitsForASaveInFlight() async throws {
    let rig = try BridgeRig()
    try await rig.waitForKeyboard()
    try await rig.request(#"{"id":1,"cmd":"hello"}"#, id: 1)
    try await rig.request(#"{"id":2,"cmd":"lighting.select","effect":2}"#, id: 2)
    try await rig.request(#"{"id":3,"cmd":"lighting.save"}"#, id: 3)
    var savingWhenReplied: Bool?
    rig.io.onWrite = { message in
        if message.isReply(to: 1_000_000_001) { savingWhenReplied = rig.model.saves.isRunning }
    }
    try await rig.request(#"{"id":4,"cmd":"confirm.accept"}"#, id: 4)
    #expect(rig.model.saves.isRunning)
    rig.io.send(#"{"id":1000000001,"cmd":"quit"}"#)
    try await until("the end") { rig.finished }
    #expect(savingWhenReplied == false)
    // Whatever was written, the keyboard holds a whole block: what it held before, or the new effect.
    #expect([1, 2].contains(rig.keyboard.lightingSettings?.mode))
}

/// At most one spontaneous `state` every 50 ms; the one owed to a request is never held back.
@MainActor
@Test func spontaneousStatesAreThrottled() async throws {
    let clock = ManualClock()
    let rig = try BridgeRig(clock: clock, start: false)
    try await rig.request(#"{"id":1,"cmd":"hello"}"#, id: 1)
    let states = { rig.messages.filter { $0.type == "state" }.count }
    #expect(states() == 1)
    rig.server.stateMayHaveChanged()
    rig.server.stateMayHaveChanged()
    rig.server.stateMayHaveChanged()
    try await Task.sleep(for: .milliseconds(100))
    #expect(states() == 1)
    clock.advance(by: .milliseconds(49))
    try await Task.sleep(for: .milliseconds(50))
    #expect(states() == 1)
    clock.advance(by: .milliseconds(1))
    try await until("the spontaneous state") { states() == 2 }
    try await Task.sleep(for: .milliseconds(100))
    #expect(states() == 2)

    // A request while one is pending: its state right after its reply, and the pending one goes.
    clock.advance(by: .milliseconds(10))
    rig.server.stateMayHaveChanged()
    let out = try await rig.request(#"{"id":2,"cmd":"setAppearance","appearance":"light"}"#, id: 2)
    #expect(out.map(\.type) == ["reply", "state"])
    clock.advance(by: .milliseconds(100))
    try await Task.sleep(for: .milliseconds(100))
    #expect(states() == 3)
}

@MainActor
@Test func notificationsGoOutAsNotify() async throws {
    let rig = try BridgeRig(start: false)
    rig.server.notify(title: "Batería baja", body: "AULA F99 Pro: queda un 15 %.")
    #expect(rig.messages.last == .object(["type": .string("notify"), "title": .string("Batería baja"),
                                          "body": .string("AULA F99 Pro: queda un 15 %.")]))
}

/// Linux without the rule: the help with the command; once it is in place, `recheck` finds the
/// keyboard without restarting anything.
@MainActor
@Test func linuxWithoutPermissionShowsTheRuleAndRecheckFindsTheKeyboard() async throws {
    let keyboard = SimulatedCableKeyboard()
    let monitor = ScriptedMonitor([
        [.openFailed(SimulatedDeviceMonitor.cableInfo, .notPermitted)],
        [.connected(SimulatedDeviceMonitor.cableInfo, .cable(keyboard))],
    ])
    let rig = try BridgeRig(keyboard: keyboard, monitor: monitor, platform: .linux)
    try await until("the failed open") { rig.model.state == .noPermission }
    try await rig.request(#"{"id":1,"cmd":"hello"}"#, id: 1)
    let connection = try #require(rig.lastState?["connection"])
    #expect(connection["kind"] == .string("noPermission"))
    #expect(connection["help"]?["command"] == .string(LinuxUdevRule.installCommand))
    let text = ErrorText.openFailureMessage(for: .notPermitted, platform: .linux)
    #expect(connection["help"]?["text"] == .string(text))
    #expect(connection["message"] == .null)  // not twice
    #expect(rig.lastState?["lighting"]?["available"] == .bool(false))
    #expect(rig.lastState?["lighting"]?["draft"] == .null)

    try await rig.request(#"{"id":2,"cmd":"recheck"}"#, id: 2)
    try await until("the keyboard found") { rig.lastState?["connection"]?["kind"] == .string("cable") }
    #expect(rig.lastState?["connection"]?["help"] == .null)
}

/// Where nothing can be sent until the window is in front, the cable's rounds are skipped (no
/// 10 s waits), and the window coming to the front makes the skipped one up.
@MainActor
@Test func backgroundReadsWaitForTheWindow() async throws {
    let rig = try BridgeRig(start: false)
    rig.waitingForFocus.value = true
    rig.model.start()
    try await until("the cable") { rig.model.cable != nil }
    try await Task.sleep(for: .milliseconds(300))
    #expect(rig.keyboard.receivedCommands.isEmpty)
    rig.waitingForFocus.value = false
    try await rig.request(#"{"id":1,"cmd":"windowFocus","focused":true}"#, id: 1)
    try await rig.waitForKeyboard()
    #expect(!rig.keyboard.receivedCommands.isEmpty)
}

@Test func theUdevCommandWritesExactlyTheRule() throws {
    #if os(Windows)
    return
    #else
    let folder = try temporaryBridgeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let bin = folder.appendingPathComponent("bin", isDirectory: true)
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    let out = folder.appendingPathComponent("rule")
    let log = folder.appendingPathComponent("log")
    let stubs = [
        "sudo": "#!/bin/sh\necho \"sudo $*\" >> \"$LOG\"\nexec \"$@\"\n",
        // Writes what it is given where the test looks, and says where it was asked to write.
        "tee": "#!/bin/sh\necho \"tee $*\" >> \"$LOG\"\ncat > \"$OUT\"\n",
        "udevadm": "#!/bin/sh\necho \"udevadm $*\" >> \"$LOG\"\n",
    ]
    for (name, script) in stubs {
        let url = bin.appendingPathComponent(name)
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", LinuxUdevRule.installCommand]
    process.environment = ["PATH": bin.path + ":/usr/bin:/bin", "OUT": out.path, "LOG": log.path]
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
    let written = try String(contentsOf: out, encoding: .utf8)
    #expect(written == LinuxUdevRule.text)
    let rule = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("desktop/linux/70-tecla.rules")
    #expect(written == (try String(contentsOf: rule, encoding: .utf8)))
    let calls = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
    #expect(calls == [
        "sudo tee /etc/udev/rules.d/70-tecla.rules", "tee /etc/udev/rules.d/70-tecla.rules",
        "sudo udevadm control --reload-rules", "udevadm control --reload-rules",
        "sudo udevadm trigger --subsystem-match=hidraw --action=change",
        "udevadm trigger --subsystem-match=hidraw --action=change",
    ])
    #expect(!LinuxUdevRule.installCommand.contains("\n"))
    #endif
}

/// The demo makes nothing of the real system: no device monitor, no system services (hidapi,
/// IOKit, permissions), no real preferences file. Its files go to a folder of its own.
@MainActor
@Test func demoTouchesNothingReal() throws {
    var made: [String] = []
    let root = try temporaryBridgeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let real = BridgeMain.RealSystem(
        monitor: { made.append("monitor"); return SimulatedDeviceMonitor() },
        services: { made.append("services"); return .simulated(data: root) },
        preferences: { made.append("preferences"); return PreferencesFile(url: root.appendingPathComponent("p.json")) })
    let demo = try BridgeMain.makeCore(demo: true, real: real, temporaryRoot: root)
    #expect(made.isEmpty)
    let folder = try #require(demo.temporaryFolder)
    #expect(folder.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL)
    #expect(demo.model.backupRoot.path.hasPrefix(folder.path))
    demo.prefs.setAppearance(.dark)
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("ajustes.json").path))
    demo.removeTemporaryFolder()
    #expect(!FileManager.default.fileExists(atPath: folder.path))

    let actual = try BridgeMain.makeCore(demo: false, real: real, temporaryRoot: root)
    #expect(made == ["monitor", "services", "preferences"])
    #expect(actual.temporaryFolder == nil)
}

@Test func jsonRoundTrips() {
    let value = JSONValue.object([
        "a": .array([.int(1), .double(1.5), .double(19.5), .double(2), .bool(true), .null]),
        "s": .string("«Ñ» \"q\" \\ \n\t\u{01} 日本 😀"),
    ])
    #expect(JSONValue.parse(value.encoded) == value.normalized)
    #expect(JSONValue.parse(#"{"x":"😀ñ"}"#) == .object(["x": .string("😀ñ")]))
    for bad in ["", "{", "{\"a\":}", "[1,]", "01", "1.", "tru", "{\"a\":1}x", "\"\u{01}\"", "{'a':1}"] {
        #expect(JSONValue.parse(bad) == nil, "\(bad)")
    }
    #expect(JSONValue.parse("1e2") == .double(100))
    #expect(JSONValue.parse(" [ ] ") == .array([]))
}

extension JSONValue {
    /// As it reads back: whole doubles are written as integers.
    var normalized: JSONValue {
        switch self {
        case .double(let value) where value == value.rounded(): .int(Int(value))
        case .array(let values): .array(values.map(\.normalized))
        case .object(let fields): .object(fields.mapValues(\.normalized))
        default: self
        }
    }
}
