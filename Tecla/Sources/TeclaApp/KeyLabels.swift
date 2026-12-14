#if os(macOS)  // The legends of the Mac's input source, for the Mac's drawing (Carbon).
import AppKit
import Carbon.HIToolbox
import Observation
import TeclaKit

/// «Distribución de teclas» in «Teclado». Stored in `UserDefaults` under `layoutChoice`.
enum LayoutChoice: String, CaseIterable, Identifiable, Sendable {
    case auto, ansi, iso
    var id: String { rawValue }
}

/// Key shape and legends for the keyboard drawing. Only the drawing uses this; nothing is
/// sent to the keyboard.
///
/// Automatic: the shape is what macOS knows about the last keyboard used
/// (`KBGetLayoutType(LMGetKbdType())`, set by the Keyboard Setup Assistant), and each legend is
/// the character the active input source types for that key, uppercased. Manual: fixed shape and
/// the fallback legends of `KeyboardLayout`.
@MainActor @Observable
final class KeyLabels {
    static let defaultsKey = "layoutChoice"

    var choice: LayoutChoice {
        didSet { defaults.set(choice.rawValue, forKey: Self.defaultsKey) }
    }
    private(set) var detectedPhysical: PhysicalLayout = .ansi
    /// Localized name of the active input source, e.g. «Español - ISO».
    private(set) var inputSourceName: String?
    /// Uppercased character per virtual key code, from the active input source.
    private(set) var systemLabels: [UInt16: String] = [:]

    @ObservationIgnored private let defaults: UserDefaults
    // Kept for the life of the app (one instance, owned by `TeclaApp`); never removed.
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    /// `watchSystem: false` skips the system lookups (fixed layouts only, e.g. for captures).
    init(defaults: UserDefaults = .standard, watchSystem: Bool = true) {
        self.defaults = defaults
        choice = defaults.string(forKey: Self.defaultsKey).flatMap(LayoutChoice.init(rawValue:)) ?? .auto
        guard watchSystem else { return }
        refresh()
        let inputSourceChanged = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: inputSourceChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        // The last keyboard used can change while the app is in the background.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
    }

    var physical: PhysicalLayout {
        switch choice {
        case .auto: detectedPhysical
        case .ansi: .ansi
        case .iso: .iso
        }
    }

    /// The keys to draw, with the system's legends in automatic mode.
    func keys(for model: KeyboardModel?) -> [KeyCap] {
        let keys = KeyboardLayout.keys(for: model, physical: physical)
        guard choice == .auto else { return keys }
        return keys.map { key in
            guard let code = key.keyCode, let label = systemLabels[code] else { return key }
            return key.relabeled(label)
        }
    }

    func title(for choice: LayoutChoice) -> String {
        switch choice {
        case .auto:
            let shape = detectedPhysical == .iso ? "ISO" : "ANSI"
            return tr("Automática (detectada: %@)", [shape, inputSourceName].compactMap { $0 }.joined(separator: ", "))
        case .ansi: return tr("Inglés (US)")
        case .iso: return tr("Español (ISO)")
        }
    }

    /// Reads the keyboard type and the active input source again.
    func refresh() {
        let keyboardType = LMGetKbdType()
        let layoutType = KBGetLayoutType(Int16(keyboardType))
        detectedPhysical = layoutType == PhysicalKeyboardLayoutType(kKeyboardISO) ? .iso : .ansi
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else {
            inputSourceName = nil
            systemLabels = [:]
            return
        }
        inputSourceName = Self.string(source, kTISPropertyLocalizedName)
        systemLabels = Self.labels(source, keyboardType: keyboardType)
    }

    // MARK: - Carbon

    private static let keyCodes: Set<UInt16> = Set(PhysicalLayout.allCases.flatMap {
        KeyboardLayout.keys(for: nil, physical: $0).compactMap(\.keyCode)
    })

    private static func string(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let value = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
    }

    private static func labels(_ source: TISInputSource, keyboardType: UInt8) -> [UInt16: String] {
        guard let value = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(value).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> [UInt16: String] in
            guard let base = raw.baseAddress else { return [:] }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            var labels: [UInt16: String] = [:]
            for code in keyCodes {
                if let label = character(layout, code, keyboardType).flatMap(printable) { labels[code] = label }
            }
            return labels
        }
    }

    /// What the key shows with no modifiers; dead keys give their own accent.
    private static func character(_ layout: UnsafePointer<UCKeyboardLayout>, _ code: UInt16,
                                  _ keyboardType: UInt8) -> String? {
        var deadKeyState: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(keyboardType),
                                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState,
                                    chars.count, &length, &chars)
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length)
    }

    /// Uppercased, or `nil` for control, space and private-use characters.
    private static func printable(_ text: String) -> String? {
        let hidden = CharacterSet.controlCharacters.union(.whitespacesAndNewlines)
        guard !text.unicodeScalars.isEmpty,
              text.unicodeScalars.allSatisfy({ !hidden.contains($0) && !(0xE000...0xF8FF).contains($0.value) })
        else { return nil }
        let upper = text.uppercased()
        return upper.count == text.count ? upper : text  // e.g. «ß» would become «SS»
    }
}
#endif
