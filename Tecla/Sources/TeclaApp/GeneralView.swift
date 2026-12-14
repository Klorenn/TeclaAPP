#if canImport(SwiftUI)  // The Mac's menu and windows; on Linux and Windows the desktop window (desktop/) draws them.
import AppKit
import SwiftUI
import TeclaKit

/// «General»: language, appearance, opening at login and the version.
struct GeneralView: View {
    let prefs: AppPreferences
    let loginItem: LoginItem

    var body: some View {
        Form {
            Section {
                Picker(tr("Idioma"), selection: Binding(get: { prefs.currentLanguage },
                                                        set: { prefs.setLanguage($0) })) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.nativeName).tag(language)
                    }
                }
                Picker(tr("Apariencia"), selection: Binding(get: { prefs.appearance },
                                                            set: { prefs.setAppearance($0) })) {
                    ForEach(Appearance.allCases) { appearance in
                        Text(appearance.title).tag(appearance)
                    }
                }
                .pickerStyle(.segmented)
            }
            Section {
                Toggle(tr("Abrir al iniciar sesión"), isOn: Binding(get: { loginItem.isEnabled },
                                                                    set: { loginItem.set($0) }))
                if loginItem.needsApproval {
                    LabeledContent {
                        Button(tr("Abrir Ítems de inicio y extensiones…")) { loginItem.openSystemSettings() }
                    } label: {
                        Label(tr("Falta permitirlo en Ajustes del Sistema › General › Ítems de inicio y extensiones"),
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                LabeledContent(tr("Versión"), value: Self.version)
            }
        }
        .formStyle(.grouped)
        .onAppear { loginItem.refresh() }
    }

    /// «Tecla 1.0», or «Tecla» when run outside the app bundle.
    static var version: String {
        guard let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String else { return "Tecla" }
        return "Tecla \(version)"
    }
}
#endif
