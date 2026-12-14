// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Tecla",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "TeclaKit", targets: ["TeclaKit"]),
        .executable(name: "tecla", targets: ["tecla"]),
        .executable(name: "TeclaApp", targets: ["TeclaApp"]),
    ],
    targets: [
        .target(
            name: "TeclaKit",
            dependencies: [.target(name: "CHidapi", condition: .when(platforms: [.linux, .windows]))],
            linkerSettings: [.linkedFramework("IOKit", .when(platforms: [.macOS]))]
        ),
        // hidapi 0.16.0 for Linux and Windows (Sources/CHidapi/README.md). `upstream/` is compiled
        // through hidapi_shim.c only. Windows needs no library: hidapi loads hid.dll and
        // cfgmgr32.dll at run time.
        .target(
            name: "CHidapi",
            exclude: ["upstream", "README.md"],
            cSettings: [.headerSearchPath("upstream/hidapi")],
            linkerSettings: [.linkedLibrary("udev", .when(platforms: [.linux]))]
        ),
        .executableTarget(name: "tecla", dependencies: ["TeclaKit"]),
        .executableTarget(name: "TeclaApp", dependencies: ["TeclaKit"]),
        .testTarget(name: "TeclaKitTests", dependencies: ["TeclaKit"]),
        // Opt-in screenshots of the settings window (TECLA_CAPTURAS=1); renders views offscreen only.
        .testTarget(name: "TeclaAppTests", dependencies: ["TeclaApp", "TeclaKit"]),
    ]
)

#if !os(macOS)
// Temporary, until the CLI and the app build off macOS (Windows and Linux plan, Task 5): there,
// only TeclaKit (with CHidapi) and its tests, so `swift build` and `swift test` work. The Mac is
// unaffected.
package.products.removeAll { $0.name != "TeclaKit" }
package.targets.removeAll { !["TeclaKit", "CHidapi", "TeclaKitTests"].contains($0.name) }
#endif
