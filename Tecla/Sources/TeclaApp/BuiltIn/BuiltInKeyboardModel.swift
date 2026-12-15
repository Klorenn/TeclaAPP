import Foundation
import Observation
import TeclaKit

@MainActor @Observable
final class BuiltInKeyboardModel {
    enum Status {
        case absent
        case unusable(BladeModel, BuiltInProblem, interfaces: [HidDeviceEntry])
        case identifying(BladeModel)
        case ready(BladeModel, BladeIdentity)
        case failed(BladeModel, String)
    }

    private(set) var status = Status.absent
    private(set) var draft: BladeLighting?
    private(set) var remembered: BladeLighting?
    private(set) var busy = false
    private(set) var result: (text: String, isError: Bool)?
    private(set) var needsConfirmation = false
    private var approved = false
    private var writer: BladeLightingWriter?
    private var baseline: BladeLighting?
    private var metrics = ""
    private let events: @Sendable () -> AsyncStream<BuiltInKeyboardEvent>
    private let idle: any KeyIdleProvider
    private let memory: BladeMemory
    let platform: AppDirectories.Platform
    private let openRazerLoaded: @Sendable () -> Bool
    private let refresh: @Sendable () -> Void
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?

    init(events: @escaping @Sendable () -> AsyncStream<BuiltInKeyboardEvent>,
         idle: any KeyIdleProvider, memory: BladeMemory, platform: AppDirectories.Platform,
         openRazerLoaded: @escaping @Sendable () -> Bool = { false },
         refresh: @escaping @Sendable () -> Void = {}) {
        self.events = events
        self.idle = idle
        self.memory = memory
        self.platform = platform
        self.openRazerLoaded = openRazerLoaded
        self.refresh = refresh
    }

    var model: BladeModel? {
        switch status {
        case .absent: nil
        case .ready(let m, _), .identifying(let m), .unusable(let m, _, _), .failed(let m, _): m
        }
    }

    var identity: BladeIdentity? {
        if case .ready(_, let value) = status { value } else { nil }
    }

    var keys: [BladeKey] {
        BladeLayout.keys(physical: BladeLayout.physical(forLayoutID: identity?.layoutID ?? 1))
    }

    var code: String { String(format: "1532:%04X", model?.productID ?? 0) }

    var detail: String {
        switch status {
        case .unusable(_, .notPermitted, _): tr("Falta un permiso")
        case .unusable(_, .noControlInterface, _): tr("No se encontró una interfaz de luces única.")
        case .unusable: tr("No se pudo abrir el teclado integrado.")
        case .failed(_, let message): message
        case .identifying: tr("Leyendo el teclado integrado…")
        default: tr("Teclado integrado")
        }
    }

    var notes: [String] {
        var lines = [tr("Este teclado no deja leer sus luces. Tecla muestra lo último que guardó, que puede ser distinto de lo que ves ahora.")]
        if platform == .windows {
            lines.append(tr("Razer Synapse puede cambiar las luces. Ciérralo si los cambios no se mantienen."))
        } else if platform == .linux && openRazerLoaded() {
            lines.append(tr("OpenRazer también maneja este teclado y puede cambiar lo que guardes aquí."))
        }
        return lines
    }

    var diagnostics: String {
        guard let model else { return "" }
        var lines = ["\(model.displayName) · \(code)", detail]
        if let identity {
            lines.append("\(identity.firmware) · layout \(identity.layoutID) · \(identity.variant) · \(identity.brightness)%")
        }
        if case .unusable(_, let problem, let interfaces) = status {
            if case .openFailed = problem { lines.append("openFailed") }
            for i in interfaces {
                lines.append("USB \(i.interfaceNumber) · page \(i.usagePage) · usage \(i.usage)")
            }
        }
        lines.append(metrics)
        if let result { lines.append(result.text) }
        return lines.joined(separator: "\n")
    }

    func start() {
        guard monitor == nil else { return }
        monitor = Task { [weak self, events] in
            for await event in events() {
                guard let self, !Task.isCancelled else { break }
                reading?.cancel()
                writer = nil
                draft = nil
                remembered = nil
                baseline = nil
                result = nil
                metrics = ""
                needsConfirmation = false
                approved = false
                switch event {
                case .gone: status = .absent
                case .unusable(let model, let reason, let entries):
                    status = .unusable(model, reason, interfaces: entries)
                case .found(let model, let transport):
                    writer = BladeLightingWriter(transport: transport, model: model, idle: idle)
                    identify(model)
                }
            }
        }
    }

    private var waitingForIdle = false

    func retryAfterFocus() {
        if waitingForIdle, case .failed(let model, _) = status { identify(model) }
    }

    func recheck() {
        if case .failed(let m, _) = status { identify(m) }
        else if writer == nil { refresh() }
    }

    private func identify(_ model: BladeModel) {
        guard let writer else { return }
        waitingForIdle = false
        status = .identifying(model)
        reading = Task {
            do {
                let info = try await writer.identify()
                guard self.writer === writer, !Task.isCancelled else { return }
                remembered = memory.load(productID: model.productID)
                var d = remembered ?? BladeLighting()
                d.brightness = info.brightness
                baseline = d
                draft = d
                status = .ready(model, info)
            } catch {
                guard self.writer === writer, !Task.isCancelled else { return }
                waitingForIdle = (error as? BladeError) == .userTyping
                status = .failed(model, message(error))
            }
            await record(writer)
        }
    }

    private func record(_ source: BladeLightingWriter) async {
        let busy = await source.busyReplies
        let odd = await source.oddReplies
        let status = await source.lastStatus
        let length = await source.lastReplyLength
        guard source === writer else { return }
        metrics = "busy \(busy) · odd \(odd) · status \(status.map(String.init) ?? "-") · bytes \(length ?? 0)"
    }

    private func message(_ error: any Error) -> String {
        if (error as? BladeError) == .userTyping { return tr("Estabas escribiendo. Vuelve a intentarlo cuando el teclado esté quieto.") }
        return tr("El teclado integrado no respondió como se esperaba. %@",
                  String(describing: error))
    }

    var editable: Bool { draft != nil && !busy && !needsConfirmation }
    var changed: Bool { baseline != draft }

    func edit(_ command: BridgeCommand) -> Bool {
        if case .confirmAccept = command { confirm(true); return true }
        if case .confirmCancel = command { confirm(false); return true }
        guard editable, var d = draft, let model else { return false }
        switch command {
        case .lightingSelect(let value):
            guard let effect = BladeEffect(rawValue: value), model.effects.contains(effect) else { return false }
            d.effect = effect
        case .lightingSet(let edit):
            guard (0...100).contains(edit.brightness ?? 0), (0...2).contains(edit.speed ?? 0) else { return false }
            d.brightness = edit.brightness ?? d.brightness
            d.speed = edit.speed ?? d.speed
            d.color = edit.color ?? d.color
            d.random = edit.multicolor ?? (edit.color == nil && d.random)
        case .lightingPaint(let ids, let color):
            guard model.perKey, d.effect == .custom, !ids.isEmpty else { return false }
            let layout = keys
            for id in ids {
                guard let key = layout.first(where: { $0.id == id }), !key.cells.isEmpty else { return false }
                for cell in key.cells { d.perKey[cell] = color }
            }
        case .lightingRevert: guard let baseline else { return false }; d = baseline
        case .lightingSave:
            result = nil
            if approved { beginSave() } else { needsConfirmation = true }
            return true
        default: return false
        }
        draft = d
        result = nil
        return true
    }

    func confirm(_ accept: Bool) {
        guard needsConfirmation else { return }
        needsConfirmation = false
        if accept {
            approved = true
            beginSave()
        }
    }

    private func beginSave() {
        guard editable, let writer, var d = draft, let model else { return }
        busy = true
        saving = Task {
            defer { busy = false }
            do {
                let receipt = try await writer.apply(d)
                guard self.writer === writer else { return }
                if let level = receipt.brightnessRead {
                    result = (tr("Guardado. El teclado quedó con el brillo en %ld %%.", level), false)
                    d.brightness = level
                } else {
                    result = (tr("Guardado, pero no se pudo comprobar el brillo."), false)
                }
                draft = d
                baseline = d
                do {
                    try memory.save(d, productID: model.productID)
                    remembered = d
                } catch {
                    result = (tr("Las luces se guardaron, pero Tecla no pudo recordar los ajustes."), true)
                }
            } catch {
                guard self.writer === writer else { return }
                result = (message(error), true)
            }
            await record(writer)
        }
    }

    func waitToQuit() async {
        await saving?.value
        reading?.cancel()
        monitor?.cancel()
    }
}
