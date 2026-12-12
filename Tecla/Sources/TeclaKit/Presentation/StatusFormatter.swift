public enum ConnectionKind: Sendable, Equatable { case receiver, cable }

public enum KeyboardState: Equatable, Sendable {
    case noPermission, noReceiver, keyboardAsleep
    /// A receiver session exists and the first identify is running (or being retried).
    case connecting
    case connected(KeyboardModel)
    case unknownModel(ModelCode)
    case cable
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
            var text = "\(model.displayName) · receptor 2.4G"
            if let b = battery {
                text += " · \(b.percent) %"
                if b.isCharging { text += " · cargando" }
            }
            return text
        case .unknownModel(let code): return "Modelo desconocido (solo lectura) · código \(code.hex)"
        case .cable: return "Conectado por cable · funciones por cable pendientes"
        }
    }
}
