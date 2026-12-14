/// Tecla's version and build, the one place they are written: `scripts/bundle-app.sh` copies
/// them into the Mac's `Info.plist` (which «General» shows), and the core prints them with
/// `--version` on every system.
enum AppVersion {
    static let version = "1.2.0"
    static let build = "4"

    /// «1.2.0 (4)».
    static var text: String { "\(version) (\(build))" }
}
