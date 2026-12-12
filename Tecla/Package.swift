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
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .executableTarget(name: "tecla", dependencies: ["TeclaKit"]),
        .executableTarget(name: "TeclaApp", dependencies: ["TeclaKit"]),
        .testTarget(name: "TeclaKitTests", dependencies: ["TeclaKit"]),
        // Opt-in screenshots of the settings window (TECLA_CAPTURAS=1); renders views offscreen only.
        .testTarget(name: "TeclaAppTests", dependencies: ["TeclaApp", "TeclaKit"]),
    ]
)
