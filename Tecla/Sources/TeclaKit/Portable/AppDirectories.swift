import Foundation

/// Where Tecla keeps its files (backups, battery history, keymap references, status file).
public enum AppDirectories {
    /// The systems Tecla runs on, each with its own place for app data.
    public enum Platform: Sendable, Equatable {
        case macOS, linux, windows

        public static var current: Platform {
            #if os(Windows)
            .windows
            #elseif canImport(Darwin)
            .macOS
            #else
            .linux
            #endif
        }
    }

    /// macOS `~/Library/Application Support/Tecla`; Linux `$XDG_DATA_HOME/Tecla`, else
    /// `~/.local/share/Tecla`; Windows `%APPDATA%\Tecla`, else `~\AppData\Roaming\Tecla`.
    public static var data: URL {
        data(on: .current, home: FileManager.default.homeDirectoryForCurrentUser,
             environment: { ProcessInfo.processInfo.environment[$0] })
    }

    /// `data` for `platform`, with the home folder and the environment injected (tests). A
    /// variable that is empty, or not an absolute path on Linux (the XDG rule), is not used.
    static func data(on platform: Platform, home: URL, environment: (String) -> String?) -> URL {
        func variable(_ name: String) -> String? {
            guard let value = environment(name), !value.isEmpty else { return nil }
            return value
        }
        let base: URL
        switch platform {
        case .macOS:
            base = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        case .linux:
            if let xdg = variable("XDG_DATA_HOME"), xdg.hasPrefix("/") {
                base = URL(fileURLWithPath: xdg, isDirectory: true)
            } else {
                base = home.appendingPathComponent(".local/share", isDirectory: true)
            }
        case .windows:
            if let appData = variable("APPDATA") {
                base = URL(fileURLWithPath: appData, isDirectory: true)
            } else {
                base = home.appendingPathComponent("AppData/Roaming", isDirectory: true)
            }
        }
        return base.appendingPathComponent("Tecla", isDirectory: true)
    }
}
