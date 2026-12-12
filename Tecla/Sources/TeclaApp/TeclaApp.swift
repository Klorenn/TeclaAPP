import SwiftUI
import TeclaKit

@main
struct TeclaApp: App {
    @State private var model: AppModel
    @State private var loginItem = LoginItem()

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
    }
}
