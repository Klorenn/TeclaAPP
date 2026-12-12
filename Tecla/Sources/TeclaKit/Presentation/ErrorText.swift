import Foundation

/// Spanish messages for every error the session and the transport can throw.
public enum ErrorText {
    public static func message(for error: any Error) -> String {
        switch error {
        case let error as SessionError: message(for: error)
        case let error as SafetyError: "Bloqueado por seguridad: " + reason(error)
        case let error as IOKitError: message(for: error)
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
