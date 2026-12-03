// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "Friday",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.4", traits: ["TTS"]),
        .package(path: "FridayChat"),
    ],
    targets: [
        .target(
            name: "FridayUI",
            dependencies: [.product(name: "FridayChat", package: "FridayChat")],
            path: "Sources/FridayUI",
            exclude: ["AGENTS.md"],
            resources: [.copy("InkEngine"), .copy("VoicePreviews")]
        ),
        .executableTarget(name: "IslandDemo", dependencies: ["FridayUI"], path: "Sources/IslandDemo"),
        .executableTarget(
            name: "Friday",
            dependencies: ["FridayUI", .product(name: "FluidAudio", package: "FluidAudio"), .product(name: "FridayChat", package: "FridayChat")],
            path: "Sources/Friday",
            exclude: ["AGENTS.md"],
            resources: [.copy("ClaudeConnector")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "FridayUITests",
            dependencies: ["FridayUI"],
            path: "Tests/FridayUITests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
