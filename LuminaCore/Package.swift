// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LuminaCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "LuminaCore",
            targets: ["LuminaCore"]
        )
    ],
    targets: [
        .target(
            name: "LuminaCore",
            path: "Sources/LuminaCore"
        ),
        .testTarget(
            name: "LuminaCoreTests",
            dependencies: ["LuminaCore"],
            path: "Tests/LuminaCoreTests"
        )
    ]
)
