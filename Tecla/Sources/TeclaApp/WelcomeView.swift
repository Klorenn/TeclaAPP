#if canImport(SwiftUI)  // The Mac's menu and windows; on Linux and Windows the desktop window (desktop/) draws them.
import AppKit
import SwiftUI
import TeclaKit

/// The first run: the language and the appearance, each applied as soon as it is picked.
/// «Continuar» saves both and opens the settings; closing the window any other way saves what
/// is in use, so it does not ask again.
struct WelcomeView: View {
    let prefs: AppPreferences
    /// Tecla's logo; `nil` takes the app's own (`AppLogo.image`).
    var logo: NSImage?

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        // Read for Observation: every text below follows the language picked.
        let language = prefs.currentLanguage
        VStack(spacing: 0) {
            Image(nsImage: logo ?? AppLogo.image)
                .resizable()
                .interpolation(.high)
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
            Text(tr("Te damos la bienvenida a Tecla"))
                .font(.title.weight(.semibold))
                .padding(.top, 8)
            Text(tr("Tecla reconoce tu teclado y vigila su batería desde la barra de menús. En los teclados AULA también configura la iluminación."))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)

            group(tr("Idioma")) {
                VStack(spacing: 4) {
                    ForEach(AppLanguage.allCases) { option in
                        LanguageRow(name: option.nativeName, isSelected: option == language) {
                            prefs.setLanguage(option)
                        }
                    }
                }
            }
            .padding(.top, 20)

            group(tr("Apariencia")) {
                HStack(spacing: 12) {
                    ForEach(Appearance.allCases) { option in
                        AppearanceTile(appearance: option, title: option.title,
                                       isSelected: option == prefs.appearance) {
                            prefs.setAppearance(option)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.top, 16)

            Button {
                finish()
            } label: {
                Text(tr("Continuar"))
                    .frame(minWidth: 120)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .padding(.top, 24)
        }
        .padding(.horizontal, 40)
        .padding(.top, 28)
        .padding(.bottom, 24)
        // As tall as its content in each language: the window (`.contentSize`) takes this size.
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear { prefs.saveCurrentChoices() }
    }

    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            content()
        }
    }

    private func finish() {
        prefs.saveCurrentChoices()
        dismissWindow(id: "welcome")
        openWindow(id: "settings")
        NSApp.activate()
    }
}

/// One language, in its own name.
private struct LanguageRow: View {
    let name: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: action) {
            HStack {
                Text(name)
                    .font(.title3)
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(shape.fill(isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.16)) : AnyShapeStyle(.fill.quaternary)))
            .overlay(shape.strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 1.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// «Sistema», «Claro» or «Oscuro», over a small window drawn in it, like System Settings. The
/// title comes from `WelcomeView`, which follows the language.
private struct AppearanceTile: View {
    let appearance: Appearance
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                preview
                    .frame(width: 96, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(3)
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(isSelected ? Color.accentColor : Color(nsColor: .separatorColor),
                                          lineWidth: isSelected ? 2.5 : 1)
                    }
                Text(title)
                    .font(.callout)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var preview: some View {
        switch appearance {
        case .light: MiniWindow(dark: false)
        case .dark: MiniWindow(dark: true)
        case .system:
            // Light on the left, dark on the right.
            MiniWindow(dark: false)
                .overlay {
                    MiniWindow(dark: true)
                        .mask { HStack(spacing: 0) { Color.clear; Color.black } }
                }
        }
    }
}

/// A window in miniature: the three buttons, an accent bar and two lines of text.
private struct MiniWindow: View {
    let dark: Bool

    var body: some View {
        let line = dark ? Color(white: 0.36) : Color(white: 0.80)
        ZStack(alignment: .topLeading) {
            dark ? Color(white: 0.16) : Color(white: 0.97)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 3) {
                    ForEach([Color.red, .yellow, .green], id: \.self) { colour in
                        Circle().fill(colour.opacity(0.85)).frame(width: 5, height: 5)
                    }
                }
                Capsule().fill(Color.accentColor).frame(width: 34, height: 5)
                Capsule().fill(line).frame(width: 56, height: 5)
                Capsule().fill(line).frame(width: 44, height: 5)
            }
            .padding(8)
        }
    }
}

/// Tecla's logo: the `AppIcon.icns` of the app bundle. Asked by name, because the process icon
/// (`NSApp.applicationIconImage`) is a generic folder or document whenever the system has not
/// read the bundle's icon; that one is only the fallback outside a bundle (`swift run`).
@MainActor
enum AppLogo {
    static var image: NSImage {
        Bundle.main.image(forResource: "AppIcon") ?? NSApp?.applicationIconImage ?? NSImage()
    }
}
#endif
