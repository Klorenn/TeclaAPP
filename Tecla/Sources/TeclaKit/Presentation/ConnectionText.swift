/// The two lines on top of every section of the settings window: what is connected and how
/// (`KeyboardState`). Shared by the Mac's window and the desktop window's bridge.
public enum ConnectionText {
    /// «AULA F99 Pro», «Teclado dormido o apagado», «Sin receptor»…
    public static func title(_ state: KeyboardState) -> String {
        switch state {
        case .connected(let model): model.displayName
        case .unknownModel: tr("Modelo desconocido")
        case .connecting: tr("Buscando el teclado…")
        case .keyboardAsleep: tr("Teclado dormido o apagado")
        case .noReceiver: tr("Sin receptor")
        case .cable(let model): model?.displayName ?? tr("Conectado por cable")
        case .noPermission: tr("Falta permiso de Monitorización de entrada")
        case .recognized(let keyboard): keyboard.name
        }
    }

    /// «Receptor 2.4G», «Cable USB», «Conecta el receptor 2.4G del teclado»…; for another brand's
    /// keyboard, with `recognizedBattery` when it has one.
    public static func detail(_ state: KeyboardState, recognizedBattery: RecognizedBattery? = nil) -> String {
        switch state {
        case .connected, .connecting, .keyboardAsleep: tr("Receptor 2.4G")
        case .unknownModel(let code): tr("Receptor 2.4G · código %@ · solo lectura", code.hex)
        case .noReceiver: tr("Conecta el receptor 2.4G del teclado")
        case .cable(let model): model == nil ? tr("Cable USB · identificando el teclado…") : tr("Cable USB")
        case .noPermission: tr("Ajustes del Sistema › Privacidad y seguridad › Monitorización de entrada")
        case .recognized(let keyboard) where keyboard.isAula:
            keyboard.wireless ? tr("Receptor inalámbrico · reconocido · Tecla aún no puede configurarlo")
                              : tr("Cable USB · reconocido · Tecla aún no puede configurarlo")
        case .recognized(let keyboard):
            ([tr("%@ · reconocido · Tecla aún no puede configurarlo", keyboard.link.label)]
                + [recognizedBattery?.text].compactMap { $0 }).joined(separator: " · ")
        }
    }
}
