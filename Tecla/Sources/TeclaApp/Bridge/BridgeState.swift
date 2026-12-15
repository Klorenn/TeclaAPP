import Foundation
import TeclaKit

/// The `state` message (desktop/PUENTE.md): a full picture, every field present (`null` when it
/// does not apply), every text in the language chosen. Built from the model, the preferences
/// and the lighting draft only; it changes nothing.
@MainActor
enum BridgeState {
    /// The languages, in the window's order.
    static let languageOrder: [AppLanguage] = [.es, .en, .pt, .zhHans, .ja]

    static func build(_ server: BridgeServer) -> JSONValue {
        let model = server.model
        let session = server.lighting
        session.sync()
        let connection = connection(server)
        let blade = server.config.blade
        let selected = server.builtInSelected ? blade : nil
        let battery: JSONValue = selected == nil ? battery(model) : .null
        let active = selected.map(bladeConnection) ?? connection
        let aula = keyboard(model, session)
        var keyboards: [JSONValue] = []
        if server.aulaPresent {
            keyboards.append(.object(["id": .string("aula"), "selected": .bool(selected == nil),
                                      "name": aula["name"] ?? .string("AULA"),
                                      "detail": connection["detail"] ?? .string("")]))
        }
        var diagnostics = DiagnosticsText.text(for: model)
        if let blade, let name = blade.model?.displayName {
            keyboards.append(.object(["id": .string("builtIn"), "selected": .bool(selected != nil),
                                      "name": .string(name), "detail": .string(blade.detail)]))
            diagnostics += "\n\n" + blade.diagnostics
        }
        return .object([
            "app": app(server),
            "tray": tray(connection: active, battery: battery),
            "connection": active,
            "keyboards": .array(keyboards),
            "keyboard": selected.map(bladeKeyboard) ?? aula,
            "battery": battery,
            "lighting": selected.map(bladeLighting) ?? lighting(model, session),
            "confirm": selected.map(bladeConfirm) ?? confirm(session),
            "others": .array(model.recognizedKeyboards.map { keyboard in
                .object(["name": .string(keyboard.name),
                         "detail": .string(ConnectionText.detail(.recognized(keyboard),
                                                                 recognizedBattery: model.recognizedBatteries[keyboard]))])
            }),
            "backups": backups(server),
            "diagnostics": .string(diagnostics),
        ])
    }

    // MARK: - Pieces

    private static func app(_ server: BridgeServer) -> JSONValue {
        .object([
            "version": .string(AppVersion.version),
            "build": .string(AppVersion.build),
            "platform": .string(platformID(server.config.platform)),
            "demo": .bool(server.config.demo),
            "language": .string(server.prefs.currentLanguage.rawValue),
            "languages": .array(languageOrder.map { .object(["id": .string($0.rawValue), "name": .string($0.nativeName)]) }),
            "appearance": .string(server.prefs.appearance.rawValue),
            "focusNote": server.config.signals.needsWindowFocus()
                ? .string(server.builtInSelected ? tr("Mantén esta ventana delante para que Tecla pueda comunicarse con el teclado.")
                    : tr("En este sistema Tecla solo le habla al teclado mientras esta ventana está delante. Con la ventana detrás no se actualiza la batería."))
                : .null,
        ])
    }

    static func platformID(_ platform: AppDirectories.Platform) -> String {
        switch platform {
        case .macOS: "macos"
        case .linux: "linux"
        case .windows: "windows"
        }
    }

    private static func tray(connection: JSONValue, battery: JSONValue) -> JSONValue {
        let parts = ["Tecla", connection["title"]?.stringValue, battery["title"]?.stringValue].compactMap { $0 }
        return .object([
            "tooltip": .string(parts.joined(separator: " · ")),
            "open": .string(tr("Abrir Tecla")),
            "quit": .string(tr("Salir")),
        ])
    }

    static func kind(_ state: KeyboardState) -> String {
        switch state {
        case .connected: "connected"
        case .cable: "cable"
        case .connecting: "connecting"
        case .keyboardAsleep: "asleep"
        case .noReceiver: "noReceiver"
        case .noPermission: "noPermission"
        case .unknownModel: "unknownModel"
        case .recognized: "recognized"
        }
    }

    private static func connection(_ server: BridgeServer) -> JSONValue {
        let model = server.model
        let state = model.state
        var title = ConnectionText.title(state)
        var detail = ConnectionText.detail(state, recognizedBattery: model.recognizedBattery)
        var help = JSONValue.null
        var message = model.currentMessage
        if state == .noPermission, server.config.platform != .macOS {
            // The Mac's texts name its Input Monitoring; elsewhere it is the system's own access.
            title = tr("Falta un permiso")
            detail = model.cableInterfaces.isEmpty ? tr("Receptor 2.4G") : tr("Cable USB")
            if server.config.platform == .linux {
                let text = ErrorText.openFailureMessage(for: .notPermitted, platform: .linux)
                help = .object(["text": .string(text), "command": .string(LinuxUdevRule.installCommand)])
                // The same explanation once: in `help`, not again as the passing notice.
                if message == text { message = nil }
            }
        }
        return .object([
            "kind": .string(kind(state)),
            "title": .string(title),
            "detail": .string(detail),
            "message": message.map(JSONValue.string) ?? .null,
            "help": help,
        ])
    }

    private static func keyboard(_ model: AppModel, _ session: LightingSession) -> JSONValue {
        let name: String
        let code: String
        switch model.state {
        case .connected(let keyboard):
            name = keyboard.displayName
            code = model.identity?.code.hex ?? ""
        case .cable(let keyboard?):
            name = keyboard.displayName
            code = model.cableIdentity?.code.hex ?? ""
        case .cable(nil):
            guard let identity = model.cableIdentity else { return .null }
            name = tr("Modelo desconocido")
            code = identity.code.hex
        case .unknownModel(let modelCode):
            name = tr("Modelo desconocido")
            code = modelCode.hex
        default:
            return .null
        }
        let drawn = session.keyboardModel
        let keys = session.keys
        let map = session.keyMap
        let columns = keys.map { $0.x + $0.width }.max() ?? 0
        let rows = (keys.map { $0.row + $0.height }.max() ?? 0)
        return .object([
            "name": .string(name),
            "code": .string(code),
            "hasBattery": .bool(true),
            "approximate": .bool(KeyboardLayout.isApproximate(for: drawn)),
            "layout": .object([
                "columns": .double(columns),
                "rows": .int(rows),
                "keys": .array(keys.enumerated().map { id, key in
                    .object([
                        "id": .int(id),
                        "index": PerKeyDraft.index(of: key, in: map).map(JSONValue.int) ?? .null,
                        "label": .string(key.label),
                        "x": .double(key.x),
                        "row": .int(key.row),
                        "width": .double(key.width),
                        "tall": .bool(key.tall),
                    ])
                }),
            ]),
        ])
    }

    private static func battery(_ model: AppModel) -> JSONValue {
        if case .recognized = model.state { return .null }
        guard let battery = model.currentBattery else { return .null }
        let line = StatusFormatter.batteryLine(battery, estimate: model.batteryEstimate, now: model.batteryClock)
        return .object([
            "level": .int(battery.percent),
            "charging": .bool(battery.isCharging),
            "title": .string(StatusFormatter.percent(battery.percent)),
            "detail": line.map(JSONValue.string) ?? .null,
        ])
    }

    static func hex(_ color: KeyColor) -> String {
        func two(_ value: UInt8) -> String {
            let text = String(value, radix: 16)
            return value < 16 ? "0" + text : text
        }
        return "#" + two(color.r) + two(color.g) + two(color.b)
    }

    private static func lighting(_ model: AppModel, _ session: LightingSession) -> JSONValue {
        let save = session.save
        let available = session.isAvailable
        var draft = JSONValue.null
        if available {
            let d = session.draft
            draft = .object([
                "effect": .int(d.effect),
                "brightness": .int(d.brightness),
                "speed": .int(d.speed),
                "color": .string(hex(d.color)),
                "multicolor": .bool(d.multicolor),
                "usesBrightness": .bool(d.usesBrightness),
                "usesSpeed": .bool(d.usesSpeed),
                "showsColor": .bool(d.showsColor),
                "showsMulticolor": .bool(d.showsColor && !d.isCustom),
                "colorNote": .string(session.colorNote),
                "custom": .bool(d.isCustom),
                "perKey": session.savedPerKey == nil
                    ? .null
                    : .array((0 ..< PerKeyColors.count).map { .string(hex(session.perKey.colors[$0])) }),
                "perKeyEditable": .bool(session.canPaint),
                "perKeyNote": session.perKeyNote.map(JSONValue.string) ?? .null,
                "changed": .bool(session.hasChanges),
            ])
        }
        let busy = session.availability == .saving
        let result = save.result.map { text in
            JSONValue.object(["text": .string(text), "error": .bool(save.resultIsError)])
        }
        let saved = session.saved.map {
            tr("Luz: %@ · Brillo %ld", LightingSummary.name(for: $0.effect), $0.brightness)
        }
        return .object([
            "available": .bool(available),
            "notes": .array([]),
            "effects": .array(available ? session.effects.map {
                .object(["id": .int($0), "name": .string(LightingSummary.name(for: $0))])
            } : []),
            "maxBrightness": .int(EffectSimulator.maxBrightness),
            "maxSpeed": .int(EffectSimulator.maxSpeed),
            "draft": draft,
            "saved": saved.map(JSONValue.string) ?? .null,
            "save": .object([
                "link": save.link.map { .string($0 == .cable ? "cable" : "receiver") } ?? .null,
                "linkText": save.link.map { .string($0 == .cable ? tr("Por cable") : tr("Por el receptor")) } ?? .null,
                "enabled": .bool(session.canSave),
                "note": session.saveNote.map(JSONValue.string) ?? .null,
                "busy": .bool(busy),
                "result": busy ? .null : result ?? .null,
            ]),
        ])
    }

    private static func confirm(_ session: LightingSession) -> JSONValue {
        guard session.asked != nil else { return .null }
        return .object([
            "title": .string(session.questionTitle),
            "message": .string(session.questionMessage),
            "accept": .string(tr("Guardar")),
            "cancel": .string(tr("Cancelar")),
        ])
    }

    private static func backups(_ server: BridgeServer) -> JSONValue {
        let locale = Locale(identifier: server.prefs.currentLanguage.rawValue)
        return .object([
            "folder": .string(server.model.backupRoot.path),
            "canBackupNow": .bool(server.canBackupNow),
            "note": server.builtInSelected ? .string(noBladeBackup) : .null,
            "busy": .bool(server.backupBusy),
            "items": .array(server.backupList().map { manifest in
                .object([
                    "title": .string(manifest.date.formatted(
                        Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))),
                    "detail": .string("\(manifest.model ?? tr("Desconocido")) · \(channelName(manifest.channel))"),
                    "path": .string(manifest.folder.path),
                ])
            }),
            "result": server.backupResult.map { .object(["text": .string($0.text), "error": .bool($0.isError)]) } ?? .null,
        ])
    }

    private static func channelName(_ channel: String) -> String {
        switch channel {
        case BackupChannel.receiver.rawValue: tr("Receptor 2.4G")
        case BackupChannel.cable.rawValue: tr("Cable")
        default: channel
        }
    }
}
