// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Maie",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "MaieCore", targets: ["MaieCore"]),
        .executable(name: "maie-hook", targets: ["MaieHook"]),
        .executable(name: "Maie", targets: ["MaieApp"])
    ],
    targets: [
        .target(
            name: "MaieCore",
            path: "Sources/MaieCore"
        ),
        .executableTarget(
            name: "MaieHook",
            dependencies: ["MaieCore"],
            path: "Sources/MaieHook"
        ),
        .executableTarget(
            name: "MaieApp",
            dependencies: ["MaieCore"],
            path: "Sources/MaieApp"
        ),
        .executableTarget(
            name: "MaieChecks",
            dependencies: ["MaieCore"],
            path: "Tests/MaieChecks"
        )
    ]
)
