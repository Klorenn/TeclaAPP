/// The one entry point. On the Mac, the menu-bar app (`TeclaApp`) unless the arguments ask for
/// the core (`--puente`, `--version`); on Linux and Windows always the core (`BridgeMain`).
@main
enum Entry {
    @MainActor static func main() {
        #if canImport(SwiftUI)
        let arguments = CommandLine.arguments.dropFirst()
        if arguments.contains("--puente") || arguments.contains("--version") {
            BridgeMain.run()
        }
        TeclaApp.main()
        #else
        BridgeMain.run()
        #endif
    }
}
