public enum ConnectionKind: Sendable, Equatable { case receiver, cable }

public enum KeyboardState: Equatable, Sendable {
    case noPermission, noReceiver, keyboardAsleep
    /// A receiver session exists and the first identify is running (or being retried).
    case connecting
    case connected(KeyboardModel)
    case unknownModel(ModelCode)
    /// The keyboard on its cable; the model once identified by cable.
    case cable(KeyboardModel?)
}

public enum StatusFormatter {
    public static func menuTitle(_ b: BatteryStatus?) -> String {
        guard let b else { return "—" }
        return "\(b.percent) %" + (b.isCharging ? " ⚡" : "")
    }

    public static func detail(_ s: KeyboardState, battery: BatteryStatus?) -> String {
        switch s {
        case .noPermission: return "Falta permiso de Monitorización de entrada"
        case .noReceiver: return "Sin receptor"
        case .connecting: return "Receptor conectado · buscando el teclado…"
        case .keyboardAsleep: return "Teclado dormido o apagado"
        case .connected(let model):
            return "\(model.displayName) · receptor 2.4G" + batteryText(battery)
        case .unknownModel(let code): return "Modelo desconocido (solo lectura) · código \(code.hex)"
        case .cable(let model):
            return "Conectado por cable" + (model.map { " · \($0.displayName)" } ?? "") + batteryText(battery)
        }
    }

    /// « · 87 %», plus « · cargando»; empty without a reading.
    private static func batteryText(_ b: BatteryStatus?) -> String {
        guard let b else { return "" }
        return " · \(b.percent) %" + (b.isCharging ? " · cargando" : "")
    }
}
