// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Friday",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FridayUI", path: "Sources/FridayUI"),
        .executableTarget(name: "IslandDemo", dependencies: ["FridayUI"], path: "Sources/IslandDemo"),
        .executableTarget(
            name: "Friday",
            dependencies: ["FridayUI"],
            path: "Sources/Friday",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
    ]
)
