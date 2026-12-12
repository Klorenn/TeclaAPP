import Foundation

public enum ConnectionKind: Sendable, Equatable { case receiver, cable }

public enum KeyboardState: Equatable, Sendable {
    case noPermission, noReceiver, keyboardAsleep
    /// A receiver session exists and the first identify is running (or being retried).
    case connecting
    case connected(KeyboardModel)
    case unknownModel(ModelCode)
    /// The keyboard on its cable; the model once identified by cable.
    case cable(KeyboardModel?)
    /// An AULA keyboard Tecla cannot configure, recognised from IOKit properties only (never
    /// opened): its name, and whether it is a wireless receiver. Only while there is neither a
    /// receiver nor a cable.
    case recognized(String, wireless: Bool)
}

public enum StatusFormatter {
    /// «88 %», or «—». While charging, the menu bar adds `bolt.fill` next to it.
    public static func menuTitle(_ b: BatteryStatus?) -> String {
        guard let b else { return "—" }
        return "\(b.percent) %"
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
        case .recognized(let name, _):
            return "\(name) · reconocido · Tecla aún no puede configurarlo"
        }
    }

    /// « · 87 %», plus « · cargando»; empty without a reading.
    private static func batteryText(_ b: BatteryStatus?) -> String {
        guard let b else { return "" }
        return " · \(b.percent) %" + (b.isCharging ? " · cargando" : "")
    }

    // MARK: - Battery estimate

    /// «unos 40 min» (in fives) under 2 h, «unas 5 h» under 48 h, «unos 3 días» from there.
    /// `spoken` spells the units out for VoiceOver: «unos 40 minutos», «unas 5 horas».
    public static func duration(_ seconds: TimeInterval, spoken: Bool = false) -> String {
        let seconds = max(0, seconds)
        let minutes = max(5, Int((seconds / 300).rounded()) * 5)
        if minutes < 120 { return "unos \(minutes) \(spoken ? "minutos" : "min")" }
        let hours = Int((seconds / 3600).rounded())
        if hours < 48 { return "unas \(hours) \(spoken ? "horas" : "h")" }
        return "unos \(max(2, Int((seconds / 86_400).rounded()))) días"
    }

    /// For `estado.txt`: «88 % · cargando · lleno en unos 40 min», «100 % · cargado»,
    /// «88 % · quedan unos 3 días», or «88 % · calculando cuánto queda…» while there is no
    /// estimate yet; «—» without a reading.
    public static func batteryText(_ b: BatteryStatus?, estimate: BatteryEstimate?) -> String {
        guard let b else { return "—" }
        return "\(b.percent) % · " + lowercasedFirst(line(b, estimate: estimate))
    }

    /// The line under the percentage (settings header and menu): «Cargando · lleno en unos
    /// 40 min», «Cargando · calculando cuánto falta…», «Cargado», «Quedan unos 3 días» or
    /// «Calculando cuánto queda…»; `nil` without a reading.
    public static func batteryLine(_ b: BatteryStatus?, estimate: BatteryEstimate?) -> String? {
        guard let b else { return nil }
        return line(b, estimate: estimate)
    }

    /// «Batería 88 %, cargando, lleno en unos 40 minutos», «Batería 100 %, cargada»,
    /// «Batería 88 %, quedan unos 3 días».
    public static func batteryAccessibilityLabel(_ b: BatteryStatus, estimate: BatteryEstimate?) -> String {
        let head = "Batería \(b.percent) %"
        if isFull(b, estimate: estimate) { return head + ", cargada" }
        switch (b.isCharging, estimate) {
        case (true, .timeToFull(let t)?): return head + ", cargando, lleno en \(duration(t, spoken: true))"
        case (true, .chargingNoProgress?): return head + ", cargando; el teclado no informa del avance"
        case (true, _): return head + ", cargando"
        case (false, .timeLeft(let t)?): return head + ", quedan \(duration(t, spoken: true))"
        case (false, _): return head
        }
    }

    private static func line(_ b: BatteryStatus, estimate: BatteryEstimate?) -> String {
        if isFull(b, estimate: estimate) { return "Cargado" }
        switch (b.isCharging, estimate) {
        case (true, .timeToFull(let t)?): return "Cargando · lleno en \(duration(t))"
        case (true, .chargingNoProgress?): return "Cargando · el teclado no informa del avance"
        case (true, _): return "Cargando · calculando cuánto falta…"
        case (false, .timeLeft(let t)?): return "Quedan \(duration(t))"
        case (false, _): return "Calculando cuánto queda…"
        }
    }

    /// The reading's own flag, 100 % while charging, or the estimate saying so while charging.
    private static func isFull(_ b: BatteryStatus, estimate: BatteryEstimate?) -> Bool {
        b.isFull || (b.isCharging && (b.percent >= 100 || estimate == .full))
    }

    private static func lowercasedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }
}
