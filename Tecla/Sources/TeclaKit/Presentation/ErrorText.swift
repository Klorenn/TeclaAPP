import Foundation

/// Spanish messages for every error the session and the transport can throw.
public enum ErrorText {
    public static func message(for error: any Error) -> String {
        switch error {
        case let error as SessionError: message(for: error)
        case let error as SafetyError: "Bloqueado por seguridad: " + reason(error)
        case let error as IOKitError: message(for: error)
        case let error as CableError: message(for: error)
        case let error as CableSafetyError: "Bloqueado por seguridad: " + reason(error)
        case let error as ReceiverSaveError: message(for: error)
        case AppError.notIdentified: "Todavía no se ha identificado el teclado."
        case AppError.unknownModel: "Modelo desconocido: no se hacen copias."
        case is CancellationError: "Operación cancelada."
        default: "Error: " + error.localizedDescription
        }
    }

    static func message(for error: SessionError) -> String {
        switch error {
        case .noResponse: "El teclado no responde: puede estar dormido o apagado. Pulsa una tecla y vuelve a intentarlo."
        case .deviceError: "El teclado contestó con un error."
        case .disconnected: "El receptor se ha desconectado."
        case .userTyping: "No se envió nada porque se estaba usando el teclado. Vuelve a intentarlo sin tocarlo."
        case .blocked(let reason): "Bloqueado por seguridad: " + Self.reason(reason)
        }
    }

    static func message(for error: IOKitError) -> String {
        if error == .notPermitted {
            return "Falta permiso de Monitorización de entrada: Ajustes del Sistema → Privacidad y seguridad → Monitorización de entrada."
        }
        return "Error de IOKit \(error.hex) al hablar con el receptor."
    }

    static func message(for error: CableError) -> String {
        switch error {
        case .noResponse: "El teclado no contestó por el cable en 3 s."
        case .unexpectedReply(let command): "El teclado contestó por el cable algo inesperado al comando \(hex(command))."
        case .userTyping: message(for: SessionError.userTyping)
        case .disconnected: "El cable se ha desconectado."
        case .transport(let code): "Error de IOKit \(IOKitError(code: code).hex) al hablar con el teclado por el cable."
        case .blocked(let reason): "Bloqueado por seguridad: " + Self.reason(reason)
        case .notIdentified: "Todavía no se ha identificado el teclado por el cable. No se ha escrito nada."
        case .modelNotSupported: "Este modelo no admite guardar la iluminación por cable. No se ha escrito nada."
        case .effectNotAllowed(let effect): "El efecto \(effect) no está en la lista del F99 Pro. No se ha escrito nada."
        case .settingsOutOfRange: "El brillo va de 0 a 9 y la velocidad de 0 a 4. No se ha escrito nada."
        case .badBlock: "El bloque de iluminación leído no tiene la forma esperada. No se ha escrito nada."
        case .badPalette: "La paleta de colores leída está vacía o no tiene la forma esperada. No se ha escrito nada."
        case .notSavedWhileTyping: "No se guardó nada porque se estaba usando el teclado. Vuelve a intentarlo sin tocarlo."
        case .writeNotConfirmed(let backup, let mismatch):
            (mismatch ? "Al volver a leerlo, el teclado no tiene exactamente lo que se envió."
                      : "El guardado se interrumpió y no se pudo comprobar.")
                + " No se ha reintentado. La copia de lo que tenía antes está en «\(displayPath(backup))»."
        }
    }

    static func message(for error: ReceiverSaveError) -> String {
        switch error {
        case .notIdentified: "Todavía no se ha identificado el teclado por el receptor. No se ha escrito nada."
        case .modelNotSupported: "Este modelo no admite guardar la iluminación por el receptor. No se ha escrito nada."
        case .effectNotAllowed(let effect): message(for: CableError.effectNotAllowed(effect))
        case .settingsOutOfRange: message(for: CableError.settingsOutOfRange)
        case .badBlock: "El bloque de iluminación leído por el receptor no tiene la forma esperada. No se ha escrito nada."
        case .badPalette: "La paleta de colores leída por el receptor está vacía o no tiene la forma esperada. No se ha escrito nada."
        case .badPerKey: "Los colores por tecla leídos por el receptor no tienen la forma esperada. No se ha escrito nada."
        case .notSavedWhileTyping: message(for: CableError.notSavedWhileTyping)
        case .writeNotConfirmed(let backup, let reason, _):
            notConfirmed(reason)
                + " No se ha reintentado ni restaurado nada. La copia de lo que tenía antes está en «\(displayPath(backup))»."
        }
    }

    private static func notConfirmed(_ reason: ReceiverSaveError.NotConfirmed) -> String {
        switch reason {
        case .mismatch: "No confirmado: al volver a leerlo, el teclado no tiene exactamente lo que se envió por radio."
        case .noAck: "No confirmado: el teclado dejó de confirmar por radio lo que se le enviaba y el guardado se paró."
        case .deviceError: "No confirmado: el teclado contestó con un error y el guardado se paró."
        case .interrupted: "No confirmado: el guardado por radio se interrumpió y no se pudo comprobar."
        }
    }

    /// The path with `~` for the home folder.
    private static func displayPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.path
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    private static func reason(_ error: CableSafetyError) -> String {
        switch error {
        case .malformedFrame:
            "la trama por cable no tiene 520 bytes con 0x06 delante."
        case .cableCommandNotAllowed(let command):
            "el comando \(hex(command)) no está permitido por el cable."
        case .frameShapeNotAllowed(let command):
            "la trama del comando \(hex(command)) no tiene la forma permitida."
        case .modelNotAllowed(let command):
            "el comando \(hex(command)) solo se permite con un modelo de la lista identificado por cable."
        }
    }

    private static func reason(_ error: SafetyError) -> String {
        switch error {
        case .malformedFrame:
            "la trama no tiene 20 bytes con 0x13 delante y la suma correcta."
        case .commandNotAllowed(let command, let channel):
            "el comando \(hex(command)) no está permitido por \(channel == .receiver ? "el receptor" : "el cable")."
        case .frameShapeNotAllowed(let command):
            "la trama del comando \(hex(command)) no tiene la forma permitida."
        }
    }

    private static func hex(_ byte: UInt8) -> String {
        let digits = String(byte, radix: 16, uppercase: true)
        return "0x" + (digits.count == 1 ? "0" + digits : digits)
    }
}
