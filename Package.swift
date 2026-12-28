// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Tipus",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Tipus", targets: ["Tipus"]),
        .library(name: "TipusCore", targets: ["TipusCore"]),
    ],
    targets: [
        .target(
            name: "TipusCore",
            path: "Sources/TipusCore"
        ),
        .executableTarget(
            name: "Tipus",
            dependencies: ["TipusCore"],
            path: "Sources/Tipus"
        ),
        .executableTarget(
            name: "TipusExport",
            dependencies: ["TipusCore"],
            path: "Sources/TipusExport"
        ),
        // Quick Look extension binary; build-app.sh wraps it in two .appex bundles.
        .executableTarget(
            name: "TipusQuickLook",
            dependencies: ["TipusCore"],
            path: "Sources/TipusQuickLook",
            linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])]
        ),
        .executableTarget(
            name: "TipusSelfTest",
            dependencies: ["TipusCore"],
            path: "Sources/TipusSelfTest"
        ),
    ]
)
