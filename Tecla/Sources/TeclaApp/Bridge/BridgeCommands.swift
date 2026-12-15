import TeclaKit

/// A request from the window (or the shell), checked: exactly the table of desktop/PUENTE.md,
/// nothing more. There is no request for key maps, macros or restoring, and none that sends
/// bytes: everything a request can do to the keyboard goes through `AppModel`.
enum BridgeCommand: Equatable {
    case keyboardSelect(String)
    case hello
    case setLanguage(AppLanguage)
    case setAppearance(Appearance)
    case lightingSelect(effect: Int)
    case lightingSet(LightingEdit)
    case lightingPaint(keys: [Int], color: KeyColor)
    case lightingRevert
    case lightingSave
    case confirmAccept
    case confirmCancel
    case backupNow
    case recheck
    case keyActivity(down: Bool)
    case windowFocus(focused: Bool)
    case quit

    /// `lighting.set`: the values given, each already in its range.
    struct LightingEdit: Equatable {
        var brightness: Int?
        var speed: Int?
        var color: KeyColor?
        var multicolor: Bool?
    }

    /// Followed by a `state` once accepted: every request but these two.
    var sendsState: Bool {
        switch self {
        case .keyActivity, .windowFocus: false
        default: true
        }
    }
}

/// A request and its `id`.
struct BridgeRequest: Equatable {
    let id: Int
    let command: BridgeCommand
}

/// Why a line is not a request; `id` when one could be read, for the reply.
struct BridgeRefusal: Error, Equatable {
    enum Reason: Error, Equatable {
        /// Not JSON, not an object, no valid `id` or `cmd`, or data of the wrong type.
        case malformed
        /// A `cmd` the table does not have.
        case unknownCommand
        /// Data of the right type out of its range: a level, a colour, a language, an appearance.
        case outOfRange
    }

    let id: Int?
    let reason: Reason

    /// For the reply, in `Localization.current`.
    var text: String {
        switch reason {
        case .malformed: tr("El pedido no tiene la forma esperada. No se ha cambiado nada.")
        case .unknownCommand: tr("Tecla no conoce esa orden. No se ha cambiado nada.")
        case .outOfRange: tr("Un valor del pedido está fuera de lo permitido. No se ha cambiado nada.")
        }
    }
}

enum BridgeCommands {
    /// Parses and checks one line. Ranges that depend on the keyboard (effects, key ids) are
    /// checked when the request is run (`LightingSession`).
    static func parse(_ line: String, builtIn: Bool = false) -> Result<BridgeRequest, BridgeRefusal> {
        guard let value = JSONValue.parse(line), let fields = value.objectValue else {
            return .failure(BridgeRefusal(id: nil, reason: .malformed))
        }
        guard let id = fields["id"]?.intValue, id >= 1 else { return .failure(BridgeRefusal(id: nil, reason: .malformed)) }
        guard let cmd = fields["cmd"]?.stringValue else { return .failure(BridgeRefusal(id: id, reason: .malformed)) }
        do {
            return .success(BridgeRequest(id: id, command: try command(cmd, fields, builtIn: builtIn)))
        } catch {
            return .failure(BridgeRefusal(id: id, reason: error))
        }
    }

    /// The `id` at the start of a line too long to read, if it is there: `{"id":12,…`.
    static func id(inPrefix prefix: String) -> Int? {
        var rest = prefix.drop { $0 == " " || $0 == "\t" }
        guard rest.first == "{" else { return nil }
        rest = rest.dropFirst().drop { $0 == " " || $0 == "\t" }
        guard rest.hasPrefix("\"id\"") else { return nil }
        rest = rest.dropFirst(4).drop { $0 == " " || $0 == "\t" }
        guard rest.first == ":" else { return nil }
        rest = rest.dropFirst().drop { $0 == " " || $0 == "\t" }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, let next = rest.dropFirst(digits.count).first, next == "," || next == "}" || next == " ",
              let id = Int(digits), id >= 1 else { return nil }
        return id
    }

    /// `#rrggbb` (hex digits in either case).
    static func color(_ text: String) -> KeyColor? {
        let chars = Array(text.utf8)
        guard chars.count == 7, chars[0] == UInt8(ascii: "#") else { return nil }
        let digits = chars.dropFirst()
        guard digits.allSatisfy({ (0x30 ... 0x39).contains($0) || (0x41 ... 0x46).contains($0) || (0x61 ... 0x66).contains($0) }),
              let value = UInt32(String(decoding: digits, as: UTF8.self), radix: 16) else { return nil }
        return KeyColor(r: UInt8(value >> 16), g: UInt8((value >> 8) & 0xFF), b: UInt8(value & 0xFF))
    }

    private static func command(_ cmd: String, _ fields: [String: JSONValue], builtIn: Bool) throws(BridgeRefusal.Reason) -> BridgeCommand {
        // A hot-plug can switch keyboards before a queued window event reaches us.
        if cmd.hasPrefix("lighting.") || cmd.hasPrefix("confirm.") || cmd == "backup.now",
           let target = fields["keyboard"] {
            guard target.stringValue == (builtIn ? "builtIn" : "aula") else { throw .outOfRange }
        }
        switch cmd {
        case "keyboard.select":
            guard let name = fields["keyboard"]?.stringValue else { throw .malformed }
            guard name == "aula" || name == "builtIn" else { throw .outOfRange }
            return .keyboardSelect(name)
        case "hello": return .hello
        case "setLanguage":
            guard let id = fields["language"]?.stringValue else { throw .malformed }
            guard let language = AppLanguage(rawValue: id) else { throw .outOfRange }
            return .setLanguage(language)
        case "setAppearance":
            guard let id = fields["appearance"]?.stringValue else { throw .malformed }
            guard let appearance = Appearance(rawValue: id) else { throw .outOfRange }
            return .setAppearance(appearance)
        case "lighting.select":
            guard let effect = fields["effect"]?.intValue else { throw .malformed }
            return .lightingSelect(effect: effect)
        case "lighting.set":
            return .lightingSet(try edit(fields, builtIn: builtIn))
        case "lighting.paint":
            guard let keys = fields["keys"]?.arrayValue, let text = fields["color"]?.stringValue else { throw .malformed }
            let ids = keys.compactMap(\.intValue)
            guard ids.count == keys.count else { throw .malformed }
            guard let color = color(text) else { throw .outOfRange }
            return .lightingPaint(keys: ids, color: color)
        case "lighting.revert": return .lightingRevert
        case "lighting.save": return .lightingSave
        case "confirm.accept": return .confirmAccept
        case "confirm.cancel": return .confirmCancel
        case "backup.now": return .backupNow
        case "recheck": return .recheck
        case "keyActivity":
            guard let down = fields["down"]?.boolValue else { throw .malformed }
            return .keyActivity(down: down)
        case "windowFocus":
            guard let focused = fields["focused"]?.boolValue else { throw .malformed }
            return .windowFocus(focused: focused)
        case "quit": return .quit
        default: throw .unknownCommand
        }
    }

    /// At least one of `brightness`, `speed`, `color`, `multicolor`; each of its type and range.
    private static func edit(_ fields: [String: JSONValue], builtIn: Bool) throws(BridgeRefusal.Reason) -> BridgeCommand.LightingEdit {
        var edit = BridgeCommand.LightingEdit()
        if let value = fields["brightness"] {
            guard let level = value.intValue else { throw .malformed }
            guard (0 ... (builtIn ? BladeLighting.maxBrightness : EffectSimulator.maxBrightness)).contains(level) else { throw .outOfRange }
            edit.brightness = level
        }
        if let value = fields["speed"] {
            guard let level = value.intValue else { throw .malformed }
            guard (0 ... (builtIn ? BladeLighting.maxSpeed : EffectSimulator.maxSpeed)).contains(level) else { throw .outOfRange }
            edit.speed = level
        }
        if let value = fields["color"] {
            guard let text = value.stringValue else { throw .malformed }
            guard let color = color(text) else { throw .outOfRange }
            edit.color = color
        }
        if let value = fields["multicolor"] {
            guard let multicolor = value.boolValue else { throw .malformed }
            edit.multicolor = multicolor
        }
        guard edit != BridgeCommand.LightingEdit() else { throw .malformed }
        return edit
    }
}
