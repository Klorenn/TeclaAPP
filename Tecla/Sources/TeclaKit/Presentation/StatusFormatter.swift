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
    /// A keyboard Tecla cannot configure, recognised from IOKit properties only (never opened):
    /// AULA's, or another brand's. Only while there is neither a receiver nor a cable.
    case recognized(RecognizedKeyboard)
}

public enum StatusFormatter {
    /// «88 %», or «—». While charging, the menu bar adds `bolt.fill` next to it.
    public static func menuTitle(_ b: BatteryStatus?) -> String {
        guard let b else { return "—" }
        return percent(b.percent)
    }

    /// «88 %» in Spanish, «88%» in English…
    public static func percent(_ value: Int) -> String {
        tr("%ld %%", value)
    }

    /// `recognizedBattery`: the battery of a recognised keyboard of another brand, shown after it
    /// («Logitech G915 · Bluetooth · 81 %»); `battery` is AULA's and is never shown for it.
    public static func detail(_ s: KeyboardState, battery: BatteryStatus?,
                              recognizedBattery: RecognizedBattery? = nil) -> String {
        switch s {
        case .noPermission: return tr("Falta permiso de Monitorización de entrada")
        case .noReceiver: return tr("Sin receptor")
        case .connecting: return tr("Receptor conectado · buscando el teclado…")
        case .keyboardAsleep: return tr("Teclado dormido o apagado")
        case .connected(let model):
            return ([tr("%@ · receptor 2.4G", model.displayName)] + batteryParts(battery)).joined(separator: " · ")
        case .unknownModel(let code): return tr("Modelo desconocido (solo lectura) · código %@", code.hex)
        case .cable(let model):
            return ([tr("Conectado por cable")] + [model?.displayName].compactMap { $0 } + batteryParts(battery))
                .joined(separator: " · ")
        case .recognized(let keyboard):
            // Another brand: «Logitech G915 · Bluetooth».
            guard keyboard.isAula else {
                return ([keyboard.name, keyboard.link.label] + [recognizedBattery?.text].compactMap { $0 })
                    .joined(separator: " · ")
            }
            return tr("%@ · reconocido · Tecla aún no puede configurarlo", keyboard.name)
        }
    }

    /// «87 %», plus «cargando»; nothing without a reading.
    private static func batteryParts(_ b: BatteryStatus?) -> [String] {
        guard let b else { return [] }
        return [percent(b.percent)] + (b.isCharging ? [tr("cargando")] : [])
    }

    // MARK: - Battery estimate

    /// Past this, an estimate is no number: «más de 30 días».
    static let maxDuration: TimeInterval = 30 * 86_400

    /// «unos 40 min» (in fives) under 2 h, «unas 5 h» under 48 h, «unos 3 días» up to 30 days,
    /// «más de 30 días» past them. `spoken` spells the units out for VoiceOver: «unos 40
    /// minutos», «unas 5 horas».
    public static func duration(_ seconds: TimeInterval, spoken: Bool = false) -> String {
        let seconds = max(0, seconds)
        if seconds > maxDuration { return tr("más de 30 días") }
        let minutes = max(5, Int((seconds / 300).rounded()) * 5)
        if minutes < 120 { return spoken ? tr("unos %ld minutos", minutes) : tr("unos %ld min", minutes) }
        let hours = Int((seconds / 3600).rounded())
        if hours < 48 { return spoken ? tr("unas %ld horas", hours) : tr("unas %ld h", hours) }
        return tr("unos %ld días", max(2, Int((seconds / 86_400).rounded())))
    }

    /// A nominal time left (`DischargeModel`): «menos de 1 h» (spoken «menos de 1 hora») under
    /// an hour, 0 included, since minutes would be false precision; `duration` from there.
    static func approxDuration(_ seconds: TimeInterval, spoken: Bool = false) -> String {
        guard seconds < 3600 else { return duration(seconds, spoken: spoken) }
        return spoken ? tr("menos de 1 hora") : tr("menos de 1 h")
    }

    /// «9 min» under an hour, «1 h 10 min» from there: whole minutes, rounded down.
    public static func hoursAndMinutes(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds / 60))
        return minutes < 60 ? tr("%ld min", minutes) : tr("%ld h %ld min", minutes / 60, minutes % 60)
    }

    /// For `estado.txt`: «88 % · cargando · lleno en unos 40 min», «100 % · cargado»,
    /// «88 % · quedan unos 3 días», «100 % · quedan unos 17 días (aprox.)», «88 % · cargando
    /// desde hace 1 h 10 min; el teclado no actualiza el % hasta volver a enchufar el cable», or
    /// «88 % · calculando cuánto queda…»
    /// while there is no estimate yet; «—» without a reading. `now` places the countdown and the
    /// time since the plug-in.
    public static func batteryText(_ b: BatteryStatus?, estimate: BatteryEstimate?, now: Date = Date()) -> String {
        guard let b else { return "—" }
        if b.isCharging, !isFull(b, estimate: estimate), case .chargingNoProgress(let since)? = estimate {
            return percent(b.percent) + " · "
                + tr("cargando desde hace %@; el teclado no actualiza el %% hasta volver a enchufar el cable",
                     hoursAndMinutes(now.timeIntervalSince(since)))
        }
        return percent(b.percent) + " · " + lowercasedFirst(line(b, estimate: estimate, now: now))
    }

    /// The line under the percentage (settings header and menu): «Cargando · lleno en unos
    /// 40 min», «Cargando · lleno en unos 25 min (aprox.)», «Cargando desde hace 1 h 10 min ·
    /// para ver el % real, desenchufa y vuelve a enchufar el cable», «Cargando · calculando
    /// cuánto falta…», «Cargado», «Quedan unos 3 días», «Quedan unos 17 días (aprox.)» or
    /// «Calculando cuánto queda…»; `nil` without a reading.
    public static func batteryLine(_ b: BatteryStatus?, estimate: BatteryEstimate?, now: Date = Date()) -> String? {
        guard let b else { return nil }
        return line(b, estimate: estimate, now: now)
    }

    /// «Batería 88 %, cargando, lleno en unos 40 minutos», «Batería 100 %, cargada»,
    /// «Batería 88 %, quedan unos 3 días».
    public static func batteryAccessibilityLabel(_ b: BatteryStatus, estimate: BatteryEstimate?,
                                                 now: Date = Date()) -> String {
        let p = b.percent
        if isFull(b, estimate: estimate) { return tr("Batería %ld %%, cargada", p) }
        switch (b.isCharging, estimate) {
        case (true, .timeToFull(let t)?): return tr("Batería %ld %%, cargando, lleno en %@", p, duration(t, spoken: true))
        case (true, .chargingUntil(let end)?):
            guard let left = countdown(to: end, now: now) else { return tr("Batería %ld %%, cargando, ya debería estar lleno", p) }
            return tr("Batería %ld %%, cargando, lleno en %@, aproximadamente", p, left)
        case (true, .chargingNoProgress(let since)?):
            return tr("Batería %ld %%, cargando desde hace %@; el teclado no actualiza el %% hasta volver a enchufar el cable",
                      p, hoursAndMinutes(now.timeIntervalSince(since)))
        case (true, _): return tr("Batería %ld %%, cargando", p)
        case (false, .timeLeft(let t)?): return tr("Batería %ld %%, quedan %@", p, duration(t, spoken: true))
        case (false, .timeLeftApprox(let t)?):
            return tr("Batería %ld %%, quedan %@, aproximadamente", p, approxDuration(t, spoken: true))
        case (false, _): return tr("Batería %ld %%", p)
        }
    }

    /// Starts with a capital where the language has them («About 3 days remaining»).
    private static func line(_ b: BatteryStatus, estimate: BatteryEstimate?, now: Date) -> String {
        if isFull(b, estimate: estimate) { return tr("Cargado") }
        let text: String = switch (b.isCharging, estimate) {
        case (true, .timeToFull(let t)?): tr("Cargando · lleno en %@", duration(t))
        case (true, .chargingUntil(let end)?):
            if let left = countdown(to: end, now: now) {
                tr("Cargando · lleno en %@ (aprox.)", left)
            } else {
                tr("Cargando · ya debería estar lleno; desenchufa y vuelve a enchufar el cable para comprobarlo")
            }
        case (true, .chargingNoProgress(let since)?):
            tr("Cargando desde hace %@ · para ver el %% real, desenchufa y vuelve a enchufar el cable",
               hoursAndMinutes(now.timeIntervalSince(since)))
        case (true, _): tr("Cargando · calculando cuánto falta…")
        case (false, .timeLeft(let t)?): tr("Quedan %@", duration(t))
        case (false, .timeLeftApprox(let t)?): tr("Quedan %@ (aprox.)", approxDuration(t))
        case (false, _): tr("Calculando cuánto queda…")
        }
        return uppercasedFirst(text)
    }

    /// «unos 25 min», «unos 1 h 12 min», «1 min»: the whole minutes left, rounded up, so it
    /// never says 0 before the time is up; `nil` once it is.
    private static func countdown(to end: Date, now: Date) -> String? {
        let left = end.timeIntervalSince(now)
        guard left > 0 else { return nil }
        let minutes = Int((left / 60).rounded(.up))
        return minutes == 1 ? hoursAndMinutes(60) : tr("unos %@", hoursAndMinutes(Double(minutes) * 60))
    }

    /// The reading's own flag, 100 % while charging, or the estimate saying so while charging.
    private static func isFull(_ b: BatteryStatus, estimate: BatteryEstimate?) -> Bool {
        b.isFull || (b.isCharging && (b.percent >= 100 || estimate == .full))
    }

    private static func lowercasedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }

    private static func uppercasedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}
