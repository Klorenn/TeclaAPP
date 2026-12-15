import TeclaKit

extension BridgeState {
    static var noBladeBackup: String {
        tr("El teclado integrado no deja leer lo que tiene, así que no hay nada que copiar.")
    }

    static func bladeConnection(_ blade: BuiltInKeyboardModel) -> JSONValue {
        var kind = "builtIn"
        var help = JSONValue.null
        if case .unusable(_, .notPermitted, _) = blade.status, blade.platform == .linux {
            kind = "noPermission"
            help = .object(["text": .string(ErrorText.openFailureMessage(for: .notPermitted, platform: .linux)),
                            "command": .string(LinuxUdevRule.installCommand)])
        }
        return .object([
            "kind": .string(kind), "title": .string(blade.model?.displayName ?? ""),
            "detail": .string(tr("Teclado integrado")),
            "message": blade.identity == nil ? .string(blade.detail) : .null, "help": help,
        ])
    }

    static func bladeKeyboard(_ blade: BuiltInKeyboardModel) -> JSONValue {
        guard let model = blade.model else { return .null }
        let keys = blade.keys.map { key -> JSONValue in
            .object([
                "id": .int(key.id), "label": .string(key.label), "x": .double(key.x),
                "index": model.perKey ? key.cells.first.map(JSONValue.int) ?? .null : .null,
                "row": .int(key.row), "width": .double(key.width), "tall": .bool(false),
            ])
        }
        return .object([
            "name": .string(model.displayName), "code": .string(blade.code),
            "firmware": blade.identity.map { .string($0.firmware) } ?? .null,
            "hasBattery": .bool(false), "approximate": .bool(true),
            "layout": .object(["columns": .double(BladeLayout.columns), "rows": .int(BladeLayout.rows),
                               "keys": .array(keys)]),
        ])
    }

    static func bladeLighting(_ blade: BuiltInKeyboardModel) -> JSONValue {
        guard let model = blade.model else { return .null }
        var draft = JSONValue.null
        if let d = blade.draft {
            draft = .object([
                "effect": .int(d.effect.rawValue), "brightness": .int(d.brightness), "speed": .int(d.speed),
                "color": .string(hex(d.color)), "multicolor": .bool(d.showsRandom && d.random),
                "usesBrightness": .bool(true), "usesSpeed": .bool(d.usesSpeed),
                "showsColor": .bool(d.showsColor), "showsMulticolor": .bool(d.showsRandom),
                "colorNote": .null, "custom": .bool(d.effect == .custom),
                "perKey": model.perKey ? .array(d.perKey.map { .string(hex($0)) }) : .null,
                "perKeyEditable": .bool(model.perKey && blade.editable), "perKeyNote": .null,
                "changed": .bool(blade.changed),
            ])
        }
        let result = blade.result.map { JSONValue.object(["text": .string($0.text), "error": .bool($0.isError)]) }
        return .object([
            "available": .bool(blade.draft != nil), "notes": .array(blade.notes.map(JSONValue.string)),
            "effects": .array(model.effects.map { .object(["id": .int($0.rawValue), "name": .string($0.displayName)]) }),
            "maxBrightness": .int(BladeLighting.maxBrightness), "maxSpeed": .int(BladeLighting.maxSpeed),
            "draft": draft, "saved": blade.remembered.map { .string("\($0.effect.displayName) · \($0.brightness) %") } ?? .null,
            "save": .object([
                "link": .string("builtIn"), "linkText": .string(tr("Teclado integrado")),
                "enabled": .bool(blade.editable), "busy": .bool(blade.busy),
                "note": .null, "result": result ?? .null,
            ]),
        ])
    }

    static func bladeConfirm(_ blade: BuiltInKeyboardModel) -> JSONValue {
        guard blade.needsConfirmation else { return .null }
        return .object([
            "title": .string(tr("¿Guardar en el teclado del laptop?")),
            "message": .string(tr("Tecla reemplazará las luces del teclado integrado de tu Razer. No se pueden leer ni copiar las luces actuales. Puedes cambiarlas otra vez. Esta función aún no se ha probado en este modelo.")),
            "accept": .string(tr("Guardar")), "cancel": .string(tr("Cancelar")),
        ])
    }
}
