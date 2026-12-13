import AppKit
import SwiftUI
import TeclaKit

enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general, lighting, keys, macros, keyboard, backups, diagnostics

    /// The section itself, so the sidebar rows' implicit tags match the selection type.
    var id: Self { self }

    var title: String {
        switch self {
        case .general: tr("General")
        case .lighting: tr("Iluminación")
        case .keys: tr("Teclas")
        case .macros: tr("Macros")
        case .keyboard: tr("Teclado")
        case .backups: tr("Copias")
        case .diagnostics: tr("Diagnóstico")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .lighting: "sun.max"
        case .keys: "keyboard"
        case .macros: "record.circle"
        case .keyboard: "info.circle"
        case .backups: "clock.arrow.circlepath"
        case .diagnostics: "stethoscope"
        }
    }
}

/// The «Tecla» settings window: sidebar of sections, with the keyboard status on top.
struct SettingsWindow: View {
    let model: AppModel
    let keyLabels: KeyLabels
    let prefs: AppPreferences
    let loginItem: LoginItem

    @State private var selection: SettingsSection? = .lighting
    @State private var preview: PreviewController
    @State private var windowIsVisible = true

    init(model: AppModel, keyLabels: KeyLabels, prefs: AppPreferences, loginItem: LoginItem) {
        self.model = model
        self.keyLabels = keyLabels
        self.prefs = prefs
        self.loginItem = loginItem
        _preview = State(initialValue: PreviewController { [model] in
            // Never while a save runs, by cable or over the receiver.
            if case .connected = model.state, !model.saveBusy { model.session } else { nil }
        })
    }

    private var section: SettingsSection { selection ?? .lighting }

    /// Known model, only when connected through the receiver.
    private var keyboard: KeyboardModel? {
        if case .connected(let keyboard) = model.state { keyboard } else { nil }
    }

    var body: some View {
        // `tr` is not observed: the views are built anew when the language changes.
        let language = prefs.language
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selection) { section in
                Label(section.title, systemImage: section.symbol)
                    .tag(section)
            }
            .id(language)
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            VStack(spacing: 0) {
                StatusHeader(state: model.state, battery: model.currentBattery, message: model.currentMessage,
                             estimate: model.batteryEstimate, recognizedBattery: model.recognizedBattery)
                Divider()
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .id(language)
            .navigationTitle(section.title)
        }
        .frame(minWidth: 900, minHeight: 600)
        .background(WindowVisibilityReader(isVisible: $windowIsVisible))
        .environment(\.windowIsVisible, windowIsVisible)
        .onChange(of: model.state) { preview.connectionChanged() }
        .onAppear { keyLabels.refresh() }
        .onDisappear { preview.stop() }
    }

    /// «Aplicar» wired to the model; the receiver preview stops before the first send of a save
    /// (by cable, or over the receiver it shares).
    private var keyboardSave: KeyboardSave {
        KeyboardSave(
            link: model.saveLink,
            availability: model.saveAvailability, result: model.saveResults.lightingResult?.text,
            resultIsError: model.saveResults.lightingResult?.isError == true,
            confirmedSaves: model.saveResults.confirmedSaves,
            needsConfirmation: model.saveNeedsConfirmation,
            confirm: { [model] asked in model.confirmSave(asked: asked) },
            apply: { [model, preview] change, color, link in
                model.startLightingSave(change, color: color, over: link) { await preview.stopAndWait() }
            },
            readError: model.saveReadError,
            perKeyAvailability: model.perKeySaveAvailability,
            perKeyReadError: model.savePerKeyReadError,
            connection: model.saveConnection,
            applyPerKey: { [model, preview] colors, link in
                model.startPerKeySave(colors, over: link) { await preview.stopAndWait() }
            })
    }

    /// «Aplicar» in «Teclas»: by cable only; the receiver preview stops before the first send.
    private var keymapSave: KeymapSave {
        KeymapSave(
            link: model.saveLink, availability: model.keymapSaveAvailability,
            result: model.saveResults.keysResult?.text, resultIsError: model.saveResults.keysResult?.isError == true,
            confirmedSaves: model.saveResults.confirmedKeymapSaves, needsConfirmation: !model.keymapSaveConfirmed,
            confirm: { [model] in model.confirmKeymapSave() },
            apply: { [model, preview] changes in
                model.startKeymapSave(changes) { await preview.stopAndWait() }
            },
            readError: model.saveLink == .cable ? model.cablePerKeyReadError : nil,
            referenceProblem: model.keymapReferenceProblem,
            connection: model.saveConnection)
    }

    /// «Aplicar» in «Macros»: by cable only; the receiver preview stops before the first send.
    private var macroSave: MacroSave {
        MacroSave(
            link: model.saveLink, availability: model.macroSaveAvailability,
            result: model.saveResults.macrosResult?.text, resultIsError: model.saveResults.macrosResult?.isError == true,
            confirmedSaves: model.saveResults.confirmedMacroSaves, needsConfirmation: !model.macroSaveConfirmed,
            confirm: { [model] in model.confirmMacroSave() },
            apply: { [model, preview] page in
                model.startMacroSave(page) { await preview.stopAndWait() }
            },
            connection: model.saveConnection,
            readError: model.saveLink == .cable ? model.cable?.macroReadError : nil,
            readStopped: model.saveLink == .cable && model.cable?.macroReadStopped == true)
    }

    /// «Restaurar…» in «Copias»: by cable only; the receiver preview stops before the first send.
    private func restoreContext(keys: [KeyCap]) -> RestoreContext {
        let keyMap = model.saveKeyMaps[keyLabels.physical]
        return RestoreContext(
            keymap: model.saveLink == .cable ? model.keymapBlock : nil, reference: model.keymapReference,
            macroPage: model.macroPage, keyboardCode: model.cableModelCode,
            availability: model.restoreAvailability, needsConfirmation: !model.restoreConfirmed,
            confirm: { [model] in model.confirmRestore() },
            start: { [model, preview] source, keys, macros in
                model.startRestore(source, keys: keys, macros: macros) { await preview.stopAndWait() }
            },
            result: model.saveResults.restoreResult,
            keyName: { index in
                keys.first { key in key.keyCode.flatMap { keyMap?.index(of: $0) } == index }?.label
                    ?? tr("posición %ld", index)
            })
    }

    /// The section, or for «Iluminación» with another brand's keyboard in the header, why there
    /// is no editor.
    @ViewBuilder private var content: some View {
        if section == .lighting, case .recognized(let keyboard) = model.state, !keyboard.isAula {
            OtherBrandLightingNote(keyboard: keyboard)
        } else {
            detail
        }
    }

    @ViewBuilder private var detail: some View {
        let keys = keyLabels.keys(for: keyboard)
        switch section {
        case .general:
            GeneralView(prefs: prefs, loginItem: loginItem)
        case .lighting:
            LightingView(keys: keys, keyboard: keyboard ?? model.cableModel, saved: model.savedLighting,
                         savedPerKey: model.savePerKey,
                         keyMap: model.saveKeyMaps[keyLabels.physical],
                         canPreview: keyboard != nil && model.session != nil && !model.saveBusy, preview: preview,
                         save: keyboardSave)
        case .keys:
            KeysView(keys: keys, keyboard: keyboard ?? model.cableModel, block: model.keymapBlock,
                     reference: model.keymapReference, keyMap: model.saveKeyMaps[keyLabels.physical],
                     macroPage: model.macroPage, save: keymapSave)
        case .macros:
            MacrosView(state: model.macroPage, keymap: model.saveLink == .cable ? model.keymapBlock : nil,
                       physical: keyLabels.physical, save: macroSave)
        case .keyboard:
            KeyboardInfoView(model: model, keyLabels: keyLabels)
        case .backups:
            BackupsView(model: model, restore: restoreContext(keys: keys))
        case .diagnostics:
            DiagnosticsView(model: model)
        }
    }
}

// MARK: - Header

/// Model, connection and battery, on top of every section.
struct StatusHeader: View {
    let state: KeyboardState
    let battery: BatteryStatus?
    let message: String?
    var estimate: BatteryEstimate? = nil
    /// The battery of another brand's keyboard, in the subtitle (the gauge is AULA's).
    var recognizedBattery: RecognizedBattery? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "keyboard")
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.weight(.semibold))
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let message {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 16)
            BatteryBadge(battery: battery, estimate: estimate)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private var title: String {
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

    private var subtitle: String {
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

/// The gauge and «87 %», or «—» with no reading (never an invented 0 %), and under them the
/// estimate line: «Cargando · lleno en unos 40 min», «Quedan unos 3 días»… Written again every
/// minute, for «cargando desde hace…» and the countdown.
struct BatteryBadge: View {
    let battery: BatteryStatus?
    var estimate: BatteryEstimate? = nil
    /// A fixed frame of the gauge, for snapshots.
    var gaugePhase: Double? = nil

    var body: some View {
        TimelineView(.everyMinute) { context in
            badge(now: context.date)
        }
    }

    private func badge(now: Date) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(tr("Batería"))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                if let battery {
                    BatteryGauge(percent: battery.percent, charging: battery.isCharging, full: battery.isFull,
                                 phase: gaugePhase)
                }
                Text(battery.map { StatusFormatter.percent($0.percent) } ?? "—")
                    .font(.title3.weight(.medium))
                    .monospacedDigit()
            }
            if let line = StatusFormatter.batteryLine(battery, estimate: estimate, now: now) {
                Text(line)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(battery.map { StatusFormatter.batteryAccessibilityLabel($0, estimate: estimate, now: now) }
                            ?? tr("Batería sin lectura"))
    }
}

// MARK: - Shared pieces

/// A rounded group, like the sections of a grouped form.
struct SettingsCard<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.headline)
                    .padding(.horizontal, 4)
            }
            content
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
                }
        }
    }
}

// MARK: - Window visibility

extension EnvironmentValues {
    /// `false` while the settings window is hidden, minimized or fully covered.
    @Entry var windowIsVisible = true
}

/// Reports the hosting window's occlusion state, so the drawing can stop animating.
private struct WindowVisibilityReader: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onChange = { visible in isVisible = visible }
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.onChange = { visible in isVisible = visible }
    }

    final class ObserverView: NSView {
        var onChange: ((Bool) -> Void)?
        private var observer: (any NSObjectProtocol)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            }
            report()
        }

        private func report() {
            let visible = window?.occlusionState.contains(.visible) ?? false
            // Not during a SwiftUI update.
            Task { @MainActor [weak self] in self?.onChange?(visible) }
        }
    }
}
