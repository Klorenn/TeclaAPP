// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Tecla",
    platforms: [.macOS(.v14)],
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
    ]
)
