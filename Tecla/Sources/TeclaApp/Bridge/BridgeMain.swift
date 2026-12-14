import Foundation

/// The core the desktop window starts (`desktop/PUENTE.md`): the only mode on Linux and Windows,
/// `--puente` on the Mac. For now it answers `--version`; the bridge itself comes next.
/// Nothing here makes an `AppModel`, opens a device or touches a file.
enum BridgeMain {
    static func run(arguments: [String] = CommandLine.arguments) -> Never {
        if arguments.dropFirst().contains("--version") {
            print(AppVersion.text)
            exit(0)
        }
        FileHandle.standardError.write(Data("Tecla: the bridge to the desktop window is not built yet.\n".utf8))
        exit(0)
    }
}
