import SwiftUI
import TeclaKit

@main
struct TeclaApp: App {
    @State private var model: AppModel
    @State private var loginItem = LoginItem()
    @State private var keyLabels = KeyLabels()

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        model.start()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model, loginItem: loginItem)
        } label: {
            let title = StatusFormatter.menuTitle(model.battery)
            HStack(spacing: 4) {
                Image(systemName: "keyboard")
                Text(title)
            }
            .id(title)
        }

        Window("Tecla", id: "settings") {
            SettingsWindow(model: model, keyLabels: keyLabels)
        }
        .defaultSize(width: 1040, height: 780)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}
