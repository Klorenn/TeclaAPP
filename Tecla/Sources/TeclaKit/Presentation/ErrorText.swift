import Foundation

/// The message for every error the session and the transport can throw, in
/// `Localization.current`.
public enum ErrorText {
    public static func message(for error: any Error) -> String {
        switch error {
        case let error as SessionError: message(for: error)
        case let error as SafetyError: blocked(reason(error))
        case let error as IOKitError: message(for: error)
        case let error as CableError: message(for: error)
        case let error as CableSafetyError: blocked(reason(error))
        case let error as ReceiverSaveError: message(for: error)
        case let error as KeymapError: message(for: error)
        case let error as MacroError: message(for: error)
        case let error as RestoreError: message(for: error)
        case AppError.notIdentified: tr("Todavía no se ha identificado el teclado.")
        case AppError.unknownModel: tr("Modelo desconocido: no se hacen copias.")
        case is CancellationError: tr("Operación cancelada.")
        default: tr("Error: %@", error.localizedDescription)
        }
    }

    static func message(for error: SessionError) -> String {
        message(for: error, includesPointer: SystemKeyIdle.includesPointer)
    }

    /// `includesPointer`: what tells Tecla someone is typing also counts the mouse
    /// (`SystemKeyIdle.includesPointer`, never on the Mac), so the text names it too.
    static func message(for error: SessionError, includesPointer: Bool) -> String {
        switch error {
        case .noResponse: tr("El teclado no responde: puede estar dormido o apagado. Pulsa una tecla y vuelve a intentarlo.")
        case .deviceError: tr("El teclado contestó con un error.")
        case .disconnected: tr("El receptor se ha desconectado.")
        case .userTyping:
            includesPointer
                ? tr("No se envió nada porque se estaba usando el teclado o el ratón. Vuelve a intentarlo sin tocarlos.")
                : tr("No se envió nada porque se estaba usando el teclado. Vuelve a intentarlo sin tocarlo.")
        case .blocked(let reason): blocked(Self.reason(reason))
        }
    }

    static func message(for error: IOKitError) -> String {
        message(for: error, platform: .current)
    }

    /// `platform`: the system Tecla runs on (injected by tests). Off macOS, one plain text for
    /// every code: these come from talking to an open keyboard (open failures have their own,
    /// `openFailureMessage`).
    static func message(for error: IOKitError, platform: AppDirectories.Platform) -> String {
        guard platform == .macOS else { return talkFailed }
        if error == .notPermitted {
            return tr("Falta permiso de Monitorización de entrada: Ajustes del Sistema › Privacidad y seguridad › Monitorización de entrada.")
        }
        return tr("Error de IOKit %@ al hablar con el receptor.", error.hex)
    }

    /// Why the keyboard could not be opened (`DeviceEvent.openFailed`), in plain words for each
    /// system. On macOS, exactly `message(for: IOKitError)`.
    public static func openFailureMessage(for error: IOKitError, platform: AppDirectories.Platform = .current) -> String {
        switch platform {
        case .macOS:
            return message(for: error, platform: .macOS)
        case .linux:
            // No udev rule for the keyboard; the window shows the command that installs it.
            if error == .notPermitted {
                return tr("Linux no dejó que Tecla abriera el teclado. Hay que instalar una regla una sola vez, en el archivo /etc/udev/rules.d/70-tecla.rules.")
            }
            return tr("No se pudo abrir el teclado. Desconéctalo, vuelve a conectarlo y prueba otra vez.")
        case .windows:
            // On Windows an open fails when another program holds the keyboard without sharing it.
            return tr("Otro programa tiene abierto el teclado. Cierra el programa del fabricante del teclado y cualquier otro configurador, y vuelve a intentarlo.")
        }
    }

    /// Off macOS: talking to an open keyboard failed.
    private static var talkFailed: String {
        tr("No se pudo hablar con el teclado. Desconéctalo, vuelve a conectarlo y prueba otra vez.")
    }

    static func message(for error: CableError) -> String {
        message(for: error, includesPointer: SystemKeyIdle.includesPointer, platform: .current)
    }

    static func message(for error: CableError, includesPointer: Bool, platform: AppDirectories.Platform) -> String {
        switch error {
        case .noResponse: tr("El teclado no contestó por el cable en 3 s.")
        case .unexpectedReply(let command): tr("El teclado contestó por el cable algo inesperado al comando %@.", hex(command))
        case .userTyping: message(for: SessionError.userTyping, includesPointer: includesPointer)
        case .disconnected: tr("El cable se ha desconectado.")
        case .transport(let code):
            platform == .macOS
                ? tr("Error de IOKit %@ al hablar con el teclado por el cable.", IOKitError(code: code).hex)
                : talkFailed
        case .blocked(let reason): blocked(Self.reason(reason))
        case .notIdentified: tr("Todavía no se ha identificado el teclado por el cable. No se ha escrito nada.")
        case .modelNotSupported: tr("Este modelo no admite guardar la iluminación por cable. No se ha escrito nada.")
        case .effectNotAllowed(let effect): tr("El efecto %ld no está en la lista del F99 Pro. No se ha escrito nada.", effect)
        case .settingsOutOfRange: tr("El brillo va de 0 a 9 y la velocidad de 0 a 4. No se ha escrito nada.")
        case .badBlock: tr("El bloque de iluminación leído no tiene la forma esperada. No se ha escrito nada.")
        case .badPalette: tr("La paleta de colores leída está vacía o no tiene la forma esperada. No se ha escrito nada.")
        case .notSavedWhileTyping:
            includesPointer
                ? tr("No se guardó nada porque se estaba usando el teclado o el ratón. Vuelve a intentarlo sin tocarlos.")
                : tr("No se guardó nada porque se estaba usando el teclado. Vuelve a intentarlo sin tocarlo.")
        case .writeNotConfirmed(let backup, let mismatch):
            mismatch
                ? tr("Al volver a leerlo, el teclado no tiene exactamente lo que se envió. No se ha reintentado. La copia de lo que tenía antes está en «%@».",
                     displayPath(backup))
                : tr("El guardado se interrumpió y no se pudo comprobar. No se ha reintentado. La copia de lo que tenía antes está en «%@».",
                     displayPath(backup))
        }
    }

    static func message(for error: KeymapError) -> String {
        switch error {
        case .notAssignable: tr("Esa función no se puede asignar a una tecla. No se ha escrito nada.")
        case .locked: tr("La tecla Fn y las teclas vacías del mapa original no se cambian. No se ha escrito nada.")
        case .outOfRange: tr("Esa tecla no está en el mapa del teclado. No se ha escrito nada.")
        case .changedMeanwhile:
            tr("El mapa de teclas cambió en el teclado desde que se leyó. Revisa los cambios y vuelve a guardar. No se ha escrito nada.")
        case .macroMissing: tr("La macro elegida no está en el teclado. No se ha escrito nada.")
        case .nothingToChange: tr("Ya estaba así; no se envió nada")
        case .implausibleBlock:
            tr("El mapa de teclas leído no se parece al de este teclado (teclas vacías o Fn distintas del mapa original). No se ha escrito nada.")
        }
    }

    static func message(for error: MacroError) -> String {
        switch error {
        // The limits come from the library's own constants, so a limit lifted later is said right.
        case .badName:
            tr("El nombre de una macro lleva de 1 a %ld caracteres sin acentos y no se repite en otra macro. No se ha escrito nada.",
               Macro.maxNameLength)
        case .tooManyMacros: tr("Caben %ld macros como mucho. No se ha escrito nada.", MacroPage.maxMacros)
        case .tooLong(let used):
            tr("Las macros ocupan %ld bytes y, por ahora, caben %ld. No se ha escrito nada.", used, MacroPage.safeCapacity)
        case .badEvent(let index):
            tr("El paso %ld de la macro no se puede guardar (espera de %ld a %ld ms y una tecla conocida). No se ha escrito nada.",
               index + 1, Int(MacroEvent.minDelay), Int(MacroEvent.maxDelay))
        case .unbalanced: tr("En una macro, cada tecla pulsada se suelta después, y solo una vez. No se ha escrito nada.")
        case .unreadablePage: tr("Este teclado tiene macros que Tecla no sabe leer. No las tocará. No se ha escrito nada.")
        case .inUse(let index): tr("Una tecla usa la macro %ld. Cambia esa tecla antes. No se ha escrito nada.", index + 1)
        case .notLast: tr("Solo se puede borrar la última macro. No se ha escrito nada.")
        }
    }

    static func message(for error: RestoreError) -> String {
        switch error {
        case .otherKeyboard: return tr("La copia es de otro teclado. No se ha escrito nada.")
        case .notCompleted(let backup, let macros, let keys):
            // Never «No se ha escrito nada»: the first write went out.
            let parts: [String?] = [
                tr("La restauración no se completó."),
                restorePart(macros, restored: tr("Las macros se restauraron y se comprobaron."),
                            notConfirmed: tr("Las macros se enviaron, pero no se pudieron comprobar."),
                            notSent: tr("Las macros no se enviaron.")),
                restorePart(keys, restored: tr("Las teclas se restauraron y se comprobaron."),
                            notConfirmed: tr("Las teclas se enviaron, pero no se pudieron comprobar."),
                            notSent: tr("Las teclas no se enviaron.")),
                tr("No se ha reintentado. La copia de lo que tenía antes de restaurar está en «%@».", displayPath(backup)),
            ]
            return parts.compactMap { $0 }.joined(separator: " ")
        }
    }

    private static func restorePart(_ part: RestorePart, restored: String, notConfirmed: String, notSent: String) -> String? {
        switch part {
        case .unchanged: nil
        case .restored: restored
        case .notConfirmed: notConfirmed
        case .notSent: notSent
        }
    }

    static func message(for error: ReceiverSaveError) -> String {
        switch error {
        case .notIdentified: tr("Todavía no se ha identificado el teclado por el receptor. No se ha escrito nada.")
        case .modelNotSupported: tr("Este modelo no admite guardar la iluminación por el receptor. No se ha escrito nada.")
        case .effectNotAllowed(let effect): message(for: CableError.effectNotAllowed(effect))
        case .settingsOutOfRange: message(for: CableError.settingsOutOfRange)
        case .badBlock: tr("El bloque de iluminación leído por el receptor no tiene la forma esperada. No se ha escrito nada.")
        case .badPalette: tr("La paleta de colores leída por el receptor está vacía o no tiene la forma esperada. No se ha escrito nada.")
        case .badPerKey: tr("Los colores por tecla leídos por el receptor no tienen la forma esperada. No se ha escrito nada.")
        case .notSavedWhileTyping: message(for: CableError.notSavedWhileTyping)
        case .writeNotConfirmed(let backup, let reason, _, _):
            // Over the radio nothing is ever sent twice, so «no se ha reintentado» always holds.
            tr("%1$@ No se ha reintentado ni restaurado nada. La copia de lo que tenía antes está en «%2$@».",
               notConfirmed(reason), displayPath(backup))
        }
    }

    private static func notConfirmed(_ reason: ReceiverSaveError.NotConfirmed) -> String {
        switch reason {
        case .mismatch: tr("No confirmado: al volver a leerlo, el teclado no tiene exactamente lo que se envió por radio.")
        case .interrupted: tr("No confirmado: el guardado por radio se interrumpió y no se pudo comprobar.")
        }
    }

    private static func blocked(_ reason: String) -> String {
        tr("Bloqueado por seguridad: %@", reason)
    }

    /// The path as this system writes it: with `~` for the home folder on the Mac and Linux; on
    /// Windows whole, with backslashes.
    public static func displayPath(_ url: URL) -> String {
        displayPath(url.path, home: FileManager.default.homeDirectoryForCurrentUser.path, platform: .current)
    }

    static func displayPath(_ path: String, home: String, platform: AppDirectories.Platform) -> String {
        switch platform {
        case .macOS, .linux:
            return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
        case .windows:
            var native = path
            // A drive path may come as `/C:/…`.
            if native.hasPrefix("/"), native.dropFirst(2).first == ":" { native.removeFirst() }
            return native.replacingOccurrences(of: "/", with: "\\")
        }
    }

    private static func reason(_ error: CableSafetyError) -> String {
        switch error {
        case .malformedFrame:
            tr("la trama por cable no tiene 520 bytes con 0x06 delante.")
        case .cableCommandNotAllowed(let command):
            tr("el comando %@ no está permitido por el cable.", hex(command))
        case .frameShapeNotAllowed(let command):
            tr("la trama del comando %@ no tiene la forma permitida.", hex(command))
        case .modelNotAllowed(let command):
            tr("el comando %@ solo se permite con un modelo de la lista identificado por cable.", hex(command))
        }
    }

    private static func reason(_ error: SafetyError) -> String {
        switch error {
        case .malformedFrame:
            tr("la trama no tiene 20 bytes con 0x13 delante y la suma correcta.")
        case .commandNotAllowed(let command, let channel):
            channel == .receiver
                ? tr("el comando %@ no está permitido por el receptor.", hex(command))
                : tr("el comando %@ no está permitido por el cable.", hex(command))
        case .frameShapeNotAllowed(let command):
            tr("la trama del comando %@ no tiene la forma permitida.", hex(command))
        }
    }

    private static func hex(_ byte: UInt8) -> String {
        let digits = String(byte, radix: 16, uppercase: true)
        return "0x" + (digits.count == 1 ? "0" + digits : digits)
    }
}
