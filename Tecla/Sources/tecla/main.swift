import Foundation
import TeclaKit

// `tecla <orden>`: phase-0 diagnostics for the AULA keyboard behind the 2.4G receiver.
// `list` opens nothing; `listen` opens the receiver and sends nothing; the rest send only the
// reads `SafetyGate` allows. Keystrokes are never printed (the transport drops them).

enum Command: Equatable {
    case list
    case listen(seconds: Int)
    case detect
    case battery
    case dump(Block)
    case backup

    init?(_ arguments: [String]) {
        guard let name = arguments.first else { return nil }
        let rest = arguments.dropFirst()
        switch (name, rest.count) {
        case ("list", 0): self = .list
        case ("listen", 0): self = .listen(seconds: 30)
        case ("listen", 1):
            guard let seconds = Int(rest[rest.startIndex]), seconds > 0 else { return nil }
            self = .listen(seconds: seconds)
        case ("detect", 0): self = .detect
        case ("battery", 0): self = .battery
        case ("dump", 1):
            guard let block = Block(rawValue: rest[rest.startIndex]) else { return nil }
            self = .dump(block)
        case ("backup", 0): self = .backup
        default: return nil
        }
    }

    /// One text, so each language aligns its own columns.
    static var usage: String {
        tr("Uso: tecla <orden>\n  list               receptores y cables conectados (no abre nada)\n  listen [segundos]  imprime cada trama 0x13 que llega (30 s por defecto); no envía nada\n  detect             código de modelo y firmware (envía 0x05)\n  battery            batería (0x05 y 0x4A; si no contesta, espera avisos 0x0A 10 s)\n  dump <bloque>      vuelca un bloque: keymap, perKeyRGB, macros, lighting o palettes\n  backup             copia todos los bloques en ~/Library/Application Support/Tecla/Backups")
    }
}

enum CLIError: Error {
    case noReceiver(cableConnected: Bool)
    case unknownModel(ModelCode)
    case noBatteryNotice
}

enum CLI {
    static var permissionMessage: String {
        tr("Falta permiso de Monitorización de entrada para la app desde la que ejecutas tecla (Terminal o Claude): Ajustes del Sistema › Privacidad y seguridad › Monitorización de entrada")
    }

    static func run(_ command: Command) async throws {
        if command == .list { return list() }
        let transport = try await openReceiver(within: .seconds(3))
        let session = KeyboardSession(transport: transport, idle: SystemKeyIdle())
        switch command {
        case .list: break
        case .listen(let seconds): try await listen(session, seconds: seconds)
        case .detect: try await detect(session)
        case .battery: try await battery(session)
        case .dump(let block): try await dump(block, session)
        case .backup: try await backup(session)
        }
    }

    // MARK: - Commands

    static func list() {
        let devices = IOKitDeviceMonitor.listMatching()
        if devices.isEmpty { note(tr("No hay ningún receptor 3554:FA09 ni cable 258A:010C conectado.")) }
        devices.forEach { output($0.description) }
    }

    static func listen(_ session: KeyboardSession, seconds: Int) async throws {
        note(tr("Escuchando el receptor %ld s. No se envía nada.", seconds))
        let receiverGone = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await event in session.events {
                    switch event {
                    case .frame(let bytes): output(hex(bytes))
                    case .sent(let bytes): output(tr("enviado: %@", hex(bytes)))
                    case .battery: break
                    }
                }
                return true
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        if receiverGone { throw SessionError.disconnected }
    }

    static func detect(_ session: KeyboardSession) async throws {
        let identity = try await session.identify()
        output(tr("Código: %@", identity.code.hex))
        output(tr("Modelo: %@", ModelCatalog.model(for: identity.code)?.displayName ?? tr("desconocido")))
        output(tr("Firmware: %@", hex(identity.firmware)))
    }

    static func battery(_ session: KeyboardSession) async throws {
        try await identifyKnownModel(session)
        do {
            let status = try await session.readBattery()
            output(tr("Batería: %@ (respuesta a 0x4A)", describe(status)))
        } catch SessionError.noResponse {
            note(tr("El teclado no contesta a 0x4A; espero avisos de batería (0x0A) durante 10 s."))
            guard let status = await firstBatteryNotice(session, within: .seconds(10)) else {
                throw CLIError.noBatteryNotice
            }
            output(tr("Batería: %@ (aviso 0x0A)", describe(status)))
        }
    }

    static func dump(_ block: Block, _ session: KeyboardSession) async throws {
        try await identifyKnownModel(session)
        let data = try await session.readBlock(block)
        output("\(block.rawValue): \(data.count) bytes")
        for offset in stride(from: 0, to: data.count, by: 16) {
            let row = data[offset..<min(offset + 16, data.count)]
            output(String(format: "%04X  ", offset) + hex(Array(row)))
        }
        if block == .lighting {
            if let summary = LightingSummary.parse(data) {
                output(tr("Efecto %1$ld (%2$@) · Brillo %3$ld · Velocidad %4$ld", summary.effect,
                          LightingSummary.name(for: summary.effect), summary.brightness, summary.speed))
            } else {
                output(tr("El bloque no tiene el formato esperado (128 bytes con el marcador FF FF o FF F0)."))
            }
        }
    }

    static func backup(_ session: KeyboardSession) async throws {
        let (identity, model) = try await identifyKnownModel(session)
        let reads: [(key: String, block: Block, layer: UInt8)] = [
            ("keymap-0", .keymap, 0), ("keymap-1", .keymap, 1), ("perKeyRGB", .perKeyRGB, 0),
            ("macros", .macros, 0), ("lighting", .lighting, 0), ("palettes", .palettes, 0),
        ]
        var blocks: [String: [UInt8]] = [:]
        for read in reads {
            note(tr("Leyendo %@…", read.key))
            blocks[read.key] = try await session.readBlock(read.block, layer: read.layer)
        }
        let folder = try BackupStore(root: BackupStore.defaultRoot).save(
            identity: identity, model: model, blocks: blocks,
            lighting: blocks["lighting"].flatMap { LightingSummary.parse($0, palette: blocks["palettes"]) }, date: Date())
        output(tr("Copia guardada en %@", folder.path))
    }

    // MARK: - Receiver

    /// Waits up to `limit` for the first receiver the monitor opens. The monitor's stream is
    /// read by a task that lives for the whole run: ending it would close the receiver.
    static func openReceiver(within limit: Duration) async throws -> any HIDTransport {
        let events = IOKitDeviceMonitor().events()
        let (relay, relaySink) = AsyncStream.makeStream(of: DeviceEvent.self)
        Task {
            for await event in events { relaySink.yield(event) }
            relaySink.finish()
        }
        let found = await withTaskGroup(of: DeviceEvent?.self) { group in
            group.addTask {
                for await event in relay {
                    switch event {
                    case .connected(let info, .receiver?) where info.kind == .receiver: return event
                    case .openFailed: return event
                    default: continue
                    }
                }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        switch found {
        case .connected(let info, .receiver(let transport)?)?:
            note(tr("Receptor: %@", info.description))
            return transport
        case .openFailed(_, let error)?:
            throw error
        default:
            let cable = IOKitDeviceMonitor.listMatching().contains { $0.kind == .cable }
            throw CLIError.noReceiver(cableConnected: cable)
        }
    }

    /// Identifies the keyboard; anything but a catalogued model stops here (only 0x05 is allowed).
    @discardableResult
    static func identifyKnownModel(_ session: KeyboardSession) async throws -> (Identity, KeyboardModel) {
        let identity = try await session.identify()
        guard let model = ModelCatalog.model(for: identity.code) else { throw CLIError.unknownModel(identity.code) }
        note(tr("Modelo: %@", model.displayName))
        return (identity, model)
    }

    static func firstBatteryNotice(_ session: KeyboardSession, within limit: Duration) async -> BatteryStatus? {
        await withTaskGroup(of: BatteryStatus?.self) { group in
            group.addTask {
                for await event in session.events {
                    if case .battery(let status) = event { return status }
                }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: - Output

    static func message(for error: any Error) -> String {
        switch error {
        case CLIError.noReceiver(let cableConnected):
            cableConnected
                ? tr("Solo está conectado el cable (258A:010C). Esta versión de tecla habla solo con el receptor 2.4G.")
                : tr("No encuentro el receptor 2.4G (3554:FA09). ¿Está enchufado?")
        case CLIError.unknownModel(let code):
            tr("Modelo desconocido (código %@): por seguridad solo se permite identificarlo.", code.hex)
        case CLIError.noBatteryNotice:
            tr("No llegó ningún aviso de batería en 10 s.")
        case let error as IOKitError where error == .notPermitted:
            permissionMessage
        default:
            ErrorText.message(for: error)
        }
    }

    static func describe(_ status: BatteryStatus) -> String {
        status.isCharging ? tr("%@, cargando", StatusFormatter.percent(status.percent)) : StatusFormatter.percent(status.percent)
    }

    static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    /// Results, on stdout, unbuffered so nothing is lost on `exit`.
    static func output(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    /// Progress and errors, on stderr.
    static func note(_ line: String) {
        FileHandle.standardError.write(Data((line + "\n").utf8))
    }
}

Localization.current = .preferred(from: Locale.preferredLanguages)
let arguments = Array(CommandLine.arguments.dropFirst())
if ["help", "-h", "--help"].contains(arguments.first) {
    CLI.output(Command.usage)
    exit(0)
}
guard let command = Command(arguments) else {
    CLI.note(Command.usage)
    exit(64)
}
do {
    try await CLI.run(command)
    exit(0)
} catch {
    CLI.note(CLI.message(for: error))
    exit(1)
}
